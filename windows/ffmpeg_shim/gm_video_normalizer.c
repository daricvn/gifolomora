#define GM_VIDEO_NORMALIZER_BUILD
#include "gm_video_normalizer.h"
#include "gm_video_color.h"

#include <ctype.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/avstring.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>

enum {
    GM_INVALID_TRACK = -20005,
    GM_UNQUALIFIED_COLOR = -20004,
    GM_ENCRYPTED_INPUT = -20006,
    GM_UNSUPPORTED_TRANSFORM = -20007,
    GM_CHANGED_FORMAT = -20008,
    GM_MAX_PIXELS = 8192 * 4608,
    GM_MAX_STREAMS = 64,
    GM_IO_BYTES = 64 * 1024,
    GM_PROBE_BYTES = 8 * 1024 * 1024,
    GM_PROBE_MS = 15000,
    GM_NEXT_MS = 10000,
    GM_TIMING_QUEUE = 8
};

_Static_assert(sizeof(GmVideoNormalizeOptions) == 48, "option protocol size");
_Static_assert(sizeof(GmVideoNormalizeInfo) == 136, "metadata protocol size");
_Static_assert(offsetof(GmVideoNormalizeInfo, playback_zero_us) == 120,
    "metadata protocol alignment");

typedef struct {
    int x, y, width, height;
} Crop;

typedef struct {
    int64_t pts, duration;
    uint32_t format_generation;
} FrameTiming;

typedef struct {
    int width, height, pixel_format, sar_num, sar_den;
    int turns, mirror, matrix, range, transfer, primaries, temporal;
} FrameFormat;

struct GmVideoNormalizer {
    HANDLE file, cancel;
    int64_t file_size;
    ULONGLONG deadline;
    AVIOContext *io;
    AVFormatContext *format;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame, *filtered;
    AVFilterGraph *graph;
    AVFilterContext *source, *sink;
    GmVideoNormalizeInfo info;
    GmVideoNormalizeOptions options;
    Crop source_crop;
    int draining, filter_draining, pending_frame, has_format;
    FrameFormat format_key;
    uint32_t format_generation, returned_format_generation;
    unsigned checked_hdr_transfers;
    FrameTiming timing[GM_TIMING_QUEUE];
    int queue_head, queue_count;
#ifdef GM_MEASURE_DECODER
    volatile LONG live_surfaces, peak_surfaces, surface_allocations;
    unsigned peak_filter_queue;
#endif
    int64_t graph_sequence;
    const char *failure_detail;
    char diagnostics[512];
};

// Only a standalone worker calls this API. FFmpeg's log callback is global.
static GmVideoNormalizer *log_target;

static void log_diagnostic(void *context, int level, const char *format, va_list ap) {
    (void)context;
    if (!log_target || level > AV_LOG_WARNING || !format) return;
    char message[512];
    const int written = vsnprintf(message, sizeof(message), format, ap);
    if (written <= 0) return;
    const size_t length = strlen(message);
    size_t used = strlen(log_target->diagnostics);
    if (used && used + 3 < sizeof(log_target->diagnostics)) {
        memcpy(log_target->diagnostics + used, " | ", 3);
        used += 3;
    }
    size_t i = 0;
    while (i < length && used + 1 < sizeof(log_target->diagnostics)) {
        const unsigned char c = (unsigned char)message[i];
        if (isspace(c)) {
            if (used && log_target->diagnostics[used - 1] != ' ')
                log_target->diagnostics[used++] = ' ';
            i++;
            continue;
        }
        size_t end = i;
        int sensitive = 0;
        if (c == '\'' || c == '"') {
            end = i + 1;
            while (end < length && message[end] != (char)c) end++;
            if (end < length) end++;
            sensitive = 1;
        } else {
            while (end < length && !isspace((unsigned char)message[end])) {
                sensitive |= message[end] == '/' || message[end] == '\\';
                end++;
            }
        }
        const char *word = sensitive ? "[redacted]" : message + i;
        const size_t size = sensitive ? sizeof("[redacted]") - 1 : end - i;
        for (size_t j = 0; j < size && used + 1 < sizeof(log_target->diagnostics); j++) {
            const unsigned char value = (unsigned char)word[j];
            log_target->diagnostics[used++] = iscntrl(value) ? '?' : (char)value;
        }
        i = end;
    }
    log_target->diagnostics[used] = 0;
}

static int failed(GmVideoNormalizer *p, const char *stage, int code,
        char *error, int capacity) {
    if (error && capacity > 0) {
        char reason[AV_ERROR_MAX_STRING_SIZE];
        av_strerror(code, reason, sizeof(reason));
        snprintf(error, (size_t)capacity, "%s (%d): %s%s%s%s%s",
            stage, code, reason,
            p && p->failure_detail ? " | " : "",
            p && p->failure_detail ? p->failure_detail : "",
            p && p->diagnostics[0] ? " | " : "",
            p ? p->diagnostics : "");
    }
    return code;
}

static void begin_request(GmVideoNormalizer *p, int timeout_ms) {
    p->deadline = GetTickCount64() + timeout_ms;
    p->failure_detail = NULL;
    p->diagnostics[0] = 0;
}

static int interrupted(void *opaque) {
    GmVideoNormalizer *p = opaque;
    return (p->cancel && WaitForSingleObject(p->cancel, 0) == WAIT_OBJECT_0) ||
        GetTickCount64() >= p->deadline;
}

static int read_file(void *opaque, uint8_t *buffer, int bytes) {
    GmVideoNormalizer *p = opaque;
    if (interrupted(p)) return AVERROR_EXIT;
    DWORD read = 0;
    if (!ReadFile(p->file, buffer, (DWORD)bytes, &read, NULL)) return AVERROR(EIO);
    return read ? (int)read : AVERROR_EOF;
}

