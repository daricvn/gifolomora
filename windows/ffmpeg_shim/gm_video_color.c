#include "gm_video_color.h"

#include <windows.h>
#include <string.h>
#include <wchar.h>

int gm_video_is_hdr(enum AVColorTransferCharacteristic transfer) {
    return transfer == AVCOL_TRC_SMPTE2084 || transfer == AVCOL_TRC_ARIB_STD_B67;
}

const char *gm_video_color_qualification(enum AVColorTransferCharacteristic transfer,
        enum AVColorPrimaries primaries, enum AVColorSpace matrix,
        enum AVColorRange range, enum AVPixelFormat pixel_format, enum AVCodecID codec,
        int hdr_side_data, int dynamic_hdr, int icc_profile) {
    if (icc_profile)
        return "Embedded ICC color profile is not qualified for normalization";
    if (dynamic_hdr)
        return "Dolby Vision and dynamic HDR metadata are not qualified for tone mapping";
    if (gm_video_is_hdr(transfer)) {
        if (primaries != AVCOL_PRI_BT2020 || matrix != AVCOL_SPC_BT2020_NCL)
            return "HDR tone mapping requires BT.2020 primaries and non-constant luminance matrix";
        if (range != AVCOL_RANGE_MPEG)
            return "HDR tone mapping requires tagged limited-range video";
        if (pixel_format != AV_PIX_FMT_YUV420P10LE && pixel_format != AV_PIX_FMT_YUV444P10LE)
            return "HDR tone mapping requires a qualified 10-bit YUV 4:2:0 or 4:4:4 raster";
        if ((codec != AV_CODEC_ID_HEVC && codec != AV_CODEC_ID_VP9 &&
             codec != AV_CODEC_ID_AV1 && codec != AV_CODEC_ID_H264 &&
             codec != AV_CODEC_ID_FFV1) ||
            (pixel_format == AV_PIX_FMT_YUV444P10LE && codec != AV_CODEC_ID_FFV1))
            return "HDR tone mapping is not qualified for this decoder and raster";
        return NULL;
    }
    if (hdr_side_data)
        return "HDR metadata is present without a supported PQ or HLG transfer";
    if (primaries != AVCOL_PRI_UNSPECIFIED &&
        primaries != AVCOL_PRI_BT709 &&
        primaries != AVCOL_PRI_SMPTE170M &&
        primaries != AVCOL_PRI_BT470BG)
        return "Source color primaries are not qualified for normalization";
    if (transfer != AVCOL_TRC_UNSPECIFIED &&
        transfer != AVCOL_TRC_BT709 &&
        transfer != AVCOL_TRC_SMPTE170M &&
        transfer != AVCOL_TRC_IEC61966_2_1 &&
        transfer != AVCOL_TRC_GAMMA22 && transfer != AVCOL_TRC_GAMMA28)
        return "Source transfer is not qualified for normalization";
    return NULL;
}

const char *gm_video_hdr_filters(enum AVColorTransferCharacteristic transfer) {
    #define RGB_PREFIX "format=gbrpf32le," \
        "colorchannelmixer=rr=1.0039215686:gg=1.0039215686:bb=1.0039215686,"
    #define TONE_PREFIX "setparams=color_trc=linear,tonemap=mobius:param=0.3:desat=0:peak="
    #define BT709_TAIL "colorchannelmixer=rr=1.660491:rg=-0.587641:rb=-0.072850:" \
        "gr=-0.124550:gg=1.132900:gb=-0.008349:br=-0.018151:bg=-0.100579:bb=1.118730," \
        "lut1d@hdr_oetf,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709,"
    // swscale's limited-range float white is 255/256 on qualified paths.
    return transfer == AVCOL_TRC_SMPTE2084
        ? RGB_PREFIX "lut1d@hdr_eotf," TONE_PREFIX "100," BT709_TAIL
        : RGB_PREFIX "lut3d@hdr_eotf=interp=tetrahedral," TONE_PREFIX "10," BT709_TAIL;
    #undef RGB_PREFIX
    #undef TONE_PREFIX
    #undef BT709_TAIL
}

typedef struct {
    HANDLE handle;
    char *utf8;
} Lut;

static void close_lut(Lut *lut) {
    if (lut->handle != INVALID_HANDLE_VALUE) CloseHandle(lut->handle);
    av_free(lut->utf8);
}

