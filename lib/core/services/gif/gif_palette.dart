import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Builds one deterministic palette for all displayed frames.
///
/// Hidden RGB is excluded. Small exact-color animations bypass quantization;
/// larger animations train one shared Octree from every frame's visible area.
class GifPalette {
  const GifPalette._();

  static GifPaletteResult build({
    required List<Uint8List> framesRgb,
    required List<Uint8List> framesTransparent,
    required int width,
    required int height,
    required int maxColors,
  }) {
    if (framesRgb.isEmpty || framesRgb.length != framesTransparent.length) {
      throw ArgumentError(
        'Frame RGB and coverage lists must be nonempty and paired',
      );
    }
    final pixelCount = width * height;
    if (framesRgb.any((frame) => frame.length != pixelCount * 3) ||
        framesTransparent.any((frame) => frame.length != pixelCount)) {
      throw ArgumentError('Frame buffers do not match dimensions');
    }

    final exactColors = <int>{};
    for (var f = 0; f < framesRgb.length; f++) {
      final rgb = framesRgb[f];
      final transparent = framesTransparent[f];
      for (var p = 0, j = 0; p < pixelCount; p++, j += 3) {
        if (transparent[p] != 0) continue;
        exactColors.add((rgb[j] << 16) | (rgb[j + 1] << 8) | rgb[j + 2]);
        if (exactColors.length > maxColors) break;
      }
      if (exactColors.length > maxColors) break;
    }
    if (exactColors.length <= maxColors) {
      final ordered = exactColors.toList()..sort();
      if (ordered.isEmpty) ordered.add(0);
      final palette = img.PaletteUint8(ordered.length, 3);
      for (var i = 0; i < ordered.length; i++) {
        final color = ordered[i];
        palette.setRgb(i, color >> 16, (color >> 8) & 255, color & 255);
      }
      return GifPaletteResult(palette, isExact: true);
    }

    final sampled = _sampleVisibleFrames(
      framesRgb: framesRgb,
      framesTransparent: framesTransparent,
      width: width,
      height: height,
    );
    if (sampled.isEmpty) sampled.add(0);
    final training = img.Image(
      width: sampled.length,
      height: 1,
      numChannels: 3,
    );
    final data = training.toUint8List();
    for (var i = 0; i < sampled.length; i++) {
      final color = sampled[i];
      final offset = i * 3;
      data[offset] = color >> 16;
      data[offset + 1] = (color >> 8) & 255;
      data[offset + 2] = color & 255;
    }
    return GifPaletteResult(
      img.OctreeQuantizer(training, numberOfColors: maxColors).palette,
      isExact: false,
    );
  }

  static List<int> _sampleVisibleFrames({
    required List<Uint8List> framesRgb,
    required List<Uint8List> framesTransparent,
    required int width,
    required int height,
  }) {
    final pixels = width * height;
    final nonempty = <int>[];
    final visibleByFrame = <int, List<int>>{};
    final changedByFrame = <int, List<int>>{};
    for (var f = 0; f < framesRgb.length; f++) {
      final rgb = framesRgb[f];
      final coverage = framesTransparent[f];
      final visible = <int>[];
      final changed = <int>[];
      for (var p = 0, j = 0; p < pixels; p++, j += 3) {
        if (coverage[p] != 0) continue;
        visible.add(p);
        if (f > 0 &&
            (framesTransparent[f - 1][p] != 0 ||
                rgb[j] != framesRgb[f - 1][j] ||
                rgb[j + 1] != framesRgb[f - 1][j + 1] ||
                rgb[j + 2] != framesRgb[f - 1][j + 2])) {
          changed.add(p);
        }
      }
      if (visible.isEmpty) continue;
      nonempty.add(f);
      visibleByFrame[f] = visible;
      changedByFrame[f] = changed;
    }
    if (nonempty.isEmpty) return const [];

    // Match the prior sampler's approximate budget, but give every nonempty
    // frame a share and reserve half for changed opaque pixels.
    final stride = framesRgb.length > 4 ? 4 : 1;
    final sampledWidth = (width + 1) ~/ 2;
    final sampledHeight = (height + 1) ~/ 2;
    final target =
        (framesRgb.length + stride - 1) ~/
        stride *
        sampledWidth *
        sampledHeight;
    final perFrame = (target ~/ nonempty.length).clamp(1, pixels);
    final result = <int>[];
    for (final f in nonempty) {
      final visible = visibleByFrame[f]!;
      final changed = changedByFrame[f]!;
      final chosen = <int>{};
      final uniformQuota = (perFrame + 1) ~/ 2;
      final changedQuota = perFrame - uniformQuota;
      chosen.addAll(_evenRanks(visible, uniformQuota));
      chosen.addAll(_evenRanks(changed, changedQuota));
      if (chosen.length < perFrame) {
        for (final p in _evenRanks(visible, perFrame)) {
          chosen.add(p);
          if (chosen.length >= perFrame) break;
        }
      }
      final rgb = framesRgb[f];
      for (final p in chosen) {
        final j = p * 3;
        result.add((rgb[j] << 16) | (rgb[j + 1] << 8) | rgb[j + 2]);
      }
    }
    return result;
  }

  static List<int> _evenRanks(List<int> values, int count) {
    if (values.isEmpty || count <= 0) return const [];
    final amount = count.clamp(0, values.length);
    return List<int>.generate(
      amount,
      (i) => values[((2 * i + 1) * values.length) ~/ (2 * amount)],
      growable: false,
    );
  }
}

class GifPaletteResult {
  final img.Palette palette;
  final bool isExact;

  const GifPaletteResult(this.palette, {required this.isExact});
}