static int64_t seek_file(void *opaque, int64_t offset, int whence) {
    GmVideoNormalizer *p = opaque;
    if (interrupted(p)) return AVERROR_EXIT;
    whence &= ~AVSEEK_FORCE;
    if (whence == AVSEEK_SIZE) return p->file_size;
    DWORD method;
    switch (whence) {
        case SEEK_SET: method = FILE_BEGIN; break;
        case SEEK_CUR: method = FILE_CURRENT; break;
        case SEEK_END: method = FILE_END; break;
        default: return AVERROR(EINVAL);
    }
    LARGE_INTEGER distance = {.QuadPart = offset}, position;
    if (!SetFilePointerEx(p->file, distance, &position, method)) return AVERROR(EIO);
    return position.QuadPart;
}

static int deny_open(AVFormatContext *format, AVIOContext **io, const char *url,
        int flags, AVDictionary **options) {
    (void)format;
    (void)io;
    (void)url;
    (void)flags;
    (void)options;
    return AVERROR(EACCES);
}

static void reset_graph(GmVideoNormalizer *p) {
    avfilter_graph_free(&p->graph);
    p->source = NULL;
    p->sink = NULL;
    p->filter_draining = 0;
    p->queue_head = 0;
    p->queue_count = 0;
    p->graph_sequence = 0;
}

void gm_video_normalizer_close(GmVideoNormalizer *p) {
    if (!p) return;
    reset_graph(p);
    av_frame_free(&p->frame);
    av_frame_free(&p->filtered);
    av_packet_free(&p->packet);
    avcodec_free_context(&p->codec);
    avformat_close_input(&p->format);
    if (p->io) av_freep(&p->io->buffer);
    avio_context_free(&p->io);
    if (log_target == p) {
        log_target = NULL;
        av_log_set_callback(av_log_default_callback);
    }
    free(p);
}

static int usable_stream(const AVStream *stream, enum AVMediaType type) {
    return stream->codecpar->codec_type == type &&
        !(stream->disposition & AV_DISPOSITION_ATTACHED_PIC);
}

static int select_stream(const AVFormatContext *format, enum AVMediaType type,
        int request, int *count) {
    int first = -1, unique_default = -1, defaults = 0;
    *count = 0;
    for (unsigned int i = 0; i < format->nb_streams; i++) {
        const AVStream *stream = format->streams[i];
        if (!usable_stream(stream, type)) continue;
        (*count)++;
        const AVCodec *decoder = avcodec_find_decoder(stream->codecpar->codec_id);
        if (!decoder) continue;
        if (first < 0) first = (int)i;
        if (stream->disposition & AV_DISPOSITION_DEFAULT) {
            unique_default = (int)i;
            defaults++;
        }
    }
    if (request == -2 && type == AVMEDIA_TYPE_AUDIO) return -1;
    if (request >= 0) {
        if ((unsigned int)request >= format->nb_streams ||
            !usable_stream(format->streams[request], type)) return GM_INVALID_TRACK;
        if (!avcodec_find_decoder(format->streams[request]->codecpar->codec_id))
            return AVERROR_DECODER_NOT_FOUND;
        return request;
    }
    if (defaults == 1) return unique_default;
    if (first < 0 && *count) return AVERROR_DECODER_NOT_FOUND;
    return first;
}

static int encrypted_stream(const AVStream *stream) {
    return av_stream_get_side_data(stream, AV_PKT_DATA_ENCRYPTION_INIT_INFO, NULL) ||
        av_stream_get_side_data(stream, AV_PKT_DATA_ENCRYPTION_INFO, NULL) ||
        stream->codecpar->codec_tag == MKTAG('e', 'n', 'c', 'v') ||
        stream->codecpar->codec_tag == MKTAG('e', 'n', 'c', 'a');
}

static int check_encryption(GmVideoNormalizer *p) {
    for (unsigned int i = 0; i < p->format->nb_streams; i++) {
        if (encrypted_stream(p->format->streams[i])) {
            p->failure_detail = "Encrypted streams cannot be normalized";
            return GM_ENCRYPTED_INPUT;
        }
    }
    return 0;
}

static int orthogonal_transform(const uint8_t *bytes, size_t size,
        int32_t *turns, int32_t *mirror) {
    if (!bytes) return 0;
    int32_t matrix[9];
    if (size < sizeof(matrix)) return GM_UNSUPPORTED_TRANSFORM;
    memcpy(matrix, bytes, sizeof(matrix));
    if (matrix[2] || matrix[5] || matrix[8] != 1 << 30)
        return GM_UNSUPPORTED_TRANSFORM;
    // Translation is implicit in our fitted bounding box. Reject shear and
    // non-unit scale because these are not rotation or reflection.
    static const int rotations[4][4] = {
        {1, 0, 0, 1}, {0, 1, -1, 0}, {-1, 0, 0, -1}, {0, -1, 1, 0}
    };
    const int indices[4] = {0, 1, 3, 4};
    for (int flip = 0; flip < 2; flip++) {
        for (int rotation = 0; rotation < 4; rotation++) {
            int same = 1;
            for (int i = 0; i < 4; i++) {
                const int expected = rotations[rotation][i] * 65536 *
                    (flip && i < 2 ? -1 : 1);
                same &= llabs((int64_t)matrix[indices[i]] - expected) <= 2;
            }
            if (same) {
                *turns = rotation;
                *mirror = flip;
                return 0;
            }
        }
    }
    return GM_UNSUPPORTED_TRANSFORM;
}

static int valid_options(const GmVideoNormalizeOptions *o) {
    return o && o->version == 1 && o->video_index >= -1 && o->audio_index >= -2 &&
        o->crop_x >= 0 && o->crop_y >= 0 && o->crop_width >= 0 && o->crop_height >= 0 &&
        (o->crop_width == 0) == (o->crop_height == 0) &&
        o->output_width >= 0 && o->output_height >= 0 &&
        (o->output_width == 0) == (o->output_height == 0) &&
        ((o->output_width <= 1280 && o->output_height <= 720) ||
         (o->output_width <= 720 && o->output_height <= 1280)) &&
        o->manual_turns >= 0 && o->manual_turns <= 3 && o->spline >= 0 &&
        o->spline <= 1 && o->force_full_decode >= 0 && o->force_full_decode <= 1;
}

