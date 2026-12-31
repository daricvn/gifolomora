/* Experimental RGB24 PNG/MOV writer for a contiguous, zero-based timeline. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>

typedef struct {
    AVFormatContext *format;
    AVCodecContext *codec;
    AVStream *stream;
    AVFrame *frame;
    AVPacket *packet;
    struct SwsContext *scale;
    int input_width, input_height;
    int frame_size, failed;
    int64_t next_pts;
} GmFrameWriter;

static struct SwsContext *rgb_scaler(int input_width, int input_height,
        int width, int height, int spline) {
    return sws_getContext(input_width, input_height, AV_PIX_FMT_RGB24,
        width, height, AV_PIX_FMT_RGB24, spline ? SWS_SPLINE : SWS_LANCZOS,
        NULL, NULL, NULL);
}

/* Input has 64 padding bytes. An aligned output frame lets swscale use SIMD
 * even when the final packed row is only a few pixels wide. */
__declspec(dllexport) int gm_frame_resample(const uint8_t *input,
        int input_width, int input_height, uint8_t *output, int width, int height,
        int spline) {
    struct SwsContext *scale = rgb_scaler(input_width, input_height, width, height, spline);
    if (!scale) return AVERROR(EINVAL);
    const uint8_t *in[4] = {input};
    const int in_stride[4] = {input_width * 3};
    uint8_t *out[4] = {0};
    int out_stride[4] = {0};
    int rc = av_image_alloc(out, out_stride, width, height, AV_PIX_FMT_RGB24, 32);
    if (rc >= 0) {
        rc = sws_scale(scale, in, in_stride, 0, input_height, out, out_stride);
        if (rc == height) {
            for (int y = 0; y < height; y++)
                memcpy(output + (size_t)y * width * 3, out[0] + (size_t)y * out_stride[0],
                    width * 3);
            rc = 0;
        } else {
            rc = AVERROR_INVALIDDATA;
        }
    }
    av_freep(&out[0]);
    sws_freeContext(scale);
    return rc;
}

static void writer_free(GmFrameWriter *w) {
    if (!w) return;
    sws_freeContext(w->scale);
    av_frame_free(&w->frame);
    av_packet_free(&w->packet);
    avcodec_free_context(&w->codec);
    if (w->format && w->format->pb) avio_closep(&w->format->pb);
    avformat_free_context(w->format);
    free(w);
}

__declspec(dllexport) int gm_frame_writer_open_scaled(const char *path,
        int input_width, int input_height, int width, int height,
        int num, int den, GmFrameWriter **out) {
    if (!out) return AVERROR(EINVAL);
    *out = NULL;
    if (!path || width <= 0 || height <= 0 || num <= 0 || den <= 0)
        return AVERROR(EINVAL);
    int size = av_image_get_buffer_size(AV_PIX_FMT_RGB24, input_width, input_height, 1);
    if (size < 0) return size;
    const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_PNG);
    if (!codec) return AVERROR_ENCODER_NOT_FOUND;
    GmFrameWriter *w = calloc(1, sizeof(*w));
    if (!w) return AVERROR(ENOMEM);
    w->frame_size = size;
    w->input_width = input_width;
    w->input_height = input_height;
    int rc;
    if (input_width != width || input_height != height) {
        w->scale = rgb_scaler(input_width, input_height, width, height, 0);
        if (!w->scale) { rc = AVERROR(EINVAL); goto fail; }
    }
    rc = avformat_alloc_output_context2(&w->format, NULL, "mov", path);
    if (rc < 0) goto fail;
    w->stream = avformat_new_stream(w->format, NULL);
    w->codec = avcodec_alloc_context3(codec);
    w->frame = av_frame_alloc();
    w->packet = av_packet_alloc();
    if (!w->stream || !w->codec || !w->frame || !w->packet) {
        rc = AVERROR(ENOMEM);
        goto fail;
    }
    w->codec->width = width;
    w->codec->height = height;
    w->codec->pix_fmt = AV_PIX_FMT_RGB24;
    w->codec->time_base = (AVRational){num, den};
    w->codec->thread_count = 1;
    w->stream->time_base = w->codec->time_base;
    if (w->format->oformat->flags & AVFMT_GLOBALHEADER)
        w->codec->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if ((rc = av_opt_set_int(w->format->priv_data, "video_track_timescale", den, 0)) < 0 ||
        (rc = av_opt_set_int(w->format->priv_data, "movie_timescale", den, 0)) < 0 ||
        (rc = avcodec_open2(w->codec, codec, NULL)) < 0 ||
        (rc = avcodec_parameters_from_context(w->stream->codecpar, w->codec)) < 0 ||
        (rc = avio_open(&w->format->pb, path, AVIO_FLAG_WRITE)) < 0 ||
        (rc = avformat_write_header(w->format, NULL)) < 0) goto fail;
    if (av_cmp_q(w->stream->time_base, (AVRational){1, den}) != 0) {
        rc = AVERROR(EINVAL);
        goto fail;
    }
    w->frame->format = AV_PIX_FMT_RGB24;
    w->frame->width = width;
    w->frame->height = height;
    if ((rc = av_frame_get_buffer(w->frame, 0)) < 0) goto fail;
    *out = w;
    return 0;
