#ifndef GM_VIDEO_NORMALIZER_H
#define GM_VIDEO_NORMALIZER_H

#include <stdint.h>
#include <windows.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifdef GM_VIDEO_NORMALIZER_BUILD
#define GM_VIDEO_NORMALIZER_EXPORT __declspec(dllexport)
#else
#define GM_VIDEO_NORMALIZER_EXPORT
#endif

typedef struct GmVideoNormalizer GmVideoNormalizer;

typedef struct GmVideoNormalizeOptions {
    int32_t version, video_index, audio_index;
    int32_t crop_x, crop_y, crop_width, crop_height;
    int32_t output_width, output_height, manual_turns, spline, force_full_decode;
} GmVideoNormalizeOptions;

typedef struct GmVideoNormalizeInfo {
    int32_t width, height, time_num, time_den;
    int32_t video_index, audio_index, audio_channels, fps_num, fps_den;
    int32_t sar_num, sar_den, clockwise_turns, mirror_x;
    int32_t color_primaries, color_transfer, color_matrix, color_range;
    int32_t field_order, bit_depth, output_width, output_height;
    int32_t video_id, audio_id, audio_count, reduced_decode;
    int32_t reserved[5];
    int64_t playback_zero_us, stream_start_pts;
} GmVideoNormalizeInfo;

// The worker owns the file and cancel handles. The normalizer borrows them.
GM_VIDEO_NORMALIZER_EXPORT int gm_video_normalizer_open(HANDLE file, HANDLE cancel,
    const GmVideoNormalizeOptions *options, GmVideoNormalizer **out,
    GmVideoNormalizeInfo *info, char *error, int error_capacity);
GM_VIDEO_NORMALIZER_EXPORT int gm_video_normalizer_next(GmVideoNormalizer *normalizer, uint8_t *rgb,
    int capacity, int64_t *pts, int64_t *duration, char *error, int error_capacity);
// High bits mark HDR and interlacing. The rest identify the format generation.
GM_VIDEO_NORMALIZER_EXPORT uint32_t gm_video_normalizer_frame_format(
    const GmVideoNormalizer *normalizer);
GM_VIDEO_NORMALIZER_EXPORT int gm_video_normalizer_seek(GmVideoNormalizer *normalizer, int64_t pts,
    char *error, int error_capacity);
GM_VIDEO_NORMALIZER_EXPORT void gm_video_normalizer_close(GmVideoNormalizer *normalizer);

// Exported only by the opt-in decoder measurement build.
typedef struct GmVideoDecodeMetrics {
    uint32_t peak_surfaces, allocations, peak_filter_queue, threads;
} GmVideoDecodeMetrics;
#ifdef GM_MEASURE_DECODER
GM_VIDEO_NORMALIZER_EXPORT
#endif
int gm_video_normalizer_measure(
    GmVideoNormalizer *normalizer, GmVideoDecodeMetrics *metrics);

#undef GM_VIDEO_NORMALIZER_EXPORT

#ifdef __cplusplus
}
#endif

#endif