static int square_width(int width, int height, int sar_num, int sar_den) {
    // Preserve the Studio raster when an even-size export set a fractional
    // SAR that changes the short edge by at most one pixel.
    const int almost_square = llabs((int64_t)sar_num - sar_den) *
        FFMIN(width, height) <= FFMIN(sar_num, sar_den);
    const int64_t square = almost_square ? width :
        av_rescale_rnd(width, sar_num, sar_den, AV_ROUND_NEAR_INF);
    return square > 0 && square <= INT32_MAX ? (int)square : 0;
}

static int map_crop(int width, int w, int h, int turns, int mirror, Crop *out) {
    if (!w) return AVERROR(EINVAL);
    const int display_w = turns % 2 ? h : w;
    const int display_h = turns % 2 ? w : h;
    Crop c = *out;
    if (!c.width) c = (Crop){0, 0, display_w, display_h};
    if (c.width > display_w || c.height > display_h ||
        c.x > display_w - c.width || c.y > display_h - c.height)
        return AVERROR(EINVAL);
    switch (turns) {
        case 1: c = (Crop){c.y, h - c.x - c.width, c.height, c.width}; break;
        case 2: c = (Crop){w - c.x - c.width, h - c.y - c.height, c.width, c.height}; break;
        case 3: c = (Crop){w - c.y - c.height, c.x, c.height, c.width}; break;
    }
    if (mirror) c.x = w - c.x - c.width;
    int right = (int)av_rescale_rnd(c.x + c.width, width, w, AV_ROUND_UP);
    c.x = (int)av_rescale_rnd(c.x, width, w, AV_ROUND_DOWN);
    c.width = right - c.x;
    *out = c;
    return 0;
}

static int permitted_reduction(const GmVideoNormalizer *p, const AVCodec *decoder) {
    if (!p->options.output_width || p->options.force_full_decode ||
        (p->info.field_order != AV_FIELD_UNKNOWN &&
         p->info.field_order != AV_FIELD_PROGRESSIVE)) return 0;
    int w = p->options.output_width, h = p->options.output_height;
    if ((p->options.manual_turns + p->info.clockwise_turns) % 2) {
        w = p->options.output_height;
        h = p->options.output_width;
    }
    // Keep source-resolution pixels for a partial crop and for deinterlacing.
    if (p->source_crop.width != p->info.width || p->source_crop.height != p->info.height)
        return 0;
    for (int level = FFMIN(decoder->max_lowres, 3); level > 0; level--) {
        if (p->source_crop.width / (1 << level) >= w &&
            p->source_crop.height / (1 << level) >= h)
            return level;
    }
    return 0;
}

#ifdef GM_MEASURE_DECODER
typedef struct MeasuredSurface MeasuredSurface;
typedef struct {
    AVBufferRef *reference;
    MeasuredSurface *surface;
} MeasuredPlane;
struct MeasuredSurface {
    GmVideoNormalizer *normalizer;
    volatile LONG references;
    MeasuredPlane planes[AV_NUM_DATA_POINTERS];
};

static void release_surface(MeasuredSurface *surface) {
    if (InterlockedDecrement(&surface->references) != 0) return;
    InterlockedDecrement(&surface->normalizer->live_surfaces);
    av_free(surface);
}

static void release_plane(void *opaque, uint8_t *data) {
    (void)data;
    MeasuredPlane *plane = opaque;
    av_buffer_unref(&plane->reference);
    release_surface(plane->surface);
}

static int measure_buffer(AVCodecContext *codec, AVFrame *frame, int flags) {
    int rc = avcodec_default_get_buffer2(codec, frame, flags);
    if (rc < 0 || !frame->buf[0] || frame->nb_extended_buf) return rc;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
    if (!format || (format->flags & AV_PIX_FMT_FLAG_HWACCEL)) return rc;
    GmVideoNormalizer *p = codec->opaque;
    MeasuredSurface *surface = av_mallocz(sizeof(*surface));
    if (!surface) {
        av_frame_unref(frame);
        return AVERROR(ENOMEM);
    }
    surface->normalizer = p;
    surface->references = 1;
    const LONG live = InterlockedIncrement(&p->live_surfaces);
    InterlockedIncrement(&p->surface_allocations);
    LONG peak = InterlockedCompareExchange(&p->peak_surfaces, 0, 0);
    while (live > peak) {
        const LONG previous = InterlockedCompareExchange(&p->peak_surfaces, live, peak);
        if (previous == peak) break;
        peak = previous;
    }
    // Keep the decoder pool's real storage and track the last reference to
    // any plane. Filter references keep a decoder surface live as well.
    for (int i = 0; i < AV_NUM_DATA_POINTERS && frame->buf[i]; i++) {
        AVBufferRef *original = frame->buf[i];
        MeasuredPlane *plane = &surface->planes[i];
        plane->reference = original;
        plane->surface = surface;
        AVBufferRef *tracked = av_buffer_create(original->data, original->size,
            release_plane, plane, av_buffer_is_writable(original) ? 0 : AV_BUFFER_FLAG_READONLY);
        if (!tracked) {
            rc = AVERROR(ENOMEM);
            break;
        }
        InterlockedIncrement(&surface->references);
        frame->buf[i] = tracked;
    }
    release_surface(surface);
    if (rc < 0) av_frame_unref(frame);
    return rc;
}

int gm_video_normalizer_measure(GmVideoNormalizer *p, GmVideoDecodeMetrics *metrics) {
    if (!p || !metrics) return AVERROR(EINVAL);
    *metrics = (GmVideoDecodeMetrics){
        .peak_surfaces = (uint32_t)InterlockedCompareExchange(&p->peak_surfaces, 0, 0),
        .allocations = (uint32_t)InterlockedCompareExchange(&p->surface_allocations, 0, 0),
        .peak_filter_queue = p->peak_filter_queue,
        .threads = p->codec->thread_count,
    };
    return 0;
}
#endif