fail:
    writer_free(w);
    return rc;
}

__declspec(dllexport) int gm_frame_writer_open(const char *path, int width,
        int height, int num, int den, GmFrameWriter **out) {
    return gm_frame_writer_open_scaled(path, width, height, width, height, num, den, out);
}

/* MOV stores sample durations as consecutive decode timestamp differences.
 * Reject gaps, overlaps, and values outside the muxer's sample delta range. */
__declspec(dllexport) int gm_frame_writer_write(GmFrameWriter *w, const uint8_t *rgb,
        int size, int64_t pts, int64_t duration) {
    if (!w || w->failed) return AVERROR(EINVAL);
    int scale = w->codec->time_base.num;
    int rc = AVERROR(EINVAL);
    if (!rgb || size != w->frame_size || pts != w->next_pts ||
        duration <= 0 || duration > INT32_MAX / scale ||
        pts > INT64_MAX / scale - duration) goto fail;
    if ((rc = av_frame_make_writable(w->frame)) < 0) goto fail;
    int row = w->input_width * 3;
    if (w->scale) {
        /* The caller provides AV_INPUT_BUFFER_PADDING_SIZE zeroed bytes. */
        const uint8_t *planes[4] = {rgb, NULL, NULL, NULL};
        const int strides[4] = {row, 0, 0, 0};
        if (sws_scale(w->scale, planes, strides, 0, w->input_height,
            w->frame->data, w->frame->linesize) != w->codec->height) {
            rc = AVERROR_INVALIDDATA;
            goto fail;
        }
    } else {
        for (int y = 0; y < w->codec->height; y++)
            memcpy(w->frame->data[0] + (size_t)y * w->frame->linesize[0],
                rgb + (size_t)y * row, row);
    }
    w->frame->pts = pts;
    w->frame->duration = duration;
    if ((rc = avcodec_send_frame(w->codec, w->frame)) < 0 ||
        (rc = avcodec_receive_packet(w->codec, w->packet)) < 0) goto fail;
    if (w->packet->pts != pts || w->packet->dts != pts) {
        rc = AVERROR_INVALIDDATA;
        goto fail;
    }
    w->packet->duration = duration;
    av_packet_rescale_ts(w->packet, w->codec->time_base, w->stream->time_base);
    w->packet->stream_index = w->stream->index;
    if ((rc = av_interleaved_write_frame(w->format, w->packet)) < 0) goto fail;
    w->next_pts = pts + duration;
    return 0;
fail:
    w->failed = 1;
    return rc;
}

/* Finish consumes the handle. Caller owns and removes any partial file. */
__declspec(dllexport) int gm_frame_writer_finish(GmFrameWriter *w) {
    if (!w) return AVERROR(EINVAL);
    int rc = w->failed || !w->next_pts ? AVERROR(EINVAL) : av_write_trailer(w->format);
    if (w->format->pb) {
        int close_rc = avio_closep(&w->format->pb);
        if (rc >= 0) rc = close_rc;
    }
    writer_free(w);
    return rc;
}

__declspec(dllexport) void gm_frame_writer_abort(GmFrameWriter *w) {
    writer_free(w);
}
