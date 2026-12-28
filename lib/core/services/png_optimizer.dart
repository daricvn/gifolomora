import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:image/image.dart' show Format, PaletteUint8;

import '../../features/optimize_png/model/png_models.dart';
import 'png/png_container.dart';

/// PNG codec. Each job reads a stable snapshot and writes an isolated result.
class PngOptimizer {
  const PngOptimizer();

  Future<PngCandidate> optimize(
    String snapshot,
    String jobDir,
    PngQuality quality,
    PngSpeed speed,
  ) async {
    return Isolate.run(() => _encodeFile(snapshot, jobDir, quality, speed));
  }

  static Future<PngCandidate> _encodeFile(
    String snapshot,
    String jobDir,
    PngQuality quality,
    PngSpeed speed,
  ) async {
    final input = File(snapshot);
    if (await input.length() > PngContainer.maxBytes) throw PngProblem.tooLarge;
    final source = await input.readAsBytes();
    late final Uint8List result;
    try {
      result = _encode(source, quality, speed);
    } on PngProblem {
      rethrow;
    } on PngContainerException catch (e) {
      throw e.tooLarge ? PngProblem.tooLarge : PngProblem.invalid;
    } on Object {
      throw PngProblem.invalid;
    }
    if (result.length >= source.length) {
      return PngCandidate(snapshot, source.length, result.length);
    }
    final candidatePath = '$jobDir${Platform.pathSeparator}candidate.png';
    try {
      await File(candidatePath).writeAsBytes(result, flush: true);
    } on Object {
      throw PngProblem.access;
    }
    return PngCandidate(candidatePath, source.length, result.length);
  }

  static Uint8List _encode(
    Uint8List source,
    PngQuality quality,
    PngSpeed speed,
  ) {
    final container = PngContainer.parse(source);
    if (container.animated) throw PngProblem.animated;
    final idat = container.joinedIdat();
    final expectedInflated = _inflatedLength(container);
    if (expectedInflated > PngContainer.maxInflatedBytes) {
      throw PngProblem.tooLarge;
    }
    final inflated = _inflate(idat, expectedInflated, exact: expectedInflated);
    _validateFilterBytes(inflated, container);
    final canQuantize =
        quality != PngQuality.lossless &&
        container.bitDepth <= 8 &&
        (container.bitDepth == 8 || container.colorType == 3) &&
        container.chunks.first.data[12] == 0 &&
        !container.hasColorProfile &&
        !container.hasOrientation &&
        !(container.chunks.any((c) => c.type == 'tRNS') &&
            (container.colorType == 0 || container.colorType == 2));
    final decoded = canQuantize
        ? img.decodePng(container.safeDecodeBytes())
        : null;
    if (canQuantize &&
        (decoded == null ||
            decoded.width != container.width ||
            decoded.height != container.height)) {
      throw PngProblem.invalid;
    }

    final level = speed == PngSpeed.fast ? 6 : 9;
    final lossless = container.rebuild(
      Uint8List.fromList(ZLibEncoder(level: level).convert(inflated)),
    );
    var best = lossless;
    if (canQuantize && decoded != null) {
      final indexed = _indexedPng(
        decoded,
        quality == PngQuality.smallest ? 128 : 256,
        level,
      );
      if (indexed != null && indexed.length < best.length) best = indexed;
    }
    return best;
  }

  static Uint8List _inflate(Uint8List compressed, int maximum, {int? exact}) {
    final sink = _BoundedBytesSink(maximum);
    final converter = ZLibDecoder().startChunkedConversion(sink);
    const inputChunk = 8192;
    for (var offset = 0; offset < compressed.length; offset += inputChunk) {
      final end = (offset + inputChunk).clamp(0, compressed.length);
      converter.add(Uint8List.sublistView(compressed, offset, end));
    }
    converter.close();
    if (exact != null && sink.length != exact) throw PngProblem.invalid;
    return sink.takeBytes();
  }

  static int _inflatedLength(PngContainer png) {
    final width = png.width;
    final height = png.height;
    final bitsPerPixel = _channels(png.colorType) * png.bitDepth;
    if (png.chunks.first.data[12] == 0) {
      return ((width * bitsPerPixel + 7) ~/ 8 + 1) * height;
    }
    var total = 0;
    for (final pass in _adam7Passes) {
      final passWidth = pass.width(width);
      final passHeight = pass.height(height);
      if (passWidth > 0 && passHeight > 0) {
        total += ((passWidth * bitsPerPixel + 7) ~/ 8 + 1) * passHeight;
      }
    }
    return total;
  }

