import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_frame_pixels.dart';

void main() {
  test('converts RGB channel order and preserves 8-bit values', () {
    final rgb = Uint8List.fromList([255, 0, 128, 12, 64, 250]);
    final planar = videoRgbToPlanar(rgb, 2, 1);
    expect(planar[0], 1);
    expect(planar[1], closeTo(12 / 255, 1e-7));
    expect(planar[2], 0);
    expect(planar[3], closeTo(64 / 255, 1e-7));
    expect(planar[4], closeTo(128 / 255, 1e-7));
    expect(planar[5], closeTo(250 / 255, 1e-7));
    expect(videoPlanarToRgb(planar, 2, 1), rgb);
  });

  test('clips finite output and rejects malformed or non-finite frames', () {
    expect(videoPlanarToRgb(Float32List.fromList([-1, 0.5, 2]), 1, 1), [
      0,
      128,
      255,
    ]);
    expect(() => videoRgbToPlanar(Uint8List(2), 1, 1), throwsArgumentError);
    expect(() => videoPlanarToRgb(Float32List(3), 0, 1), throwsArgumentError);
    expect(
      () => videoPlanarToRgb(Float32List.fromList([double.nan, 0, 0]), 1, 1),
      throwsFormatException,
    );
  });
}
