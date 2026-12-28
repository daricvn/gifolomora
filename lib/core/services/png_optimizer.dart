import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../features/optimize_png/model/png_models.dart';
import 'png/png_container.dart';

part 'png/png_palette_refinement.dart';
part 'png/png_variance.dart';

typedef _IndexedPng = ({
  Uint8List bytes,
  bool usedVariance,
  Uint8List? alternative,
});

typedef _EncodedPng = ({Uint8List bytes, int candidateBytes});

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
    late final _EncodedPng result;
    try {
      result = _encode(source, quality, speed);
    } on PngProblem {
      rethrow;
    } on PngContainerException catch (e) {
      throw e.tooLarge ? PngProblem.tooLarge : PngProblem.invalid;
    } on Object {
      throw PngProblem.invalid;
    }
    if (result.candidateBytes >= source.length) {
      return PngCandidate(snapshot, source.length, result.candidateBytes);
    }
    final candidatePath = '$jobDir${Platform.pathSeparator}candidate.png';
    try {
      await File(candidatePath).writeAsBytes(result.bytes, flush: true);
    } on Object {
      throw PngProblem.access;
    }
    return PngCandidate(candidatePath, source.length, result.candidateBytes);
  }

  static _EncodedPng _encode(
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
    var inflated = _inflate(idat, expectedInflated, exact: expectedInflated);
    _validateFilterBytes(inflated, container);
    final paletteMetadata = quality == PngQuality.lossless
        ? null
        : container.paletteMetadata;
    final canQuantize =
        paletteMetadata != null &&
        container.bitDepth <= 8 &&
        (container.bitDepth == 8 || container.colorType == 3) &&
        container.chunks.first.data[12] == 0 &&
        !container.hasOrientation &&
        !(container.chunks.any((c) => c.type == 'tRNS') &&
            (container.colorType == 0 || container.colorType == 2));
    final level = speed == PngSpeed.fast ? 6 : 9;
    Uint8List compress(Uint8List rows, int compression) =>
        Uint8List.fromList(ZLibEncoder(level: compression).convert(rows));
    int rebuiltLength(Uint8List compressed) =>
        container.rebuiltLength(compressed);
    _EncodedPng losslessResult(Uint8List compressed) {
      final size = rebuiltLength(compressed);
      return (
        bytes: size >= source.length ? source : container.rebuild(compressed),
        candidateBytes: size,
      );
    }

    final tryVariance =
        canQuantize &&
        quality == PngQuality.smallest &&
        speed == PngSpeed.thorough &&
        (container.colorType == 2 || container.colorType == 6);
    Uint8List? losslessCompressed = tryVariance
        ? null
        : compress(inflated, level);
    if (canQuantize) {
      final indexed = _indexedPng(
        container.width,
        container.height,
        _readPixels(container, inflated),
        quality == PngQuality.smallest ? 128 : 256,
        level,
        refine: quality == PngQuality.balanced,
        speed: speed,
        tryVariance: tryVariance,
      );
      if (tryVariance) {
        // RGB extraction unfilters in place. Restore the original scanlines
        // after releasing the pixel map instead of retaining a second copy.
        inflated = _inflate(idat, expectedInflated, exact: expectedInflated);
      }
      if (indexed != null) {
        // Include length, type and CRC before allocating a tagged candidate.
        final size = paletteMetadata.fold<int>(
          indexed.bytes.length,
          (bytes, chunk) => bytes + 12 + chunk.data.length,
        );
        final metadataBytes = size - indexed.bytes.length;
        final alternative = indexed.alternative;
        final alternativeSize = alternative == null
            ? size
            : metadataBytes + alternative.length;
        final useAlternative =
            alternative != null && alternativeSize < source.length;
        final selected = useAlternative ? alternative : indexed.bytes;
        final selectedSize = useAlternative ? alternativeSize : size;
        final canDeferLossless = indexed.usedVariance;
        final level6Size = canDeferLossless && selectedSize * 2 < source.length
            ? rebuiltLength(compress(inflated, 6))
            : null;
        // Skip the expensive level-9 trial only for a decisive indexed win.
        if (canDeferLossless &&
            selectedSize * 2 < source.length &&
            selectedSize * 2 < level6Size!) {
          return (
            bytes: _insertPaletteMetadata(selected, paletteMetadata),
            candidateBytes: selectedSize,
          );
        }
        losslessCompressed ??= compress(inflated, level);
        final losslessSize = rebuiltLength(losslessCompressed);
        if (selectedSize < losslessSize) {
          return (
            bytes: _insertPaletteMetadata(selected, paletteMetadata),
            candidateBytes: selectedSize,
          );
        }
        return losslessResult(losslessCompressed);
      }
    }
    return losslessResult(losslessCompressed ?? compress(inflated, level));
  }

  static Uint8List _insertPaletteMetadata(
    Uint8List encoded,
    List<PngChunk> metadata,
  ) {
    if (metadata.isEmpty) return encoded;
    // PNG signature is 8 bytes; fixed-size IHDR adds 12 framing + 13 data.
    const afterIhdr = 8 + 12 + 13;
    final out = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(encoded, 0, afterIhdr));
    for (final chunk in metadata) {
      out.add(PngContainer.writeChunk(chunk.type, chunk.data));
    }
    out.add(Uint8List.sublistView(encoded, afterIhdr));
    return out.toBytes();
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

    // RGB and RGBA here are non-interlaced with 8-bit channels.
    // This consumes the filtered scanlines in place.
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

  static _IndexedPng? _indexedPng(
    int width,
    int height,
    Iterable<int> pixels,
    int budget,
    int level, {
    required bool refine,
    required PngSpeed speed,
    required bool tryVariance,
  }) {
    // Counts become palette indices once the histogram has been consumed.
    final mapping = <int, int>{};
    final seenAlpha = Uint8List(256);
    var alphaCount = 0;
    for (final rgba in pixels) {
      final count = mapping[rgba];
      if (count == null) {
        if (mapping.length == 300000) return null;
        if (seenAlpha[rgba & 255] == 0) {
          if (++alphaCount > budget) return null;
          seenAlpha[rgba & 255] = 1;
        }
      }
      mapping[rgba] = (count ?? 0) + 1;
    }
    final opaque = alphaCount == 1 && seenAlpha[255] == 1;
    if (tryVariance && mapping.length > budget && opaque) {
      if (mapping.length <= 32768) {
        final candidate = _tryVariancePng(
          mapping,
          pixels,
          width,
          height,
          level,
        );
        if (candidate != null) return candidate;
      } else if (mapping.length <= 100000) {
        final pixelList = pixels is List<int>
            ? pixels
            : pixels.toList(growable: false);
        final baselineMapping = Map<int, int>.from(mapping);
        final baselinePalette = <int>[];
        if (!_quantize(
          baselineMapping,
          baselinePalette,
          budget,
          refine,
          speed,
          width * height,
        )) {
          return null;
        }
        final baseline = _encodeIndexedPng(
          width,
          height,
          pixelList,
          baselineMapping,
          baselinePalette,
          level,
        );
        final baselineError = _RgbError();
        for (final entry in mapping.entries) {
          baselineError.add(
            entry.key,
            baselinePalette[baselineMapping[entry.key]!],
            entry.value,
          );
        }
        final gradient = _tryHighColorGradientPng(
          mapping,
          pixelList,
          width,
          height,
          level,
          baselineError,
        );
        final alternative =
            gradient != null && gradient.length * 100 <= baseline.length * 103
            ? gradient
            : null;
        return (
          bytes: baseline,
          usedVariance: alternative != null,
          alternative: alternative,
        );
      }
    }
    final palette = <int>[];
    if (mapping.length <= budget) {
      // Every colour fits exactly. No boxes, trees or refinement needed.
      palette.addAll(mapping.keys);
      for (var i = 0; i < palette.length; i++) {
        mapping[palette[i]] = i;
      }
    } else if (!_quantize(
      mapping,
      palette,
      budget,
      refine,
      speed,
      width * height,
    )) {
      return null;
    }

    final bytes = _encodeIndexedPng(
      width,
      height,
      pixels,
      mapping,
      palette,
      level,
    );
    return (bytes: bytes, usedVariance: false, alternative: null);
  }

  static Uint8List _encodeIndexedPng(
    int width,
    int height,
    Iterable<int> pixels,
    Map<int, int> mapping,
    List<int> palette,
    int level,
  ) {
    final indexed = _paletteImage(width, height, palette);
    final indexes = (indexed.data as img.ImageDataUint8).data;
    var outIndex = 0;
    for (final rgba in pixels) {
      indexes[outIndex++] = mapping[rgba]!;
    }
    return img.encodePng(indexed, level: level);
  }

  static img.Image _paletteImage(int width, int height, List<int> palette) {
    final opaque = palette.every((rgba) => (rgba & 255) == 255);
    final rgbaPalette = img.PaletteUint8(palette.length, opaque ? 3 : 4);
    for (var i = 0; i < palette.length; i++) {
      rgbaPalette.setRgba(
        i,
        (palette[i] >> 24) & 255,
        (palette[i] >> 16) & 255,
        (palette[i] >> 8) & 255,
        palette[i] & 255,
      );
    }
    return img.Image(
      width: width,
      height: height,
      format: img.Format.uint8,
      numChannels: 1,
      withPalette: true,
      palette: rgbaPalette,
    );
  }

  static bool _quantize(
    Map<int, int> mapping,
    List<int> palette,
    int budget,
    bool refine,
    PngSpeed speed,
    int pixelCount,
  ) {
    final groups = <int, List<_Color>>{};
    for (final entry in mapping.entries) {
      final alpha = entry.key & 255;
      (groups[alpha] ??= []).add(_Color(entry.key, entry.value));
    }
    final alphas = groups.keys.toList()..sort();
    final boxes = [for (final alpha in alphas) _ColorBox(groups[alpha]!)];
    while (boxes.length < budget) {
      var best = 0;
      for (var i = 1; i < boxes.length; i++) {
        if (boxes[i].score > boxes[best].score) best = i;
      }
      // More unique colours than slots guarantees a non-singleton box.
      final halves = boxes.removeAt(best).split(useHistogram: refine);
      boxes
        ..add(halves.$1)
        ..add(halves.$2);
    }
    final representatives = <int, List<int>>{};
    for (final box in boxes) {
      final alpha = box.colors.first.rgba & 255;
      var r = 0, g = 0, b = 0;
      for (final color in box.colors) {
        r += color.channel(0) * color.count;
        g += color.channel(1) * color.count;
        b += color.channel(2) * color.count;
      }
      (representatives[alpha] ??= []).add(
        ((r ~/ box.total) << 24) |
            ((g ~/ box.total) << 16) |
            ((b ~/ box.total) << 8) |
            alpha,
      );
    }

    var error = 0;
    for (final alpha in alphas) {
      final colors = groups[alpha]!;
      final first = palette.length;
      palette.addAll(representatives[alpha]!);
      final count = palette.length - first;
      if (count == colors.length) {
        for (var i = first; i < palette.length; i++) {
          mapping[palette[i]] = i;
        }
        continue;
      }
      final tree = count == 1 ? null : _PaletteTree(palette, first, count);
      if (!refine) {
        for (final color in colors) {
          mapping[color.rgba] = tree?.nearest(color.rgba) ?? first;
        }
        if (speed == PngSpeed.thorough) {
          _refineFixedPalette(colors, palette, first, count, mapping);
        }
        continue;
      }
      final assignments = Uint8List(colors.length);
      var cap = 0;
      for (var i = 0; i < colors.length; i++) {
        final color = colors[i];
        final nearest = tree?.nearest(color.rgba) ?? first;
        assignments[i] = nearest - first;
        final p = palette[nearest];
        for (var channel = 0; channel < 3; channel++) {
          final delta =
              (color.channel(channel) - _PaletteTree._channel(p, channel))
                  .abs();
          if (delta > cap) cap = delta;
        }
      }
      // Spread a fixed search budget proportionally across alpha groups.
      final rounds = speed == PngSpeed.fast ? 3 : 6;
      _refinePaletteGroup(
        colors,
        palette,
        first,
        count,
        assignments,
        cap,
        searches: count == 1
            ? 0
            : rounds * 80000 * colors.length ~/ mapping.length,
        maxRounds: rounds,
      );
      for (var i = 0; i < colors.length; i++) {
        final color = colors[i];
        final index = first + assignments[i];
        mapping[color.rgba] = index;
        error += color.count * _Color.l1Distance(color.rgba, palette[index]);
      }
      // Exact alpha can leave too few entries to reproduce RGB gradients.
      const maxMeanChannelError = 12;
      if (error > maxMeanChannelError * 3 * pixelCount) return false;
    }
    return true;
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
    _bestDistance = 9 * 255 * 255 + 1;
    _search(_root, rgba);
    return _bestIndex;
  }

  int nearestL1Capped(int rgba, int initialIndex, int cap) {
    _bestIndex = initialIndex;
    _bestDistance = _Color.l1Distance(rgba, palette[initialIndex]);
    // Keep an exact assignment stable even if two medians now coincide.
    if (_bestDistance == 0) return initialIndex;
    _searchL1(_root, rgba, cap);
    return _bestIndex;
  }

  void _searchL1(_PaletteNode? node, int rgba, int cap) {
    if (node == null) return;
    final p = palette[node.index];
    final dr = ((rgba >> 24) - (p >> 24)).abs();
    final dg = (((rgba >> 16) & 255) - ((p >> 16) & 255)).abs();
    final db = (((rgba >> 8) & 255) - ((p >> 8) & 255)).abs();
    if (dr <= cap && dg <= cap && db <= cap) {
      final distance = dr + dg + db;
      if (distance < _bestDistance ||
          (distance == _bestDistance && node.index < _bestIndex)) {
        _bestIndex = node.index;
        _bestDistance = distance;
      }
    }
    final delta = _channel(rgba, node.channel) - _channel(p, node.channel);
    final near = delta < 0 ? node.left : node.right;
    final far = delta < 0 ? node.right : node.left;
    _searchL1(near, rgba, cap);
    if (delta.abs() <= cap && delta.abs() <= _bestDistance) {
      _searchL1(far, rgba, cap);
    }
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

void _refinePaletteGroup(
  List<_Color> colors,
  List<int> palette,
  int first,
  int clusterCount,
  Uint8List assignments,
  int cap, {
  required int searches,
  required int maxRounds,
}) {
  // Baseline assignments define cap; bounded medians cannot increase error.
  const plane = 256;
  const clusterStride = 3 * plane;
  final histogram = Uint32List(clusterCount * clusterStride);
  final totals = Uint32List(clusterCount);
  for (var pass = 0; ; pass++) {
    if (pass > 0) {
      histogram.fillRange(0, histogram.length, 0);
      totals.fillRange(0, clusterCount, 0);
    }
    for (var i = 0; i < colors.length; i++) {
      final cluster = assignments[i];
      final color = colors[i];
      final r = color.channel(0), g = color.channel(1), b = color.channel(2);
      final offset = cluster * clusterStride;
      histogram[offset + r] += color.count;
      histogram[offset + plane + g] += color.count;
      histogram[offset + 2 * plane + b] += color.count;
      totals[cluster] += color.count;
    }
    for (var cluster = 0; cluster < clusterCount; cluster++) {
      final offset = cluster * clusterStride;
      final total = totals[cluster];
      if (total == 0) continue;
      final r = _boundedMedian(histogram, offset, total, cap);
      final g = _boundedMedian(histogram, offset + plane, total, cap);
      final b = _boundedMedian(histogram, offset + 2 * plane, total, cap);
      palette[first + cluster] =
          (r << 24) | (g << 16) | (b << 8) | (palette[first + cluster] & 255);
    }
    if (pass == maxRounds || searches == 0) break;
    final tree = _PaletteTree(palette, first, clusterCount);
    var changed = false;
    // Sample evenly for a partial final pass instead of dropping a whole pass.
    final limit = searches < colors.length ? searches : colors.length;
    searches -= limit;
    for (var j = 0; j < limit; j++) {
      final i = limit == colors.length ? j : j * colors.length ~/ limit;
      final initial = first + assignments[i];
      final nearest =
          tree.nearestL1Capped(colors[i].rgba, initial, cap) - first;
      if (nearest != assignments[i]) changed = true;
      assignments[i] = nearest;
    }
    if (!changed) break;
  }
}

int _boundedMedian(Uint32List histogram, int offset, int total, int cap) {
  var first = 0, last = 255;
  while (histogram[offset + first] == 0) {
    first++;
  }
  while (histogram[offset + last] == 0) {
    last--;
  }
  final target = (total - 1) ~/ 2;
  var cumulative = 0;
  var median = first;
  for (; median <= last; median++) {
    cumulative += histogram[offset + median];
    if (cumulative > target) break;
  }
  return median.clamp(last - cap, first + cap).toInt();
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

  static int l1Distance(int a, int b) =>
      ((a >> 24) - (b >> 24)).abs() +
      (((a >> 16) & 255) - ((b >> 16) & 255)).abs() +
      (((a >> 8) & 255) - ((b >> 8) & 255)).abs();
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
  _ColorBox(this.colors) : _stats = _BoxStats.from(colors);
  final List<_Color> colors;
  final _BoxStats _stats;
  int get score => _stats.score;
  int get total => _stats.total;

  (_ColorBox, _ColorBox) split({bool useHistogram = false}) {
    assert(colors.length > 1);
    final channel = _stats.channel;
    // Partition large boxes in linear time. Smaller boxes retain the
    // comparison sort's tie ordering when seeding the palette.
    if (useHistogram && colors.length >= 8192) {
      return _splitHistogram(channel);
    }
    final sorted = [...colors]
      ..sort((a, b) => a.channel(channel).compareTo(b.channel(channel)));
    var sum = 0, at = 0;
    while (at < sorted.length - 1 && sum < total ~/ 2) {
      sum += sorted[at++].count;
    }
    return (_ColorBox(sorted.sublist(0, at)), _ColorBox(sorted.sublist(at)));
  }

  (_ColorBox, _ColorBox) _splitHistogram(int channel) {
    final weights = List<int>.filled(256, 0);
    for (final color in colors) {
      weights[color.channel(channel)] += color.count;
    }
    var before = 0, cut = 0;
    final target = total ~/ 2;
    while (cut < 255 && before + weights[cut] < target) {
      before += weights[cut++];
    }

    final lower = <_Color>[];
    final upper = <_Color>[];
    var lastCutInLower = -1;
    for (final color in colors) {
      final value = color.channel(channel);
      if (value < cut || (value == cut && before < target)) {
        lower.add(color);
        if (value == cut) {
          before += color.count;
          lastCutInLower = lower.length - 1;
        }
      } else {
        upper.add(color);
      }
    }
    // Heavy dominant colors can cross the target alone; keep both boxes valid.
    if (lower.isEmpty) {
      lower.add(upper.removeAt(0));
    } else if (upper.isEmpty) {
      upper.add(lower.removeAt(lastCutInLower));
    }
    return (_ColorBox(lower), _ColorBox(upper));
  }
}

class _BoxStats {
  _BoxStats(this.total, this.channel, this.score);
  final int total, channel, score;

  factory _BoxStats.from(List<_Color> colors) {
    if (colors.length < 2) {
      return _BoxStats(colors.isEmpty ? 0 : colors.first.count, 0, 0);
    }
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
    if (bRange > range) {
      channel = 2;
      range = bRange;
    }
    return _BoxStats(total, channel, range * total);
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
