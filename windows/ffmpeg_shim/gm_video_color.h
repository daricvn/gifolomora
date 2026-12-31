#ifndef GM_VIDEO_COLOR_H
#define GM_VIDEO_COLOR_H

#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>

int gm_video_is_hdr(enum AVColorTransferCharacteristic transfer);
const char *gm_video_color_qualification(enum AVColorTransferCharacteristic transfer,
    enum AVColorPrimaries primaries, enum AVColorSpace matrix,
    enum AVColorRange range, enum AVPixelFormat pixel_format, enum AVCodecID codec,
    int hdr_side_data, int dynamic_hdr, int icc_profile);
const char *gm_video_sdr_matrix(enum AVColorSpace matrix, int height);

/* Append after scaling and before packing RGB24. Peak uses 100 cd/m² units. */
const char *gm_video_hdr_filters(enum AVColorTransferCharacteristic transfer);
int gm_video_hdr_available(enum AVColorTransferCharacteristic transfer);
int gm_video_hdr_graph(AVFilterGraph *graph, AVFilterContext *source,
    AVFilterContext *sink, const char *description, enum AVColorTransferCharacteristic transfer);

#endif
