import 'dart:typed_data';

/// Converts packed RGB8 to the model's normalized, planar RGB layout.
Float32List videoRgbToPlanar(Uint8List rgb, int width, int height) {
  if (width <= 0 || height <= 0 || rgb.length != width * height * 3) {
    throw ArgumentError('Invalid RGB frame dimensions');
  }
  final pixels = width * height;
  final planar = Float32List(rgb.length);
  for (var i = 0; i < pixels; i++) {
    for (var channel = 0; channel < 3; channel++) {
      planar[channel * pixels + i] = rgb[i * 3 + channel] / 255;
    }
  }
  return planar;
}

/// Converts model output to packed RGB8, clipping values outside [0, 1].
Uint8List videoPlanarToRgb(Float32List planar, int width, int height) {
  if (width <= 0 || height <= 0 || planar.length != width * height * 3) {
    throw ArgumentError('Invalid planar frame dimensions');
  }
  final pixels = width * height;
  final rgb = Uint8List(planar.length);
  for (var i = 0; i < pixels; i++) {
    for (var channel = 0; channel < 3; channel++) {
      final value = planar[channel * pixels + i];
      if (!value.isFinite) {
        throw const FormatException('Non-finite model output');
      }
      rgb[i * 3 + channel] = (value.clamp(0.0, 1.0) * 255).round();
    }
  }
  return rgb;
}
