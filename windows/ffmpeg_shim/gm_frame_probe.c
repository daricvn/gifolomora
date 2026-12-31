/* Sequential RGB decoder. The strict entry point checks model input limits. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avstring.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>

typedef struct {
    AVFormatContext *format;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    AVFrame *rgb_frame;
    struct SwsContext *sws;
    int stream, draining, width, height, strict, h264, spline;
    int audio_stream, audio_channels;
} GmFrameProbe;

/* Strict-probe failures shared with VideoFrameProbeError. */
enum {
    GM_VIDEO_CONTAINER = -20001,
    GM_VIDEO_CODEC = -20002,
    GM_VIDEO_ASPECT = -20003,
    GM_VIDEO_FORMAT = -20004,
    GM_VIDEO_TRACKS = -20005
};

static int near_square_pixels(AVRational sar, int width, int height) {
    if (!sar.num || !sar.den) return 1;
    if (sar.num < 0 || sar.den < 0) return 0;
    int short_edge = width < height ? width : height;
    int smaller = sar.num < sar.den ? sar.num : sar.den;
    /* FFmpeg's even-size resize can attach a SAR to preserve display aspect.
     * Treat it as square when normalizing changes the short edge by at most
     * one pixel in either orientation. */
    return llabs((int64_t)sar.num - sar.den) * short_edge <= smaller;
}

__declspec(dllexport) void gm_frame_probe_close(GmFrameProbe *p) {
    if (!p) return;
    sws_freeContext(p->sws);
    av_frame_free(&p->frame);
    av_frame_free(&p->rgb_frame);
    av_packet_free(&p->packet);
    avcodec_free_context(&p->codec);
    avformat_close_input(&p->format);
    free(p);
}

/* Caller owns handle; timestamps are in the returned stream time base.
 * This probe does not validate color profiles or eligibility. */
static int supported_dimensions(int width, int height, int major, int minor) {
    return width > 0 && height > 0 &&
        ((width <= major && height <= minor) || (width <= minor && height <= major));
}

static int open_probe(const char *path, GmFrameProbe **out,
        int *width, int *height, int *time_num, int *time_den,
        int strict, int major, int minor) {
    int rc;
    const AVCodec *decoder = NULL;
    if (!path || !out || !width || !height || !time_num || !time_den)
        return AVERROR(EINVAL);
    GmFrameProbe *p = calloc(1, sizeof(*p));
    if (!p) return AVERROR(ENOMEM);
    *out = NULL;
    AVDictionary *options = NULL;
    if (strict) av_dict_set(&options, "protocol_whitelist", "file", 0);
    rc = avformat_open_input(&p->format, path, NULL, &options);
    av_dict_free(&options);
    if (rc < 0) goto fail;
    if (strict && !av_match_name("mov", p->format->iformat->name)) {
        rc = GM_VIDEO_CONTAINER; goto fail;
    }
    if ((rc = avformat_find_stream_info(p->format, NULL)) < 0 ||
        (rc = av_find_best_stream(p->format, AVMEDIA_TYPE_VIDEO, -1, -1, &decoder, 0)) < 0)
        goto fail;
    p->stream = rc;
    AVStream *s = p->format->streams[p->stream];
    if (strict && s->codecpar->codec_id != AV_CODEC_ID_H264 &&
        s->codecpar->codec_id != AV_CODEC_ID_PNG) {
        rc = GM_VIDEO_CODEC; goto fail;
    }
    p->codec = avcodec_alloc_context3(decoder);
    p->packet = av_packet_alloc();
    p->frame = av_frame_alloc();
    p->rgb_frame = av_frame_alloc();
    if (!p->codec || !p->packet || !p->frame || !p->rgb_frame) {
        rc = AVERROR(ENOMEM);
        goto fail;
    }
    if ((rc = avcodec_parameters_to_context(p->codec, s->codecpar)) < 0) goto fail;
    if (strict) {
        /* libavcodec checks aligned dimensions before returning the display crop.
         * Allow its padding, then validate every displayed frame independently. */
        p->codec->max_pixels = ((major + 127) & ~127) * ((minor + 127) & ~127);
        p->codec->thread_count = 1;
    }
    if ((rc = avcodec_open2(p->codec, decoder, NULL)) < 0) goto fail;
    p->width = p->codec->width;
    p->height = p->codec->height;
    if (strict && !supported_dimensions(p->width, p->height, major, minor)) {
        rc = AVERROR(EINVAL); goto fail;
    }
    p->rgb_frame->format = AV_PIX_FMT_RGB24;
    p->rgb_frame->width = p->width;
    p->rgb_frame->height = p->height;
    if ((rc = av_frame_get_buffer(p->rgb_frame, 0)) < 0) goto fail;
    *width = p->width; *height = p->height;
    *time_num = s->time_base.num; *time_den = s->time_base.den;
    *out = p;
    return 0;
fail:
    gm_frame_probe_close(p);
    return rc;
}