  static void _validateFilterBytes(Uint8List bytes, PngContainer png) {
    final width = png.width, height = png.height;
    final bpp = _channels(png.colorType) * png.bitDepth;
    var offset = 0;
    if (png.chunks.first.data[12] == 0) {
      final rowBytes = (width * bpp + 7) ~/ 8;
      for (var y = 0; y < height; y++) {
        if (bytes[offset] > 4) throw PngProblem.invalid;
        offset += rowBytes + 1;
      }
    } else {
      for (final pass in _adam7Passes) {
        final w = pass.width(width);
        final h = pass.height(height);
        if (w == 0 || h == 0) continue;
        final rowBytes = (w * bpp + 7) ~/ 8;
        for (var y = 0; y < h; y++) {
          if (bytes[offset] > 4) throw PngProblem.invalid;
          offset += rowBytes + 1;
        }
      }
    }
    if (offset != bytes.length) throw PngProblem.invalid;
  }

  static int _channels(int colorType) => switch (colorType) {
    0 => 1,
    2 => 3,
    3 => 1,
    4 => 2,
    6 => 4,
    _ => throw PngProblem.invalid,
  };

  static Uint8List? _indexedPng(img.Image source, int budget, int level) {
    // Quantize within exact-alpha groups. Transparent pixels share one entry;
    // opaque pixels are split by weighted median cut, then nearest mapped.
    final groups = <int, Map<int, int>>{};
    var uniqueColors = 0;
    for (final p in source) {
      final rgba =
          (p.r.toInt() << 24) |
          (p.g.toInt() << 16) |
          (p.b.toInt() << 8) |
          p.a.toInt();
      final group = groups.putIfAbsent(p.a.toInt(), () => {});
      final previous = group[rgba];
      if (previous == null) uniqueColors++;
      group[rgba] = (previous ?? 0) + 1;
      if (uniqueColors > 300000) {
        return null;
      }
    }
    if (groups.length > budget) return null;
    final palette = <int>[];
    final alphaGroups = groups.keys.toList()..sort();
    final boxes = <_ColorBox>[];
    for (final alpha in alphaGroups) {
      final colors = groups[alpha]!.entries
          .map((e) => _Color(e.key, e.value))
          .toList();
      boxes.add(_ColorBox(colors));
    }
    while (boxes.length < budget && boxes.any((b) => b.colors.length > 1)) {
      final ranked = boxes.map((b) => (box: b, score: b.score)).toList()
        ..sort((a, b) => b.score.compareTo(a.score));
      boxes
        ..clear()
        ..addAll(ranked.map((e) => e.box));
      final box = boxes.removeAt(0);
      final halves = box.split();
      if (halves == null) {
        boxes.add(box);
        break;
      }
      boxes
        ..add(halves.$1)
        ..add(halves.$2);
    }
    // One representative per median-cut box; exact alpha preserved by group.
    final repsByAlpha = <int, List<int>>{};
    final firstByAlpha = <int, int>{};
    for (final box in boxes) {
      final alpha = box.colors.first.rgba & 0xff;
      final count = box.colors.fold<int>(0, (n, c) => n + c.count);
      final channels = List<int>.generate(
        4,
        (i) =>
            box.colors.fold<int>(0, (n, c) => n + c.channel(i) * c.count) ~/
            count,
      );
      repsByAlpha
          .putIfAbsent(alpha, () => [])
          .add(
            (channels[0] << 24) |
                (channels[1] << 16) |
                (channels[2] << 8) |
                alpha,
          );
    }
    var paletteOffset = 0;
    for (final alpha in alphaGroups) {
      firstByAlpha[alpha] = paletteOffset;
      palette.addAll(repsByAlpha[alpha]!);
      paletteOffset += repsByAlpha[alpha]!.length;
    }
    if (palette.isEmpty || palette.length > budget) throw PngProblem.invalid;

    final indexes = Uint8List(source.width * source.height);
    final mapped = <int, int>{};
    var outIndex = 0;
    for (final p in source) {
      final rgba =
          (p.r.toInt() << 24) |
          (p.g.toInt() << 16) |
          (p.b.toInt() << 8) |
          p.a.toInt();
      final alpha = p.a.toInt();
      final choices = repsByAlpha[alpha]!;
      final first = firstByAlpha[alpha]!;
      final cached = mapped[rgba];
      late final int best;
      if (cached == null) {
        var nearest = first;
        var distance = 1 << 62;
        for (var i = first; i < first + choices.length; i++) {
          final d = _Color.distance(rgba, palette[i]);
          if (d < distance) {
            nearest = i;
            distance = d;
          }
        }
        best = nearest;
        mapped[rgba] = best;
      } else {
        best = cached;
      }
      indexes[outIndex++] = best;
    }
    final rgbaPalette = PaletteUint8(palette.length, 4);
    for (var i = 0; i < palette.length; i++) {
      rgbaPalette.setRgba(
        i,
        (palette[i] >> 24) & 255,
        (palette[i] >> 16) & 255,
        (palette[i] >> 8) & 255,
        palette[i] & 255,
      );
    }
    final indexed = img.Image(
      width: source.width,
      height: source.height,
      format: Format.uint8,
      numChannels: 1,
      withPalette: true,
      palette: rgbaPalette,
    );
    var index = 0;
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        indexed.setPixelIndex(x, y, indexes[index++]);
      }
    }
    return img.encodePng(indexed, level: level);
  }
}