static int open_decoder(GmVideoNormalizer *p, const AVStream *stream,
        const AVCodec *decoder, int reduction) {
    avcodec_free_context(&p->codec);
    p->codec = avcodec_alloc_context3(decoder);
    if (!p->codec) return AVERROR(ENOMEM);
    int rc = avcodec_parameters_to_context(p->codec, stream->codecpar);
    if (rc < 0) return rc;
    p->codec->thread_count = 1;
#ifdef GM_MEASURE_DECODER
    wchar_t threads[2];
    if (GetEnvironmentVariableW(L"GM_MEASURE_DECODER_THREADS", threads, 2) == 1 &&
        threads[0] >= L'1' && threads[0] <= L'8')
        p->codec->thread_count = threads[0] - L'0';
    if (decoder->capabilities & AV_CODEC_CAP_DR1) {
        p->codec->opaque = p;
        p->codec->get_buffer2 = measure_buffer;
    }
#endif
    p->codec->max_pixels = GM_MAX_PIXELS;
    p->codec->pkt_timebase = stream->time_base;
    p->codec->err_recognition = AV_EF_EXPLODE;
    p->codec->lowres = reduction;
    return avcodec_open2(p->codec, decoder, NULL);
}

static int check_hdr_tables(GmVideoNormalizer *p, int transfer) {
    if (!gm_video_is_hdr(transfer)) return 0;
    const unsigned mask = 1u << transfer;
    if (p->checked_hdr_transfers & mask) return 0;
    const int rc = gm_video_hdr_available(transfer);
    if (rc < 0) {
        p->failure_detail = "Packaged HDR lookup tables or FFmpeg filters are unavailable";
        return rc;
    }
    p->checked_hdr_transfers |= mask;
    return 0;
}