__declspec(dllexport) int gm_frame_probe_open(const char *path, GmFrameProbe **out,
        int *width, int *height, int *time_num, int *time_den) {
    return open_probe(path, out, width, height, time_num, time_den, 0, 0, 0);
}

static int open_strict(const char *path, GmFrameProbe **out,
        int *width, int *height, int *time_num, int *time_den,
        int major, int minor) {
    int rc = open_probe(path, out, width, height, time_num, time_den, 1, major, minor);
    if (rc < 0) return rc;
    GmFrameProbe *p = *out;
    AVStream *s = p->format->streams[p->stream];
    AVRational sar = s->sample_aspect_ratio;
    p->h264 = s->codecpar->codec_id == AV_CODEC_ID_H264;
    if (!near_square_pixels(sar, p->width, p->height)) {
        gm_frame_probe_close(p); *out = NULL; return GM_VIDEO_ASPECT;
    }
    if (s->disposition & AV_DISPOSITION_ATTACHED_PIC) {
        gm_frame_probe_close(p); *out = NULL; return GM_VIDEO_TRACKS;
    }
    if (av_stream_get_side_data(s, AV_PKT_DATA_DISPLAYMATRIX, NULL) ||
        av_stream_get_side_data(s, AV_PKT_DATA_ICC_PROFILE, NULL) ||
        av_stream_get_side_data(s, AV_PKT_DATA_MASTERING_DISPLAY_METADATA, NULL) ||
        av_stream_get_side_data(s, AV_PKT_DATA_CONTENT_LIGHT_LEVEL, NULL)) {
        gm_frame_probe_close(p); *out = NULL; return GM_VIDEO_FORMAT;
    }
    int audio_count = 0, default_count = 0, last_audio = -1, default_audio = -1;
    for (unsigned int i = 0; i < p->format->nb_streams; i++) {
        AVStream *stream = p->format->streams[i];
        if (stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && (int)i != p->stream &&
            !(stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
            gm_frame_probe_close(p); *out = NULL; return GM_VIDEO_TRACKS;
        }
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) continue;
        audio_count++;
        last_audio = (int)i;
        if (stream->disposition & AV_DISPOSITION_DEFAULT) {
            default_count++;
            default_audio = (int)i;
        }
    }
    p->audio_stream = audio_count == 0 ? -1 :
        audio_count == 1 ? last_audio : default_count == 1 ? default_audio : -2;
    if (p->audio_stream >= 0) {
        const AVChannelLayout *layout =
            &p->format->streams[p->audio_stream]->codecpar->ch_layout;
        AVChannelLayout mono = AV_CHANNEL_LAYOUT_MONO, stereo = AV_CHANNEL_LAYOUT_STEREO;
        if (av_channel_layout_compare(layout, &mono) == 0 ||
            av_channel_layout_compare(layout, &stereo) == 0)
            p->audio_channels = layout->nb_channels;
    }
    p->strict = 1;
    return 0;
}

/* Metadata layout shared with VideoFrameProbe. Audio index -2 is ambiguous. */
__declspec(dllexport) int gm_frame_probe_open_timeline(const char *path, GmFrameProbe **out,
        int major, int minor, int spline, int *metadata) {
    if (!metadata || major <= 0 || major > 1280 || minor <= 0 || minor > 720)
        return AVERROR(EINVAL);
    int rc = open_strict(path, out, metadata, metadata + 1, metadata + 2,
        metadata + 3, major, minor);
    if (rc < 0) return rc;
    GmFrameProbe *p = *out;
    p->spline = spline;
    metadata[4] = p->stream;
    metadata[5] = p->audio_stream;
    metadata[6] = p->audio_channels;
    return 0;
}

