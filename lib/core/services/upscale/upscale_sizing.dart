import 'dart:math' as math;

const maxUpscaledLongestEdge = 2048;

final class ImageSize {
  const ImageSize(this.width, this.height);
  final int width;
  final int height;

  int get longest => math.max(width, height);

  @override
  String toString() => '$width×$height';

  @override
  bool operator ==(Object other) =>
      other is ImageSize && width == other.width && height == other.height;

  @override
  int get hashCode => Object.hash(width, height);
}

sealed class UpscaleSize {
  const UpscaleSize();
  bool get valid;
}

final class KeepOriginal extends UpscaleSize {
  const KeepOriginal();
  @override
  bool get valid => true;
}

final class Multiply extends UpscaleSize {
  const Multiply(this.factor);
  final int factor;
  @override
  bool get valid => factor >= 2 && factor <= 4;
}

final class FitWithin extends UpscaleSize {
  const FitWithin(this.maxWidth, this.maxHeight);
  final int maxWidth;
  final int maxHeight;
  @override
  bool get valid =>
      maxWidth > 0 &&
      maxHeight > 0 &&
      maxWidth <= maxUpscaledLongestEdge &&
      maxHeight <= maxUpscaledLongestEdge;
}

final class UpscalePlan {
  const UpscalePlan(this.source, this.requested, this.target, this.skipped);
  final ImageSize source;
  final ImageSize requested;
  final ImageSize target;
  final bool skipped;
}

/// All dimensions are display-oriented. Keep ratios exact until rounding.
/// Input sides fit unsigned 32-bit image headers, so products with bounds
/// or preset factors cannot overflow a signed 64-bit integer.
UpscalePlan resolveUpscale(ImageSize source, UpscaleSize size) {
  final ImageSize(:width, :height) = source;
  if (width <= 0 || height <= 0 || source.longest > 0xffffffff || !size.valid) {
    throw ArgumentError('Invalid source dimensions or output size');
  }
  if (size is KeepOriginal) return UpscalePlan(source, source, source, false);

  ImageSize scaled(int numerator, int denominator) {
    int side(int value) =>
        math.max(1, (value * numerator + denominator ~/ 2) ~/ denominator);
    return ImageSize(side(width), side(height));
  }

  final (numerator, denominator) = switch (size) {
    Multiply(:final factor) => (factor, 1),
    FitWithin(:final maxWidth, :final maxHeight) =>
      maxWidth * height <= maxHeight * width
          ? (maxWidth, width)
          : (maxHeight, height),
    KeepOriginal() => throw StateError('Unexpected enhancement'),
  };
  final requested = scaled(numerator, denominator);
  final target =
      numerator * source.longest > maxUpscaledLongestEdge * denominator
      ? scaled(maxUpscaledLongestEdge, source.longest)
      : requested;
  return UpscalePlan(
    source,
    requested,
    target,
    numerator <= denominator || source.longest >= maxUpscaledLongestEdge,
  );
}