int gm_video_normalizer_open(HANDLE file, HANDLE cancel,
        const GmVideoNormalizeOptions *options, GmVideoNormalizer **out,
        GmVideoNormalizeInfo *info, char *error, int error_capacity) {
    const char *stage = "normalizer options";
    if (out) *out = NULL;
    if (!out || !info || !valid_options(options) || GetFileType(file) != FILE_TYPE_DISK)
        return failed(NULL, stage, AVERROR(EINVAL), error, error_capacity);
    // The decoder worker checks its loaded libraries before parsing media.
    // A stale DLL pair must produce a runtime diagnostic through the same job
    // path, without falling back to the MOV-only decoder.
    const char *version = av_version_info();
    const char *release = version[0] == 'n' ? version + 1 : version;
    int major = 0, minor = 0, patch = 0;
    if (sscanf(release, "%d.%d.%d", &major, &minor, &patch) != 3 ||
        major != 6 || minor != 1 || patch < 7 ||
        avcodec_version() < AV_VERSION_INT(60, 31, 102) ||
        avformat_version() < AV_VERSION_INT(60, 16, 101)) {
        if (error && error_capacity > 0) {
            snprintf(error, (size_t)error_capacity,
                "Windows AI video decoder needs the patched FFmpeg 6.1.7 bundle (loaded %.64s)",
                version);
        }
        return AVERROR(ENOSYS);
    }
    GmVideoNormalizer *p = calloc(1, sizeof(*p));
    if (!p) return failed(NULL, stage, AVERROR(ENOMEM), error, error_capacity);
    p->file = file;
    p->cancel = cancel;
    p->options = *options;
    log_target = p;
    av_log_set_callback(log_diagnostic);
    begin_request(p, GM_PROBE_MS);

    stage = "staged input";
    LARGE_INTEGER size;
    int rc = AVERROR(EIO);
    if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0) goto fail;
    p->file_size = size.QuadPart;
    if (seek_file(p, 0, SEEK_SET) < 0) goto fail;
    rc = AVERROR(ENOMEM);
    p->format = avformat_alloc_context();
    uint8_t *buffer = av_malloc(GM_IO_BYTES);
    if (buffer) p->io = avio_alloc_context(buffer, GM_IO_BYTES, 0, p,
        read_file, NULL, seek_file);
    if (!p->io) av_free(buffer);
    if (!p->format || !p->io) goto fail;
    p->format->pb = p->io;
    p->format->flags |= AVFMT_FLAG_CUSTOM_IO;
    p->format->io_open = deny_open;
    p->format->interrupt_callback = (AVIOInterruptCB){interrupted, p};
    p->format->max_streams = GM_MAX_STREAMS;
    p->format->probesize = GM_PROBE_BYTES;
    p->format->format_probesize = GM_PROBE_BYTES;
    p->format->max_analyze_duration = 3 * AV_TIME_BASE;
    p->format->skip_estimate_duration_from_pts = 1;

    stage = "demuxer probe";
    AVDictionary *demux_options = NULL;
    rc = av_dict_set(&demux_options, "format_whitelist", "mov,matroska,webm,avi", 0);
    if (rc >= 0) rc = av_dict_set(&demux_options, "protocol_whitelist", "", 0);
    if (rc >= 0) rc = avformat_open_input(&p->format, "", NULL, &demux_options);
    av_dict_free(&demux_options);
    if (rc < 0) goto fail;
    stage = "encryption probe";
    if ((rc = check_encryption(p)) < 0) goto fail;

    stage = "stream metadata probe";
    AVDictionary *stream_options[GM_MAX_STREAMS] = {NULL};
    const unsigned int streams = p->format->nb_streams;
    for (unsigned int i = 0; i < streams && rc >= 0; i++) {
        rc = av_dict_set(&stream_options[i], "threads", "1", 0);
        if (rc >= 0)
            rc = av_dict_set_int(&stream_options[i], "max_pixels", GM_MAX_PIXELS, 0);
    }
    if (rc >= 0) rc = avformat_find_stream_info(p->format, stream_options);
    for (unsigned int i = 0; i < streams; i++) av_dict_free(&stream_options[i]);
    if (rc < 0) goto fail;
    stage = "encryption probe";
    if ((rc = check_encryption(p)) < 0) goto fail;

    stage = "video stream selection";
    int video_count, audio_count;
    int video = select_stream(p->format, AVMEDIA_TYPE_VIDEO, options->video_index, &video_count);
    if (video < 0) {
        rc = video == -1 ? AVERROR_STREAM_NOT_FOUND : video;
        if (rc == GM_INVALID_TRACK) p->failure_detail = "Requested video stream is unresolved";
        goto fail;
    }
    stage = "audio stream selection";
    int audio = select_stream(p->format, AVMEDIA_TYPE_AUDIO, options->audio_index, &audio_count);
    if (audio < -1) {
        rc = audio;
        if (rc == GM_INVALID_TRACK) p->failure_detail = "Requested audio stream is unresolved";
        goto fail;
    }
    AVStream *s = p->format->streams[video];
    AVCodecParameters *par = s->codecpar;
    AVStream *a = audio >= 0 ? p->format->streams[audio] : NULL;

    stage = "source geometry probe";
    rc = av_image_check_size2(par->width, par->height, GM_MAX_PIXELS,
        AV_PIX_FMT_NONE, 0, NULL);
    if (rc < 0 || s->time_base.num <= 0 || s->time_base.den <= 0) {
        if (rc >= 0) rc = AVERROR_INVALIDDATA;
        goto fail;
    }
    AVRational sar = av_guess_sample_aspect_ratio(p->format, s, NULL);
    if (sar.num <= 0 || sar.den <= 0) sar = (AVRational){1, 1};
    AVRational fps = av_guess_frame_rate(p->format, s, NULL);
    const AVPixFmtDescriptor *pixfmt = av_pix_fmt_desc_get(par->format);
    p->info = (GmVideoNormalizeInfo){
        .width = par->width, .height = par->height,
        .time_num = s->time_base.num, .time_den = s->time_base.den,
        .video_index = video, .audio_index = audio,
        .audio_channels = a ? a->codecpar->ch_layout.nb_channels : 0,
        .fps_num = fps.num, .fps_den = fps.den,
        .sar_num = sar.num, .sar_den = sar.den,
        .color_primaries = par->color_primaries, .color_transfer = par->color_trc,
        .color_matrix = par->color_space, .color_range = par->color_range,
        .field_order = par->field_order,
        .bit_depth = pixfmt && pixfmt->nb_components ? pixfmt->comp[0].depth : 0,
        .output_width = options->output_width, .output_height = options->output_height,
        .video_id = s->id, .audio_id = a ? a->id : -1, .audio_count = audio_count,
        .playback_zero_us = p->format->start_time == AV_NOPTS_VALUE ? 0 : p->format->start_time,
        .stream_start_pts = s->start_time,
    };

    size_t matrix_size = 0;
    uint8_t *matrix = av_stream_get_side_data(s, AV_PKT_DATA_DISPLAYMATRIX, &matrix_size);
    rc = orthogonal_transform(matrix, matrix_size, &p->info.clockwise_turns, &p->info.mirror_x);
    if (rc < 0) {
        p->failure_detail = "Display matrix is not an orthogonal rotation or mirror";
        goto fail;
    }
    p->source_crop = (Crop){options->crop_x, options->crop_y,
        options->crop_width, options->crop_height};
    if ((rc = map_crop(p->info.width, square_width(p->info.width, p->info.height,
        p->info.sar_num, p->info.sar_den), p->info.height, p->info.clockwise_turns,
        p->info.mirror_x, &p->source_crop)) < 0) goto fail;

    stage = "source color qualification";
    p->failure_detail = gm_video_color_qualification(par->color_trc, par->color_primaries,
        par->color_space, par->color_range, par->format, par->codec_id,
        av_stream_get_side_data(s, AV_PKT_DATA_MASTERING_DISPLAY_METADATA, NULL) ||
        av_stream_get_side_data(s, AV_PKT_DATA_CONTENT_LIGHT_LEVEL, NULL),
        av_stream_get_side_data(s, AV_PKT_DATA_DOVI_CONF, NULL) ||
        av_stream_get_side_data(s, AV_PKT_DATA_DYNAMIC_HDR10_PLUS, NULL),
        av_stream_get_side_data(s, AV_PKT_DATA_ICC_PROFILE, NULL) != NULL);
    if (p->failure_detail) {
        rc = GM_UNQUALIFIED_COLOR;
        goto fail;
    }
    if ((rc = check_hdr_tables(p, par->color_trc)) < 0) goto fail;

    stage = "decoder open";
    const AVCodec *decoder = avcodec_find_decoder(par->codec_id);
    int reduction = permitted_reduction(p, decoder);
    rc = open_decoder(p, s, decoder, reduction);
    if (rc < 0 && reduction) rc = open_decoder(p, s, decoder, 0);
    if (rc < 0) goto fail;
    p->info.reduced_decode = p->codec->lowres;
    p->packet = av_packet_alloc();
    p->frame = av_frame_alloc();
    p->filtered = av_frame_alloc();
    if (!p->packet || !p->frame || !p->filtered) {
        rc = AVERROR(ENOMEM);
        goto fail;
    }
    *out = p;
    *info = p->info;
    return 0;
fail:
    failed(p, stage, rc, error, error_capacity);
    gm_video_normalizer_close(p);
    return rc;
}

static int decoded_frame(GmVideoNormalizer *p) {
    while (!interrupted(p)) {
        int rc = avcodec_receive_frame(p->codec, p->frame);
        if (rc == 0) {
            if (p->frame->flags & AV_FRAME_FLAG_CORRUPT || p->frame->decode_error_flags) {
                p->failure_detail = "Decoder reported a corrupt display frame";
                return AVERROR_INVALIDDATA;
            }
            return 1;
        }
        if (rc == AVERROR_EOF) return 0;
        if (rc != AVERROR(EAGAIN) || p->draining) return rc;
        rc = av_read_frame(p->format, p->packet);
        if (rc == AVERROR_EOF) {
            p->draining = 1;
            rc = avcodec_send_packet(p->codec, NULL);
            if (rc < 0 && rc != AVERROR_EOF) return rc;
            continue;
        }
        if (rc < 0) return rc;
        if (av_packet_get_side_data(p->packet, AV_PKT_DATA_ENCRYPTION_INFO, NULL) ||
            av_packet_get_side_data(p->packet, AV_PKT_DATA_ENCRYPTION_INIT_INFO, NULL)) {
            av_packet_unref(p->packet);
            p->failure_detail = "Encrypted packets cannot be normalized";
            return GM_ENCRYPTED_INPUT;
        }
        if (p->packet->stream_index == p->info.video_index)
            rc = avcodec_send_packet(p->codec, p->packet);
        av_packet_unref(p->packet);
        if (rc < 0) return rc;
    }
    return AVERROR_EXIT;
}

