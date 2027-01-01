import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/gif/gif_palette.dart';

void main() {
  group('GifPalette', () {
    test('sorts exact visible colors and ignores hidden RGB', () {
      final rgb = Uint8List.fromList([
        255, 0, 255, // hidden magenta
        0, 0, 255,
        255, 0, 0,
      ]);
      final coverage = Uint8List.fromList([1, 0, 0]);
      final palette = GifPalette.build(
        framesRgb: [rgb],
        framesTransparent: [coverage],
        width: 3,
        height: 1,
        maxColors: 3,
      ).palette;
      expect(palette.numColors, 2);
      expect(
        [
          palette.getRed(0).toInt(),
          palette.getGreen(0).toInt(),
          palette.getBlue(0).toInt(),
        ],
        [0, 0, 255],
      );
      expect(
        [
          palette.getRed(1).toInt(),
          palette.getGreen(1).toInt(),
          palette.getBlue(1).toInt(),
        ],
        [255, 0, 0],
      );
    });

    test('exact mapping is independent of frame and pixel scan order', () {
      final first = Uint8List.fromList([0, 240, 0, 10, 20, 30]);
      final second = Uint8List.fromList([10, 20, 30, 0, 240, 0]);
      final covered = Uint8List(2);
      final a = GifPalette.build(
        framesRgb: [first],
        framesTransparent: [covered],
        width: 2,
        height: 1,
        maxColors: 4,
      ).palette;
      final b = GifPalette.build(
        framesRgb: [second],
        framesTransparent: [covered],
        width: 2,
        height: 1,
        maxColors: 4,
      ).palette;
      expect(a.toUint8List(), b.toUint8List());
    });

    test('empty coverage yields one usable fallback color', () {
      final palette = GifPalette.build(
        framesRgb: [
          Uint8List.fromList([90, 80, 70]),
        ],
        framesTransparent: [
          Uint8List.fromList([1]),
        ],
        width: 1,
        height: 1,
        maxColors: 2,
      ).palette;
      expect(palette.numColors, 1);
      expect(palette.getRed(0).toInt(), 0);
    });
  });
}
