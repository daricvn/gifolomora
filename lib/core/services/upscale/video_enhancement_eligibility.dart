import 'dart:math' as math;

/// Stream index and container identity frozen from the staged media.
typedef VideoSourceStream = ({int index, int id});

/// A missing index records an explicit selection with no verified local mapping.
typedef EnhancementPreviewStream = ({int? index, int? id, bool multiple});
const enhancementAudioDisabled = -2;

/// Probe result for the selected streams in the same immutable staged source
/// that timing, normalization and audio preparation consume.
final class SourceDescriptor {
  const SourceDescriptor({
    required this.video,
    required this.audio,
    required this.audioChannels,
    required this.audioTrackCount,
    required this.playbackZeroUs,
    required this.firstDisplayedPts,
    required this.timeBaseNumerator,
    required this.timeBaseDenominator,
    required this.codedWidth,
    required this.codedHeight,
    this.sarNumerator = 1,
    this.sarDenominator = 1,
    this.sourceTurns = 0,
    this.mirrorX = false,
    this.colorPrimaries = 0,
    this.colorTransfer = 0,
    this.colorMatrix = 0,
    this.colorRange = 0,
    this.fieldOrder = 0,
    this.bitDepth = 0,
  });

  final VideoSourceStream video;
  final VideoSourceStream? audio;
  final int? audioChannels;
  final int audioTrackCount;
  final int playbackZeroUs, firstDisplayedPts;
  final int timeBaseNumerator, timeBaseDenominator;
  final int codedWidth, codedHeight, sarNumerator, sarDenominator;
  final int sourceTurns;
  final bool mirrorX;
  final int colorPrimaries, colorTransfer, colorMatrix, colorRange;
  final int fieldOrder, bitDepth;

  int get _squareWidth {
    // Keep the raster for the subpixel SAR correction produced by even-size
    // scaling. Native crop mapping uses the same short-edge tolerance.
    final shortEdge = math.min(codedWidth, codedHeight);
    final difference = (sarNumerator - sarDenominator).abs();
    if (difference * shortEdge <= math.min(sarNumerator, sarDenominator)) {
      return codedWidth;
    }
    return math.max(
      1,
      (codedWidth * sarNumerator + sarDenominator ~/ 2) ~/ sarDenominator,
    );
  }

  int get displayWidth => sourceTurns.isOdd ? codedHeight : _squareWidth;
  int get displayHeight => sourceTurns.isOdd ? _squareWidth : codedHeight;

  // FFmpeg AVCOL_TRC_SMPTE2084 and AVCOL_TRC_ARIB_STD_B67.
  bool get isHdr => colorTransfer == 16 || colorTransfer == 18;
}

enum VideoEnhancementTier {
  cpu(854, 480),
  gpu(1280, 720);

  const VideoEnhancementTier(this.longEdge, this.shortEdge);

  static const maxDurationMs = 600000;
  final int longEdge, shortEdge;

  bool acceptsDimensions(int width, int height) =>
      width > 0 &&
      height > 0 &&
      ((width <= longEdge && height <= shortEdge) ||
          (height <= longEdge && width <= shortEdge));

  bool accepts({
    required int width,
    required int height,
    required num durationMs,
  }) =>
      durationMs > 0 &&
      durationMs <= maxDurationMs &&
      acceptsDimensions(width, height);

  ({int width, int height}) fit(int width, int height) =>
      _fitVideo(width, height, longEdge, shortEdge);
}

bool videoEnhancementOutputSupported(int width, int height) =>
    width > 0 &&
    height > 0 &&
    ((width <= 1920 && height <= 1080) || (width <= 1080 && height <= 1920));

bool videoEnhancementUsesLongWindow(int width, int height) =>
    width > 0 && height > 0 && (width < 480 || height < 480);

({int width, int height}) fitVideoEnhancementOutput(int width, int height) =>
    _fitVideo(width, height, 1920, 1080);

({int width, int height}) _fitVideo(
  int width,
  int height,
  int longEdge,
  int shortEdge,
) {
  if (width <= 0 || height <= 0) return (width: width, height: height);
  final (maxWidth, maxHeight) = width >= height
      ? (longEdge, shortEdge)
      : (shortEdge, longEdge);
  final scale = math.min(1.0, math.min(maxWidth / width, maxHeight / height));
  return (
    width: math.max(1, (width * scale).round()),
    height: math.max(1, (height * scale).round()),
  );
}