static int check_frame(GmVideoNormalizer *p, const AVFrame *f) {
    const GmVideoNormalizeInfo *i = &p->info;
    const int transfer = f->color_trc == AVCOL_TRC_UNSPECIFIED ? i->color_transfer : f->color_trc;
    const int color_matrix = f->colorspace == AVCOL_SPC_UNSPECIFIED ?
        i->color_matrix : f->colorspace;
    const int range = f->color_range == AVCOL_RANGE_UNSPECIFIED ? i->color_range : f->color_range;
    p->failure_detail = gm_video_color_qualification(
        transfer,
        f->color_primaries == AVCOL_PRI_UNSPECIFIED ? i->color_primaries : f->color_primaries,
        color_matrix, range, f->format, p->codec->codec_id,
        av_frame_get_side_data(f, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL),
        av_frame_get_side_data(f, AV_FRAME_DATA_DOVI_RPU_BUFFER) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_DOVI_METADATA) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_DYNAMIC_HDR_PLUS),
        av_frame_get_side_data(f, AV_FRAME_DATA_ICC_PROFILE) != NULL);
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(f->format);
    if (!p->failure_detail && !gm_video_is_hdr(transfer) && format &&
        !(format->flags & AV_PIX_FMT_FLAG_RGB) && !gm_video_sdr_matrix(color_matrix, i->height))
        p->failure_detail = "Source matrix is not qualified for SDR normalization";
    return p->failure_detail ? GM_UNQUALIFIED_COLOR : check_hdr_tables(p, transfer);
}

static int frame_format(GmVideoNormalizer *p, const AVFrame *f, FrameFormat *key) {
    const GmVideoNormalizeInfo *i = &p->info;
    if (!p->has_format || f->width != p->format_key.width ||
        f->height != p->format_key.height || f->format != p->format_key.pixel_format) {
        int rc = av_image_check_size2(f->width, f->height, GM_MAX_PIXELS, f->format, 0, NULL);
        if (rc < 0) return rc;
    }
    AVRational sar = f->sample_aspect_ratio;
    if (sar.num <= 0 || sar.den <= 0) sar = (AVRational){i->sar_num, i->sar_den};
    int32_t turns = i->clockwise_turns, mirror = i->mirror_x;
    const AVFrameSideData *transform = av_frame_get_side_data(f, AV_FRAME_DATA_DISPLAYMATRIX);
    if (transform && orthogonal_transform(transform->data, transform->size, &turns, &mirror) < 0) {
        p->failure_detail = "Decoded display matrix is not an orthogonal rotation or mirror";
        return GM_UNSUPPORTED_TRANSFORM;
    }
    *key = (FrameFormat){f->width, f->height, f->format, sar.num, sar.den, turns, mirror,
        f->colorspace == AVCOL_SPC_UNSPECIFIED ? i->color_matrix : f->colorspace,
        f->color_range == AVCOL_RANGE_UNSPECIFIED ? i->color_range : f->color_range,
        f->color_trc == AVCOL_TRC_UNSPECIFIED ? i->color_transfer : f->color_trc,
        f->color_primaries == AVCOL_PRI_UNSPECIFIED ? i->color_primaries : f->color_primaries,
        f->interlaced_frame || i->field_order > AV_FIELD_PROGRESSIVE};
    return 0;
}

static int same_format(FrameFormat a, FrameFormat b) {
    return a.width == b.width && a.height == b.height && a.pixel_format == b.pixel_format &&
        av_cmp_q((AVRational){a.sar_num, a.sar_den}, (AVRational){b.sar_num, b.sar_den}) == 0 &&
        a.turns == b.turns && a.mirror == b.mirror && a.matrix == b.matrix && a.range == b.range &&
        a.transfer == b.transfer && a.primaries == b.primaries && a.temporal == b.temporal;
}

static Crop scaled_crop(Crop crop, int width, int height, int target_w, int target_h) {
    const int x = (int)av_rescale_rnd(crop.x, target_w, width, AV_ROUND_DOWN);
    const int y = (int)av_rescale_rnd(crop.y, target_h, height, AV_ROUND_DOWN);
    const int right = (int)av_rescale_rnd(crop.x + crop.width, target_w, width, AV_ROUND_UP);
    const int bottom = (int)av_rescale_rnd(crop.y + crop.height, target_h, height, AV_ROUND_UP);
    return (Crop){x, y, right - x, bottom - y};
}

