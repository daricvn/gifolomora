import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/upscale_pixel_mixer.dart';
import 'package:image/image.dart' as img;

void main() {
  final source = img.Image(width: 3, height: 1, numChannels: 4)
    ..getPixel(0, 0).setRgba(200, 100, 50, 128)
    ..getPixel(1, 0).setRgba(20, 30, 40, 0)
    ..getPixel(2, 0).setRgba(240, 230, 220, 255);
  final model = img.Image(width: 3, height: 1, numChannels: 4)
    ..getPixel(0, 0).setRgba(100, 50, 0, 255)
    ..getPixel(1, 0).setRgba(255, 220, 180, 255)
    ..getPixel(2, 0).setRgba(0, 30, 60, 0);
  final sourceBytes = Uint8List.fromList(img.encodePng(source));
  final modelBytes = Uint8List.fromList(img.encodePng(model));

  img.Image mix(int strength) => img.decodePng(
    UpscalePixelMixer.mixPng(sourceBytes, modelBytes, strength),
  )!;

  test('zero strength returns source color while suppressing hidden RGB', () {
    final output = mix(0);
    final partial = output.getPixel(0, 0);
    expect([partial.r, partial.g, partial.b, partial.a], [200, 100, 50, 128]);
    final transparent = output.getPixel(1, 0);
    expect(
      [transparent.r, transparent.g, transparent.b, transparent.a],
      [0, 0, 0, 0],
    );
    final opaque = output.getPixel(2, 0);
    expect([opaque.r, opaque.g, opaque.b, opaque.a], [240, 230, 220, 255]);
  });

  test('50 percent blends channels and restores one source alpha plane', () {
    final output = mix(50);
    final partial = output.getPixel(0, 0);
    expect([partial.r, partial.g, partial.b, partial.a], [150, 75, 25, 128]);
    final transparent = output.getPixel(1, 0);
    expect(
      [transparent.r, transparent.g, transparent.b, transparent.a],
      [0, 0, 0, 0],
    );
    final opaque = output.getPixel(2, 0);
    expect([opaque.r, opaque.g, opaque.b, opaque.a], [120, 130, 140, 255]);
  });

  test('full strength uses model RGB and exact source alpha', () {
    final output = mix(100);
    final partial = output.getPixel(0, 0);
    expect([partial.r, partial.g, partial.b, partial.a], [100, 50, 0, 128]);
    expect(output.getPixel(1, 0).a, 0);
    expect(output.getPixel(2, 0).a, 255);
  });
}
