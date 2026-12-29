import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Blends target-sized PNG layers with the oriented source alpha plane.
/// Call from a worker isolate; native 4x model frames stay on disk.
abstract final class UpscalePixelMixer {
  static Uint8List mixPng(
    Uint8List sourceBytes,
    Uint8List modelBytes,
    int strength,
  ) {
    if (strength < 0 || strength > 100) {
      throw RangeError.range(strength, 0, 100, 'strength');
    }
    final source = img.decodePng(sourceBytes);
    final model = img.decodePng(modelBytes);
    if (source == null ||
        model == null ||
        source.width != model.width ||
        source.height != model.height) {
      throw const FormatException('Preview layers must be matching PNG images');
    }
    final out = img.Image(
      width: source.width,
      height: source.height,
      numChannels: 4,
    );
    final rest = 100 - strength;
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final base = source.getPixel(x, y);
        final enhanced = model.getPixel(x, y);
        final alpha = base.a.round().clamp(0, 255);
        if (alpha == 0) {
          out.getPixel(x, y).setRgba(0, 0, 0, 0);
          continue;
        }
        int blend(num s, num m) =>
            ((s * rest + m * strength + 50) ~/ 100).clamp(0, 255);
        out
            .getPixel(x, y)
            .setRgba(
              blend(base.r, enhanced.r),
              blend(base.g, enhanced.g),
              blend(base.b, enhanced.b),
              alpha,
            );
      }
    }
    return Uint8List.fromList(img.encodePng(out));
  }
}