class _Color {
  const _Color(this.rgba, this.count);
  final int rgba, count;
  int channel(int i) => switch (i) {
    0 => rgba >> 24,
    1 => (rgba >> 16) & 255,
    2 => (rgba >> 8) & 255,
    _ => rgba & 255,
  };
  static int distance(int a, int b) {
    final dr = (a >> 24) - (b >> 24),
        dg = ((a >> 16) & 255) - ((b >> 16) & 255),
        db = ((a >> 8) & 255) - ((b >> 8) & 255);
    return 3 * dr * dr + 4 * dg * dg + 2 * db * db;
  }
}

const _adam7Passes = [
  _Adam7Pass(0, 0, 8, 8),
  _Adam7Pass(4, 0, 8, 8),
  _Adam7Pass(0, 4, 4, 8),
  _Adam7Pass(2, 0, 4, 4),
  _Adam7Pass(0, 2, 2, 4),
  _Adam7Pass(1, 0, 2, 2),
  _Adam7Pass(0, 1, 1, 2),
];

class _Adam7Pass {
  const _Adam7Pass(this.x, this.y, this.dx, this.dy);
  final int x, y, dx, dy;
  int width(int imageWidth) =>
      imageWidth <= x ? 0 : (imageWidth - x + dx - 1) ~/ dx;
  int height(int imageHeight) =>
      imageHeight <= y ? 0 : (imageHeight - y + dy - 1) ~/ dy;
}

class _ColorBox {
  _ColorBox(this.colors) : score = _getScore(colors);
  final List<_Color> colors;
  final int score;
  static int _getScore(List<_Color> colors) {
    if (colors.length < 2) return 0;
    var score = 0;
    for (var i = 0; i < 3; i++) {
      final values = colors.map((c) => c.channel(i));
      final range =
          values.reduce((a, b) => a > b ? a : b) -
          values.reduce((a, b) => a < b ? a : b);
      if (range > score) score = range;
    }
    return score * colors.fold<int>(0, (n, c) => n + c.count);
  }

  (_ColorBox, _ColorBox)? split() {
    if (colors.length < 2) return null;
    var channel = 0, range = -1;
    for (var i = 0; i < 3; i++) {
      final values = colors.map((c) => c.channel(i));
      final r =
          values.reduce((a, b) => a > b ? a : b) -
          values.reduce((a, b) => a < b ? a : b);
      if (r > range) {
        range = r;
        channel = i;
      }
    }
    final sorted = [...colors]
      ..sort((a, b) => a.channel(channel).compareTo(b.channel(channel)));
    final total = sorted.fold<int>(0, (n, c) => n + c.count);
    var sum = 0, at = 0;
    while (at < sorted.length - 1 && sum < total ~/ 2) {
      sum += sorted[at++].count;
    }
    return (_ColorBox(sorted.sublist(0, at)), _ColorBox(sorted.sublist(at)));
  }
}

class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.limit);
  final int limit;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int length = 0;
  @override
  void add(List<int> data) {
    length += data.length;
    if (length > limit) throw PngProblem.tooLarge;
    _builder.add(data);
  }

  @override
  void close() {}
  Uint8List takeBytes() => _builder.takeBytes();
}
