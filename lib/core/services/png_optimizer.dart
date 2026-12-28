import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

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
    final level = speed == PngSpeed.fast ? 6 : 9;
    final lossless = container.rebuild(
      Uint8List.fromList(ZLibEncoder(level: level).convert(inflated)),
    );
    var best = lossless;
    if (canQuantize) {
      final indexed = _indexedPng(
        container.width,
        container.height,
        _readPixels(container, inflated),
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

  static Iterable<int> _readPixels(PngContainer png, Uint8List inflated) {
    final width = png.width, height = png.height;
    final color = png.colorType;
    if (color != 2 && color != 6) {
      final decoded = img.decodePng(png.safeDecodeBytes());
      if (decoded == null ||
          decoded.width != width ||
          decoded.height != height) {
        throw PngProblem.invalid;
      }
      return decoded.map(
        (pixel) =>
            (pixel.r.toInt() << 24) |
            (pixel.g.toInt() << 16) |
            (pixel.b.toInt() << 8) |
            pixel.a.toInt(),
      );
    }

    // RGB and RGBA here are non-interlaced with 8-bit channels. The lossless
    // candidate already consumed the filtered scanlines, so reuse them in place.
    final pixels = Uint32List(width * height);
    final channels = _channels(color);
    final stride = width * channels + 1;
    final bytes = ByteData.sublistView(inflated);
    var index = 0;
    for (var row = 0; row < inflated.length; row += stride) {
      final start = row + 1, end = row + stride;
      _unfilterRow(inflated, row, end, stride, channels);
      if (channels == 4) {
        for (var i = start; i < end; i += 4) {
          pixels[index++] = bytes.getUint32(i);
        }
      } else {
        for (var i = start; i < end; i += 3) {
          pixels[index++] =
              (inflated[i] << 24) |
              (inflated[i + 1] << 16) |
              (inflated[i + 2] << 8) |
              255;
        }
      }
    }
    return pixels;
  }

  static void _unfilterRow(
    Uint8List bytes,
    int row,
    int end,
    int stride,
    int channels,
  ) {
    final start = row + 1;
    final leftStart = start + channels;
    final hasPrevious = row != 0;
    // Uint8List writes wrap sums modulo 256.
    switch (bytes[row]) {
      case 1: // Sub
        for (var i = leftStart; i < end; i++) {
          bytes[i] += bytes[i - channels];
        }
      case 2: // Up
        if (hasPrevious) {
          for (var i = start; i < end; i++) {
            bytes[i] += bytes[i - stride];
          }
        }
      case 3: // Average
        for (var i = start; i < end; i++) {
          final left = i < leftStart ? 0 : bytes[i - channels];
          final above = hasPrevious ? bytes[i - stride] : 0;
          bytes[i] += (left + above) >> 1;
        }
      case 4: // Paeth
        if (!hasPrevious) {
          for (var i = leftStart; i < end; i++) {
            bytes[i] += bytes[i - channels];
          }
          return;
        }
        for (var i = start; i < leftStart; i++) {
          bytes[i] += bytes[i - stride];
        }
        for (var i = leftStart; i < end; i++) {
          final left = bytes[i - channels];
          final above = bytes[i - stride];
          final corner = bytes[i - stride - channels];
          final leftDistance = (above - corner).abs();
          final aboveDistance = (left - corner).abs();
          final cornerDistance = (left + above - 2 * corner).abs();
          bytes[i] +=
              leftDistance <= aboveDistance && leftDistance <= cornerDistance
              ? left
              : (aboveDistance <= cornerDistance ? above : corner);
        }
    }
  }

  static Uint8List? _indexedPng(
    int width,
    int height,
    Iterable<int> pixels,
    int budget,
    int level,
  ) {
    // Split each alpha group by weighted median cut, then map to its palette.
    final groups = <int, Map<int, int>>{};
    var uniqueColors = 0;
    for (final rgba in pixels) {
      final group = groups.putIfAbsent(rgba & 255, () => {});
      if (groups.length > budget) return null;
      final previous = group[rgba];
      if (previous == null) uniqueColors++;
      group[rgba] = (previous ?? 0) + 1;
      if (uniqueColors > 300000) {
        return null;
      }
    }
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
      var bestIndex = 0;
      for (var i = 1; i < boxes.length; i++) {
        if (boxes[i].score > boxes[bestIndex].score) bestIndex = i;
      }
      final box = boxes.removeAt(bestIndex);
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
    final treesByAlpha = <int, _PaletteTree>{};
    for (final alpha in alphaGroups) {
      final first = firstByAlpha[alpha]!;
      treesByAlpha[alpha] = _PaletteTree(
        palette,
        first,
        repsByAlpha[alpha]!.length,
      );
    }

    final rgbaPalette = img.PaletteUint8(palette.length, 4);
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
      width: width,
      height: height,
      format: img.Format.uint8,
      numChannels: 1,
      withPalette: true,
      palette: rgbaPalette,
    );
    final indexes = (indexed.data as img.ImageDataUint8).data;
    final mapped = <int, int>{};
    var outIndex = 0;
    for (final rgba in pixels) {
      final cached = mapped[rgba];
      late final int best;
      if (cached == null) {
        best = treesByAlpha[rgba & 255]!.nearest(rgba);
        mapped[rgba] = best;
      } else {
        best = cached;
      }
      indexes[outIndex++] = best;
    }
    return img.encodePng(indexed, level: level);
  }
}