static int eligible_frame(const GmFrameProbe *p, const AVFrame *f) {
    AVRational sar = f->sample_aspect_ratio;
    if (!near_square_pixels(sar, f->width, f->height)) return GM_VIDEO_ASPECT;
    if (f->interlaced_frame ||
        av_frame_get_side_data(f, AV_FRAME_DATA_DISPLAYMATRIX) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_ICC_PROFILE) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA) ||
        av_frame_get_side_data(f, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL))
        return GM_VIDEO_FORMAT;
    if (f->color_trc != AVCOL_TRC_UNSPECIFIED && f->color_trc != AVCOL_TRC_BT709 &&
        f->color_trc != AVCOL_TRC_SMPTE170M && f->color_trc != AVCOL_TRC_IEC61966_2_1)
        return GM_VIDEO_FORMAT;
    if (f->color_primaries != AVCOL_PRI_UNSPECIFIED &&
        f->color_primaries != AVCOL_PRI_BT709 &&
        f->color_primaries != AVCOL_PRI_SMPTE170M &&
        f->color_primaries != AVCOL_PRI_BT470BG)
        return GM_VIDEO_FORMAT;
    if (!p->h264) return f->format == AV_PIX_FMT_RGB24 ? 0 : GM_VIDEO_FORMAT;
    return (f->format == AV_PIX_FMT_YUV420P || f->format == AV_PIX_FMT_YUVJ420P ||
            f->format == AV_PIX_FMT_YUV444P || f->format == AV_PIX_FMT_YUVJ444P) &&
        (f->colorspace == AVCOL_SPC_UNSPECIFIED || f->colorspace == AVCOL_SPC_BT709 ||
            f->colorspace == AVCOL_SPC_SMPTE170M || f->colorspace == AVCOL_SPC_BT470BG)
        ? 0 : GM_VIDEO_FORMAT;
}

/* Returns 1 frame, 0 EOF, or negative AVERROR. Buffer must hold width*height*3.
 * Dynamic dimensions are rejected. Missing timestamps remain AV_NOPTS_VALUE. */
__declspec(dllexport) int gm_frame_probe_next(GmFrameProbe *p, uint8_t *rgb,
        int capacity, int64_t *pts, int64_t *duration) {
    int rc;
    if (!p || !pts || !duration || capacity < 0) return AVERROR(EINVAL);
    for (;;) {
        rc = avcodec_receive_frame(p->codec, p->frame);
        if (rc == 0) {
            AVFrame *f = p->frame;
            int size = av_image_get_buffer_size(AV_PIX_FMT_RGB24, f->width, f->height, 1);
            if (p->strict && (rc = eligible_frame(p, f)) < 0) {
                av_frame_unref(f); return rc;
            }
            if (f->width != p->width || f->height != p->height ||
                size < 0 || (rgb && capacity < size)) {
                av_frame_unref(f); return AVERROR(EINVAL);
            }
            *pts = p->strict ? f->pts : f->best_effort_timestamp;
            *duration = f->duration;
            if (!rgb) { av_frame_unref(f); return 1; }
            p->sws = sws_getCachedContext(p->sws, f->width, f->height, f->format,
                f->width, f->height, AV_PIX_FMT_RGB24,
                p->spline ? SWS_SPLINE | SWS_FULL_CHR_H_INT : SWS_BILINEAR, NULL, NULL, NULL);
            if (!p->sws) { av_frame_unref(f); return AVERROR(ENOMEM); }
            if (p->strict && p->h264) {
                /* Untagged low-resolution YUV is interpreted as limited BT.601. */
                const int *coeff = sws_getCoefficients(
                    f->colorspace == AVCOL_SPC_BT709 ? SWS_CS_ITU709 : SWS_CS_ITU601);
                int full = f->color_range == AVCOL_RANGE_JPEG ||
                    f->format == AV_PIX_FMT_YUVJ420P || f->format == AV_PIX_FMT_YUVJ444P;
                if (sws_setColorspaceDetails(p->sws, coeff, full, coeff, 1, 0, 1 << 16, 1 << 16) < 0) {
                    av_frame_unref(f); return AVERROR(EINVAL);
                }
            }
            rc = sws_scale(p->sws, (const uint8_t *const *)f->data, f->linesize,
                0, f->height, p->rgb_frame->data, p->rgb_frame->linesize);
            if (rc != p->height) { av_frame_unref(f); return AVERROR(EINVAL); }
            int row = p->width * 3;
            for (int y = 0; y < p->height; y++)
                memcpy(rgb + (size_t)y * row,
                    p->rgb_frame->data[0] + (size_t)y * p->rgb_frame->linesize[0], row);
            av_frame_unref(f);
            return 1;
        }
        if (rc == AVERROR_EOF) return 0;
        if (rc != AVERROR(EAGAIN) || p->draining) return rc;
        do {
            rc = av_read_frame(p->format, p->packet);
            if (rc < 0) {
                if (rc != AVERROR_EOF) return rc;
                p->draining = 1;
                rc = avcodec_send_packet(p->codec, NULL);
                break;
            }
            if (p->packet->stream_index == p->stream) {
                rc = avcodec_send_packet(p->codec, p->packet);
                av_packet_unref(p->packet);
                break;
            }
            av_packet_unref(p->packet);
        } while (1);
        if (rc < 0 && rc != AVERROR_EOF) return rc;
    }
}