static int frame_crop(GmVideoNormalizer *p, Crop *crop, int *scale_w, int *scale_h,
        int *pad_w, int *pad_h) {
    const GmVideoNormalizeInfo *i = &p->info;
    const FrameFormat *key = &p->format_key;
    const int reduction = 1 << i->reduced_decode;
    const int odd = (p->options.manual_turns + key->turns) % 2;
    *pad_w = *scale_w = odd ? i->output_height : i->output_width;
    *pad_h = *scale_h = odd ? i->output_width : i->output_height;
    if (key->width == (i->width + reduction - 1) / reduction &&
        key->height == (i->height + reduction - 1) / reduction &&
        av_cmp_q((AVRational){key->sar_num, key->sar_den}, (AVRational){i->sar_num, i->sar_den}) == 0 &&
        key->turns == i->clockwise_turns && key->mirror == i->mirror_x) {
        *crop = scaled_crop(p->source_crop, i->width, i->height, key->width, key->height);
        return 0;
    }
    const int w = square_width(key->width, key->height, key->sar_num, key->sar_den);
    const int initial_w = square_width(i->width, i->height, i->sar_num, i->sar_den);
    if (!w || !initial_w) return AVERROR(EINVAL);
    const int initial_odd = i->clockwise_turns % 2;
    const int display_odd = key->turns % 2;
    Crop display = {p->options.crop_x, p->options.crop_y,
        p->options.crop_width, p->options.crop_height};
    if (display.width) display = scaled_crop(display,
        initial_odd ? i->height : initial_w, initial_odd ? initial_w : i->height,
        display_odd ? key->height : w, display_odd ? w : key->height);
    else display = (Crop){0, 0, display_odd ? key->height : w, display_odd ? w : key->height};
    const int crop_w = display_odd ? display.height : display.width;
    const int crop_h = display_odd ? display.width : display.height;
    // Keep changed aspect ratios undistorted on the same output canvas.
    *scale_w = (int)FFMAX(1, FFMIN(*pad_w, av_rescale_rnd(*pad_h, crop_w, crop_h, AV_ROUND_NEAR_INF)));
    *scale_h = (int)FFMAX(1, FFMIN(*pad_h, av_rescale_rnd(*pad_w, crop_h, crop_w, AV_ROUND_NEAR_INF)));
    *crop = display;
    return map_crop(key->width, w, key->height, key->turns, key->mirror, crop);
}

static const char *rotation_filters(int turns) {
    switch (turns) {
        case 1: return "transpose=clock,";
        case 2: return "hflip,vflip,";
        case 3: return "transpose=cclock,";
        default: return "";
    }
}

static int setup_graph(GmVideoNormalizer *p, const AVFrame *f, int matrix, int range) {
    const GmVideoNormalizeInfo *i = &p->info;
    const FrameFormat *key = &p->format_key;
    const AVPixFmtDescriptor *pixfmt = av_pix_fmt_desc_get(f->format);
    if (!pixfmt) return AVERROR_INVALIDDATA;
    const int transfer = f->color_trc == AVCOL_TRC_UNSPECIFIED ? i->color_transfer : f->color_trc;
    const int hdr = gm_video_is_hdr(transfer);
    const char *input_matrix = hdr ? "bt2020" :
        pixfmt->flags & AV_PIX_FMT_FLAG_RGB ? "auto" :
        gm_video_sdr_matrix(matrix, i->reduced_decode ? i->height : f->height);
    if (!input_matrix) {
        p->failure_detail = "Source matrix is not qualified for SDR normalization";
        return GM_UNQUALIFIED_COLOR;
    }
    Crop crop;
    int w, h, pad_w, pad_h;
    int rc = frame_crop(p, &crop, &w, &h, &pad_w, &pad_h);
    if (rc < 0) return rc;
    if (key->temporal && i->reduced_decode) {
        p->failure_detail = "Interlaced input requires full resolution decode";
        return GM_CHANGED_FORMAT;
    }
    char graph_description[1024], source_args[128], padding[64] = "";
    if (w != pad_w || h != pad_h)
        snprintf(padding, sizeof(padding), "pad=%d:%d:(ow-iw)/2:(oh-ih)/2,", pad_w, pad_h);
    const char *input_range = range == AVCOL_RANGE_JPEG || pixfmt->flags & AV_PIX_FMT_FLAG_RGB
        ? "full" : "auto";
    if (range == AVCOL_RANGE_MPEG && !(pixfmt->flags & AV_PIX_FMT_FLAG_RGB))
        input_range = "limited";
    int length = snprintf(graph_description, sizeof(graph_description),
        "%scrop=%d:%d:%d:%d:exact=1,"
        "scale=%d:%d:flags=%s:in_color_matrix=%s:in_range=%s:out_range=full,"
        "%sformat=rgb24,%s%s%s%ssetsar=1",
        key->temporal ? "bwdif=mode=send_frame:parity=auto:deint=interlaced," : "",
        crop.width, crop.height, crop.x, crop.y, w, h,
        p->options.spline ? "spline+full_chroma_int" : "bilinear",
        input_matrix, input_range, hdr ? gm_video_hdr_filters(transfer) : "",
        padding, key->mirror ? "hflip," : "",
        rotation_filters(key->turns), rotation_filters(p->options.manual_turns));
    if (length < 0 || (size_t)length >= sizeof(graph_description)) return AVERROR(EINVAL);
    snprintf(source_args, sizeof(source_args),
        "video_size=%dx%d:pix_fmt=%d:time_base=1/1:pixel_aspect=1/1",
        f->width, f->height, f->format);
    const AVFilter *source = avfilter_get_by_name("buffer");
    const AVFilter *sink = avfilter_get_by_name("buffersink");
    if (!source || !sink) return AVERROR_FILTER_NOT_FOUND;
    p->graph = avfilter_graph_alloc();
    if (!p->graph) return AVERROR(ENOMEM);
    p->graph->nb_threads = 1;
    rc = avfilter_graph_create_filter(&p->source, source, "input",
        source_args, NULL, p->graph);
    if (rc < 0) return rc;
    rc = avfilter_graph_create_filter(&p->sink, sink, "output", NULL, NULL, p->graph);
    if (rc < 0) return rc;
    if (hdr) {
        rc = gm_video_hdr_graph(p->graph, p->source, p->sink, graph_description, transfer);
        if (rc < 0) {
            p->failure_detail = "Could not initialize packaged HDR tone mapping filters or lookup tables";
            return rc;
        }
    } else {
        AVFilterInOut *inputs = avfilter_inout_alloc(), *outputs = avfilter_inout_alloc();
        if (inputs && outputs) {
            inputs->name = av_strdup("out");
            inputs->filter_ctx = p->sink;
            inputs->pad_idx = 0;
            outputs->name = av_strdup("in");
            outputs->filter_ctx = p->source;
            outputs->pad_idx = 0;
            if (inputs->name && outputs->name)
                rc = avfilter_graph_parse_ptr(p->graph, graph_description, &inputs, &outputs, NULL);
            else
                rc = AVERROR(ENOMEM);
        } else {
            rc = AVERROR(ENOMEM);
        }
        avfilter_inout_free(&inputs);
        avfilter_inout_free(&outputs);
    }
    if (rc >= 0) rc = avfilter_graph_config(p->graph, NULL);
    return rc;
}