static int open_lut(Lut *lut, const wchar_t *name) {
    // LUTs live beside this DLL. Hold each read-only file during filter init so
    // it cannot be swapped for another file after the bounded size check.
    HMODULE module;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
        GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&open_lut, &module))
        return AVERROR(EIO);
    wchar_t path[32768];
    DWORD count = GetModuleFileNameW(module, path, FF_ARRAY_ELEMS(path));
    if (!count || count >= FF_ARRAY_ELEMS(path)) return AVERROR(EIO);
    wchar_t *separator = wcsrchr(path, L'\\');
    if (!separator || (size_t)(separator - path) + wcslen(name) + 2 > FF_ARRAY_ELEMS(path))
        return AVERROR(EINVAL);
    wcscpy(separator + 1, name);
    lut->handle = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (lut->handle == INVALID_HANDLE_VALUE) return AVERROR(ENOENT);
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(lut->handle, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
        info.nFileSizeHigh || !info.nFileSizeLow || info.nFileSizeLow > 2 * 1024 * 1024)
        return AVERROR_INVALIDDATA;
    count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, NULL, 0, NULL, NULL);
    if (!count) return AVERROR(EINVAL);
    lut->utf8 = av_malloc(count);
    if (!lut->utf8) return AVERROR(ENOMEM);
    return WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1,
        lut->utf8, count, NULL, NULL) ? 0 : AVERROR(EINVAL);
}

static int open_luts(Lut *eotf, Lut *oetf, enum AVColorTransferCharacteristic transfer) {
    int rc = open_lut(eotf, transfer == AVCOL_TRC_SMPTE2084
        ? L"gm-video-pq.cube" : L"gm-video-hlg.cube");
    return rc < 0 ? rc : open_lut(oetf, L"gm-video-bt709.cube");
}

int gm_video_hdr_available(enum AVColorTransferCharacteristic transfer) {
    if (!avfilter_get_by_name(transfer == AVCOL_TRC_SMPTE2084 ? "lut1d" : "lut3d") ||
        !avfilter_get_by_name("lut1d") || !avfilter_get_by_name("tonemap") ||
        !avfilter_get_by_name("colorchannelmixer"))
        return AVERROR_FILTER_NOT_FOUND;
    Lut eotf = {INVALID_HANDLE_VALUE, NULL}, oetf = {INVALID_HANDLE_VALUE, NULL};
    const int rc = open_luts(&eotf, &oetf, transfer);
    close_lut(&eotf);
    close_lut(&oetf);
    return rc;
}

int gm_video_hdr_graph(AVFilterGraph *graph, AVFilterContext *source,
        AVFilterContext *sink, const char *description, enum AVColorTransferCharacteristic transfer) {
    Lut eotf = {INVALID_HANDLE_VALUE, NULL}, oetf = {INVALID_HANDLE_VALUE, NULL};
    AVFilterGraphSegment *segment = NULL;
    AVFilterInOut *inputs = NULL, *outputs = NULL;
    int rc = open_luts(&eotf, &oetf, transfer);
    if (rc < 0) goto done;
    rc = avfilter_graph_segment_parse(graph, description, 0, &segment);
    if (rc < 0) goto done;
    if (segment->nb_chains != 1) {
        rc = AVERROR(EINVAL);
        goto done;
    }
    AVFilterChain *chain = segment->chains[0];
    for (size_t i = 0; i < chain->nb_filters; i++) {
        AVFilterParams *filter = chain->filters[i];
        if (!filter->instance_name) continue;
        const char *path = !strcmp(filter->instance_name, "hdr_eotf") ? eotf.utf8 : oetf.utf8;
        // Direct options avoid escaping paths into graph syntax.
        rc = av_dict_set(&filter->opts, "file", path, 0);
        if (rc < 0) goto done;
    }
    rc = avfilter_graph_segment_apply(segment, 0, &inputs, &outputs);
    if (rc < 0) goto done;
    if (!inputs || inputs->next || !outputs || outputs->next) {
        rc = AVERROR(EINVAL);
        goto done;
    }
    rc = avfilter_link(source, 0, inputs->filter_ctx, inputs->pad_idx);
    if (rc >= 0) rc = avfilter_link(outputs->filter_ctx, outputs->pad_idx, sink, 0);
done:
    avfilter_inout_free(&inputs);
    avfilter_inout_free(&outputs);
    avfilter_graph_segment_free(&segment);
    close_lut(&eotf);
    close_lut(&oetf);
    return rc;
}

const char *gm_video_sdr_matrix(enum AVColorSpace matrix, int height) {
    switch (matrix) {
        case AVCOL_SPC_RGB: return "auto";
        case AVCOL_SPC_BT709: return "bt709";
        case AVCOL_SPC_FCC: return "fcc";
        case AVCOL_SPC_BT470BG:
        case AVCOL_SPC_SMPTE170M: return "bt601";
        case AVCOL_SPC_SMPTE240M: return "smpte240m";
        case AVCOL_SPC_UNSPECIFIED: return height <= 576 ? "bt601" : "bt709";
        default: return NULL;
    }
}