class _PaletteTree {
  _PaletteTree(this.palette, int first, int length)
    : _root = _build(palette, [for (var i = first; i < first + length; i++) i]);

  final List<int> palette;
  final _PaletteNode _root;
  late int _bestIndex;
  late int _bestDistance;

  int nearest(int rgba) {
    _bestIndex = _root.index;
    _bestDistance = _Color.distance(rgba, palette[_bestIndex]);
    _search(_root, rgba);
    return _bestIndex;
  }

  void _search(_PaletteNode? node, int rgba) {
    if (node == null) return;
    final candidate = _Color.distance(rgba, palette[node.index]);
    if (candidate < _bestDistance ||
        (candidate == _bestDistance && node.index < _bestIndex)) {
      _bestIndex = node.index;
      _bestDistance = candidate;
    }

    final delta =
        _channel(rgba, node.channel) -
        _channel(palette[node.index], node.channel);
    final near = delta < 0 ? node.left : node.right;
    final far = delta < 0 ? node.right : node.left;
    _search(near, rgba);
    final weight = switch (node.channel) {
      0 => 3,
      1 => 4,
      _ => 2,
    };
    if (delta * delta * weight <= _bestDistance) _search(far, rgba);
  }

  static _PaletteNode _build(List<int> palette, List<int> indexes) {
    var minR = 255, minG = 255, minB = 255;
    var maxR = 0, maxG = 0, maxB = 0;
    for (final index in indexes) {
      final rgba = palette[index];
      final r = _channel(rgba, 0), g = _channel(rgba, 1), b = _channel(rgba, 2);
      if (r < minR) minR = r;
      if (g < minG) minG = g;
      if (b < minB) minB = b;
      if (r > maxR) maxR = r;
      if (g > maxG) maxG = g;
      if (b > maxB) maxB = b;
    }
    final rRange = maxR - minR, gRange = maxG - minG, bRange = maxB - minB;
    var channel = 0, range = rRange;
    if (gRange > range) {
      channel = 1;
      range = gRange;
    }
    if (bRange > range) channel = 2;
    indexes.sort(
      (a, b) => _channel(
        palette[a],
        channel,
      ).compareTo(_channel(palette[b], channel)),
    );
    final middle = indexes.length ~/ 2;
    return _PaletteNode(
      indexes[middle],
      channel,
      middle == 0 ? null : _build(palette, indexes.sublist(0, middle)),
      middle + 1 == indexes.length
          ? null
          : _build(palette, indexes.sublist(middle + 1)),
    );
  }

  static int _channel(int rgba, int channel) => switch (channel) {
    0 => rgba >> 24,
    1 => (rgba >> 16) & 255,
    _ => (rgba >> 8) & 255,
  };
}

class _PaletteNode {
  const _PaletteNode(this.index, this.channel, this.left, this.right);
  final int index;
  final int channel;
  final _PaletteNode? left;
  final _PaletteNode? right;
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
    var minR = 255, minG = 255, minB = 255;
    var maxR = 0, maxG = 0, maxB = 0;
    var total = 0;
    for (final color in colors) {
      final r = color.channel(0), g = color.channel(1), b = color.channel(2);
      if (r < minR) minR = r;
      if (g < minG) minG = g;
      if (b < minB) minB = b;
      if (r > maxR) maxR = r;
      if (g > maxG) maxG = g;
      if (b > maxB) maxB = b;
      total += color.count;
    }
    var range = maxR - minR;
    if (maxG - minG > range) range = maxG - minG;
    if (maxB - minB > range) range = maxB - minB;
    return range * total;
  }

  (_ColorBox, _ColorBox)? split() {
    if (colors.length < 2) return null;
    var minR = 255, minG = 255, minB = 255;
    var maxR = 0, maxG = 0, maxB = 0;
    var total = 0;
    for (final color in colors) {
      final r = color.channel(0), g = color.channel(1), b = color.channel(2);
      if (r < minR) minR = r;
      if (g < minG) minG = g;
      if (b < minB) minB = b;
      if (r > maxR) maxR = r;
      if (g > maxG) maxG = g;
      if (b > maxB) maxB = b;
      total += color.count;
    }
    final rRange = maxR - minR, gRange = maxG - minG, bRange = maxB - minB;
    var channel = 0, range = rRange;
    if (gRange > range) {
      channel = 1;
      range = gRange;
    }
    if (bRange > range) channel = 2;
    final sorted = [...colors]
      ..sort((a, b) => a.channel(channel).compareTo(b.channel(channel)));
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