static int feed_graph(GmVideoNormalizer *p, AVFrame *f, FrameTiming timing) {
    if (!p->graph) {
        int rc = setup_graph(p, f, p->format_key.matrix, p->format_key.range);
        if (rc < 0) return rc;
    }
    if (p->queue_count >= GM_TIMING_QUEUE) return AVERROR(ENOBUFS);
    p->timing[(p->queue_head + p->queue_count) % GM_TIMING_QUEUE] = timing;
    p->queue_count++;
#ifdef GM_MEASURE_DECODER
    p->peak_filter_queue = FFMAX(p->peak_filter_queue, (unsigned)p->queue_count);
#endif
    f->pts = p->graph_sequence++;
    f->duration = 1;
    return av_buffersrc_add_frame(p->source, f);
}

static int copy_frame(GmVideoNormalizer *p, uint8_t *rgb, int64_t *pts, int64_t *duration) {
    AVFrame *f = p->filtered;
    const int width = p->info.output_width, height = p->info.output_height;
    if (!p->queue_count || f->width != width || f->height != height ||
        f->format != AV_PIX_FMT_RGB24 || f->linesize[0] < width * 3)
        return AVERROR_INVALIDDATA;
    if (rgb)
        for (int y = 0; y < height; y++)
            memcpy(rgb + (size_t)y * width * 3,
                f->data[0] + (size_t)y * f->linesize[0], (size_t)width * 3);
    const FrameTiming timing = p->timing[p->queue_head];
    p->queue_head = (p->queue_head + 1) % GM_TIMING_QUEUE;
    p->queue_count--;
    *pts = timing.pts;
    *duration = timing.duration;
    p->returned_format_generation = timing.format_generation;
    return 1;
}

int gm_video_normalizer_next(GmVideoNormalizer *p,
        uint8_t *rgb, int capacity, int64_t *pts, int64_t *duration,
        char *error, int error_capacity) {
    const char *stage = "frame buffer";
    if (!p || !pts || !duration || capacity < 0 ||
        (rgb && (!p->info.output_width ||
         capacity != p->info.output_width * p->info.output_height * 3)))
        return failed(NULL, stage, AVERROR(EINVAL), error, error_capacity);
    begin_request(p, GM_NEXT_MS);
    int rc = AVERROR_EXIT;
    while (!interrupted(p)) {
        if (p->graph) {
            stage = "pixel normalization";
            rc = av_buffersink_get_frame(p->sink, p->filtered);
            if (rc == 0) {
                rc = copy_frame(p, rgb, pts, duration);
                av_frame_unref(p->filtered);
                if (rc > 0) return rc;
                break;
            }
            if (rc == AVERROR_EOF) {
                if (p->queue_count) {
                    rc = AVERROR_INVALIDDATA;
                    break;
                }
                reset_graph(p);
                if (!p->pending_frame) return 0;
            } else if (rc != AVERROR(EAGAIN) || p->filter_draining) {
                break;
            }
        }
        if (!p->pending_frame) {
            stage = "packet read or video decode";
            rc = decoded_frame(p);
            if (rc < 0) break;
            if (rc == 0) {
                if (!p->graph) return 0;
                stage = "normalization drain";
                p->filter_draining = 1;
                rc = av_buffersrc_add_frame(p->source, NULL);
                if (rc < 0) break;
                continue;
            }
            p->pending_frame = 1;
        }
        AVFrame *f = p->frame;
        stage = "decoded frame qualification";
        if ((rc = check_frame(p, f)) < 0) break;
        FrameFormat format;
        if ((rc = frame_format(p, f, &format)) < 0) break;
        const int changed = p->has_format && !same_format(p->format_key, format);
        if (changed && p->graph) {
            stage = "normalization format transition";
            p->filter_draining = 1;
            rc = av_buffersrc_add_frame(p->source, NULL);
            if (rc < 0) break;
            continue;
        }
        p->format_generation += changed;
        p->format_key = format;
        p->has_format = 1;
        p->pending_frame = 0;
        const FrameTiming timing = {f->best_effort_timestamp, f->duration,
            (p->format_generation & UINT32_C(0x3fffffff)) |
            (gm_video_is_hdr(format.transfer) ? UINT32_C(0x80000000) : 0) |
            (format.temporal ? UINT32_C(0x40000000) : 0)};
        if (!rgb && (!p->info.output_width || !format.temporal)) {
            *pts = timing.pts;
            *duration = timing.duration;
            p->returned_format_generation = timing.format_generation;
            av_frame_unref(f);
            return 1;
        }
        stage = "pixel normalization";
        rc = feed_graph(p, f, timing);
        av_frame_unref(f);
        if (rc < 0) break;
    }
    av_frame_unref(p->frame);
    if (interrupted(p)) rc = AVERROR_EXIT;
    return failed(p, stage, rc, error, error_capacity);
}

uint32_t gm_video_normalizer_frame_format(const GmVideoNormalizer *p) {
    return p->returned_format_generation;
}

int gm_video_normalizer_seek(GmVideoNormalizer *p, int64_t pts,
        char *error, int error_capacity) {
    const char *stage = "seek anchor";
    if (!p || pts == AV_NOPTS_VALUE)
        return failed(NULL, stage, AVERROR(EINVAL), error, error_capacity);
    begin_request(p, GM_NEXT_MS);
    int rc = av_seek_frame(p->format, p->info.video_index, pts, AVSEEK_FLAG_BACKWARD);
    if (rc < 0) return failed(p, stage, rc, error, error_capacity);
    avcodec_flush_buffers(p->codec);
    av_packet_unref(p->packet);
    av_frame_unref(p->frame);
    av_frame_unref(p->filtered);
    reset_graph(p);
    p->draining = 0;
    p->pending_frame = 0;
    return 0;
}
