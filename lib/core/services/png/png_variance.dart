part of '../png_optimizer.dart';

// Leave the histogram intact until the baseline passes its quality limits.
_IndexedPng? _tryVariancePng(
  Map<int, int> mapping,
  Iterable<int> pixels,
  int width,
  int height,
  int level,
) {
  const maxSplitVisits = 1000000;
  const maxNeighborVisits = 3000000;
  var visits = mapping.length * 4;
  final colors = [for (final e in mapping.entries) _Color(e.key, e.value)];
  final scratch = _VarianceScratch();
  final boxes = <_VarianceBox>[_VarianceBox(colors, scratch)];
  bool splitTo(int target, {int workLimit = maxSplitVisits}) {
    while (boxes.length < target) {
      var bestIndex = -1;
      for (var i = 0; i < boxes.length; i++) {
        if (boxes[i].gain >= 0 &&
            (bestIndex < 0 || boxes[i].gain > boxes[bestIndex].gain)) {
          bestIndex = i;
        }
      }
      if (bestIndex < 0) return false;
      final chosen = boxes.removeAt(bestIndex);
      visits += chosen.colors.length * 4;
      if (visits > workLimit) return false;
      final leftColors = <_Color>[], rightColors = <_Color>[];
      for (final color in chosen.colors) {
        (color.channel(chosen.axis) <= chosen.cut ? leftColors : rightColors)
            .add(color);
      }
      if (leftColors.isEmpty || rightColors.isEmpty) return false;
      final left = _VarianceBox(leftColors, scratch);
      final right = _VarianceBox(rightColors, scratch);
      boxes
        ..add(left)
        ..add(right);
    }
    return true;
  }

  if (!splitTo(88)) return null;
  final palette = _variancePalette(colors, boxes);
  final tree = _PaletteTree(palette, 0, palette.length);
  final baseline = _RgbError();
  final assignments = Uint8List(colors.length);
  for (var i = 0; i < colors.length; i++) {
    final color = colors[i];
    final index = tree.nearest(color.rgba);
    assignments[i] = index;
    baseline.add(color.rgba, palette[index], color.count);
  }
  final n = width * height;
  final p99 = baseline.percentile99(n);
  if (baseline.absolute > .75 * 3 * n ||
      baseline.squared > 1.44 * 3 * n ||
      p99 > 5 ||
      baseline.maximum > 32) {
    return null;
  }
  for (var i = 0; i < colors.length; i++) {
    mapping[colors[i].rgba] = assignments[i];
  }
  final baseMapping = Map<int, int>.from(mapping);
  final image = PngOptimizer._paletteImage(width, height, palette);
  final indices = (image.data as img.ImageDataUint8).data;
  var pos = 0;
  for (final rgba in pixels) {
    indices[pos++] = mapping[rgba]!;
  }
  final bytes = img.encodePng(image, level: level);
  // Continue splitting the same boxes under the same work limit.
  final largerAlternative =
      baseline.absolute > 0 && splitTo(103, workLimit: maxNeighborVisits)
      ? _neighborPng(
          pixels,
          width,
          height,
          level,
          mapping,
          _variancePalette(colors, boxes),
          baseline,
          p99,
        )
      : null;
  final alternative =
      largerAlternative != null &&
          largerAlternative.length * 100 <= bytes.length * 103
      ? largerAlternative
      : _neighborPng(
          pixels,
          width,
          height,
          level,
          baseMapping,
          palette,
          baseline,
          p99,
        );
  return (
    bytes: bytes,
    usedVariance: true,
    alternative:
        alternative != null && alternative.length * 100 <= bytes.length * 103
        ? alternative
        : null,
  );
}

List<int> _variancePalette(List<_Color> colors, List<_VarianceBox> boxes) {
  final target = boxes.length;
  final workPalette = <int>[];
  for (final box in boxes) {
    var r = 0, g = 0, b = 0, count = 0;
    for (final color in box.colors) {
      count += color.count;
      r += color.channel(0) * color.count;
      g += color.channel(1) * color.count;
      b += color.channel(2) * color.count;
    }
    workPalette.add(
      (_roundMean(r, count) << 24) |
          (_roundMean(g, count) << 16) |
          (_roundMean(b, count) << 8) |
          255,
    );
  }

  final assignments = Uint8List(colors.length);
  for (var update = 0; update < 3; update++) {
    final tree = _PaletteTree(workPalette, 0, workPalette.length);
    var changed = false;
    final sums = List<int>.filled(target * 4, 0);
    for (var i = 0; i < colors.length; i++) {
      final color = colors[i];
      final next = tree.nearest(color.rgba);
      if (next != assignments[i]) changed = true;
      assignments[i] = next;
      final offset = next * 4;
      sums[offset] += color.channel(0) * color.count;
      sums[offset + 1] += color.channel(1) * color.count;
      sums[offset + 2] += color.channel(2) * color.count;
      sums[offset + 3] += color.count;
    }
    for (var i = 0; i < target; i++) {
      final offset = i * 4, count = sums[offset + 3];
      if (count != 0) {
        workPalette[i] =
            (_roundMean(sums[offset], count) << 24) |
            (_roundMean(sums[offset + 1], count) << 16) |
            (_roundMean(sums[offset + 2], count) << 8) |
            255;
      }
    }
    if (!changed && update > 0) break;
  }

  return workPalette;
}

Uint8List? _tryHighColorGradientPng(
  Map<int, int> frequencies,
  List<int> pixels,
  int width,
  int height,
  int level,
  _RgbError baselineError,
) {
  const paletteSize = 144;
  const maxSplitVisits = 4000000;
  var visits = frequencies.length * 4;
  if (visits > maxSplitVisits) return null;

  final colors = [
    for (final entry in frequencies.entries) _Color(entry.key, entry.value),
  ];
  final scratch = _VarianceScratch();
  final boxes = <_VarianceBox>[_VarianceBox(colors, scratch)];
  while (boxes.length < paletteSize) {
    var bestIndex = -1;
    for (var i = 0; i < boxes.length; i++) {
      if (boxes[i].gain >= 0 &&
          (bestIndex < 0 || boxes[i].gain > boxes[bestIndex].gain)) {
        bestIndex = i;
      }
    }
    if (bestIndex < 0) return null;
    final chosen = boxes.removeAt(bestIndex);
    visits += chosen.colors.length * 4;
    if (visits > maxSplitVisits) return null;
    final leftColors = <_Color>[], rightColors = <_Color>[];
    for (final color in chosen.colors) {
      (color.channel(chosen.axis) <= chosen.cut ? leftColors : rightColors).add(
        color,
      );
    }
    if (leftColors.isEmpty || rightColors.isEmpty) return null;
    boxes
      ..add(_VarianceBox(leftColors, scratch))
      ..add(_VarianceBox(rightColors, scratch));
  }

  final palette = _variancePalette(colors, boxes);
  final tree = _PaletteTree(palette, 0, palette.length);
  final mapping = <int, int>{};
  for (final color in colors) {
    mapping[color.rgba] = tree.nearest(color.rgba);
  }

  final indexes = Uint8List(width * height);
  final rowCarry = Int32List(width * 3);
  final error = _RgbError();
  var leftRed = 0, leftGreen = 0, leftBlue = 0;
  var position = 0;
  for (final rgba in pixels) {
    final x = position % width;
    var index = mapping[rgba]!;
    if (position >= width && x > 0) {
      final left = indexes[position - 1];
      final above = indexes[position - width];
      if (index != left && index != above) {
        final leftCost = _rgbCost(rgba, palette[left]);
        final aboveCost = _rgbCost(rgba, palette[above]);
        final allowance = left == above ? 16 : 8;
        if (leftCost <= _rgbCost(rgba, palette[index]) + allowance ||
            aboveCost <= _rgbCost(rgba, palette[index]) + allowance) {
          index = leftCost <= aboveCost ? left : above;
        }
      }
    }

    var redError = 0, greenError = 0, blueError = 0;
    if (position >= width &&
        x > 0 &&
        (_luminance(rgba) - _luminance(pixels[position - 1])).abs() < 96 &&
        (_luminance(rgba) - _luminance(pixels[position - width])).abs() < 96) {
      redError = (leftRed + rowCarry[x]) * 65 ~/ 200;
      greenError = (leftGreen + rowCarry[x + width]) * 65 ~/ 200;
      blueError = (leftBlue + rowCarry[x + width * 2]) * 65 ~/ 200;
      final flatPatch =
          x >= 2 &&
          position >= width * 2 &&
          index == indexes[position - 1] &&
          index == indexes[position - width] &&
          index == indexes[position - width - 1] &&
          index == indexes[position - 2] &&
          index == indexes[position - width * 2] &&
          index == indexes[position - width * 2 - 2] &&
          index == indexes[position - width * 2 - 1] &&
          index == indexes[position - width - 2];
      if (flatPatch &&
          (redError.abs() >= 32 ||
              greenError.abs() >= 32 ||
              blueError.abs() >= 32)) {
        final adjusted =
            (((_PaletteTree._channel(rgba, 0) + redError ~/ 20)
                    .clamp(0, 255)
                    .toInt()) <<
                24) |
            ((((_PaletteTree._channel(rgba, 1) + greenError ~/ 20)
                        .clamp(0, 255)
                        .toInt()) &
                    255) <<
                16) |
            ((((_PaletteTree._channel(rgba, 2) + blueError ~/ 20)
                        .clamp(0, 255)
                        .toInt()) &
                    255) <<
                8) |
            255;
        final adjustedIndex = tree.nearest(adjusted);
        if (_rgbCost(rgba, palette[adjustedIndex]) <=
            _rgbCost(rgba, palette[index]) + 180) {
          index = adjustedIndex;
        }
      }
    }

    final selected = palette[index];
    indexes[position++] = index;
    leftRed = rowCarry[x] =
        (redError +
                16 *
                    (_PaletteTree._channel(rgba, 0) -
                        _PaletteTree._channel(selected, 0)))
            .clamp(-160, 160)
            .toInt();
    leftGreen = rowCarry[x + width] =
        (greenError +
                16 *
                    (_PaletteTree._channel(rgba, 1) -
                        _PaletteTree._channel(selected, 1)))
            .clamp(-160, 160)
            .toInt();
    leftBlue = rowCarry[x + width * 2] =
        (blueError +
                16 *
                    (_PaletteTree._channel(rgba, 2) -
                        _PaletteTree._channel(selected, 2)))
            .clamp(-160, 160)
            .toInt();
    error.add(rgba, selected, 1);
  }

  final pixelsCount = width * height;
  if (error.absolute > baselineError.absolute ||
      error.squared > baselineError.squared ||
      error.percentile99(pixelsCount) >
          baselineError.percentile99(pixelsCount) ||
      error.maximum > baselineError.maximum ||
      (error.absolute == baselineError.absolute &&
          error.squared == baselineError.squared &&
          error.percentile99(pixelsCount) ==
              baselineError.percentile99(pixelsCount) &&
          error.maximum == baselineError.maximum)) {
    return null;
  }

  final image = PngOptimizer._paletteImage(width, height, palette);
  (image.data as img.ImageDataUint8).data.setAll(0, indexes);
  return img.encodePng(image, level: level);
}

int _rgbCost(int a, int b) {
  final r = ((a >> 24) - (b >> 24)).abs();
  final g = (((a >> 16) & 255) - ((b >> 16) & 255)).abs();
  final blue = (((a >> 8) & 255) - ((b >> 8) & 255)).abs();
  return 2 * (r * r + g * g + blue * blue + r + g + blue);
}

Uint8List? _neighborPng(
  Iterable<int> pixels,
  int width,
  int height,
  int level,
  Map<int, int> mapping,
  List<int> palette,
  _RgbError baseline,
  int baselineP99,
) {
  // Keep the weighted nearest colour on ties in the combined RGB cost.
  final tree = _PaletteTree(palette, 0, palette.length);
  for (final rgba in mapping.keys) {
    var best = tree.nearest(rgba);
    var cost = _rgbCost(rgba, palette[best]);
    for (var i = 0; i < palette.length && cost > 0; i++) {
      final candidate = _rgbCost(rgba, palette[i]);
      if (candidate < cost) {
        best = i;
        cost = candidate;
      }
    }
    mapping[rgba] = best;
  }
  final image = PngOptimizer._paletteImage(width, height, palette);
  final indices = (image.data as img.ImageDataUint8).data;
  final error = _RgbError();
  final redCarry = Int32List(width);
  final greenCarry = Int32List(width);
  final blueCarry = Int32List(width);
  var priorRowLuminance = Int32List(width);
  var currentRowLuminance = Int32List(width);
  var leftLuminance = 0;
  var leftRed = 0, leftGreen = 0, leftBlue = 0;
  var pos = 0;
  for (final rgba in pixels) {
    var best = mapping[rgba]!;
    final x = pos % width;
    final luminance = _luminance(rgba);
    if (x == 0) {
      final previous = priorRowLuminance;
      priorRowLuminance = currentRowLuminance;
      currentRowLuminance = previous;
      leftLuminance = 0;
      leftRed = 0;
      leftGreen = 0;
      leftBlue = 0;
    }
    currentRowLuminance[x] = luminance;
    final edge =
        x == 0 ||
        pos < width ||
        (luminance - leftLuminance).abs() > 48 ||
        (luminance - priorRowLuminance[x]).abs() > 48;
    final redError = edge ? 0 : (redCarry[x] + leftRed) * 56 ~/ 200;
    final greenError = edge ? 0 : (greenCarry[x] + leftGreen) * 56 ~/ 200;
    final blueError = edge ? 0 : (blueCarry[x] + leftBlue) * 56 ~/ 200;
    final coarse = _rgbCost(rgba, palette[best]) >= 24;
    final threshold = coarse ? 12 : 56;
    if (!edge &&
        (coarse ||
            (x > 1 &&
                pos >= width * 2 &&
                indices[pos - 2 * width - 1] == best &&
                indices[pos - 2 * width - 2] == best &&
                indices[pos - width - 2] == best &&
                indices[pos - 2] == best &&
                indices[pos - width - 1] == best &&
                indices[pos - 2 * width] == best &&
                indices[pos - 1] == best &&
                indices[pos - width] == best)) &&
        (redError.abs() >= threshold ||
            greenError.abs() >= threshold ||
            blueError.abs() >= threshold)) {
      int correction(int value) => value.abs() < threshold
          ? 0
          : ((value.abs() - threshold + 16) ~/ 16).clamp(1, 7) * value.sign;
      final adjusted =
          (((rgba >> 24) + correction(redError)).clamp(0, 255) << 24) |
          ((((rgba >> 16) & 255) + correction(greenError)).clamp(0, 255) <<
              16) |
          ((((rgba >> 8) & 255) + correction(blueError)).clamp(0, 255) << 8) |
          255;
      final candidate = tree.nearest(adjusted);
      if (_rgbCost(rgba, palette[candidate]) <=
          _rgbCost(rgba, palette[best]) + (coarse ? 100 : 20)) {
        best = candidate;
      }
    }
    final selected = palette[best];
    leftRed = redCarry[x] = (redError + ((rgba >> 24) - (selected >> 24)) * 16)
        .clamp(-112, 112);
    leftGreen = greenCarry[x] =
        (greenError + (((rgba >> 16) & 255) - ((selected >> 16) & 255)) * 16)
            .clamp(-112, 112);
    leftBlue = blueCarry[x] =
        (blueError + (((rgba >> 8) & 255) - ((selected >> 8) & 255)) * 16)
            .clamp(-112, 112);
    leftLuminance = luminance;
    indices[pos++] = best;
    error.add(rgba, selected, 1);
    if (error.maximum > baseline.maximum) return null;
  }
  if (error.absolute * 100 > baseline.absolute * 102 ||
      error.squared * 100 > baseline.squared * 103 ||
      error.percentile99(pos) > baselineP99) {
    return null;
  }
  return img.encodePng(image, level: level);
}

int _luminance(int rgba) =>
    ((rgba >> 24) & 255) * 4 +
    ((rgba >> 16) & 255) * 10 +
    ((rgba >> 8) & 255) * 2;

class _RgbError {
  final _peaks = Uint32List(256);
  int absolute = 0, squared = 0, maximum = 0;

  void add(int a, int b, int count) {
    final r = ((a >> 24) - (b >> 24)).abs();
    final g = (((a >> 16) & 255) - ((b >> 16) & 255)).abs();
    final blue = (((a >> 8) & 255) - ((b >> 8) & 255)).abs();
    absolute += (r + g + blue) * count;
    squared += (r * r + g * g + blue * blue) * count;
    final peak = r > g ? (r > blue ? r : blue) : (g > blue ? g : blue);
    _peaks[peak] += count;
    if (peak > maximum) maximum = peak;
  }

  int percentile99(int total) {
    var cumulative = 0;
    for (var i = 0; i < maximum; i++) {
      cumulative += _peaks[i];
      if (cumulative * 100 >= 99 * total) return i;
    }
    return maximum;
  }
}

int _roundMean(int sum, int count) => (sum + count ~/ 2) ~/ count;

class _VarianceBox {
  _VarianceBox(this.colors, _VarianceScratch scratch) {
    _findSplit(scratch);
  }
  final List<_Color> colors;
  double gain = -1;
  int axis = 0, cut = 0;

  void _findSplit(_VarianceScratch scratch) {
    if (colors.length < 2) return;
    for (var candidateAxis = 0; candidateAxis < 3; candidateAxis++) {
      final counts = scratch.counts;
      counts.fillRange(0, 256, 0);
      for (final bins in scratch.channelSums) {
        bins.fillRange(0, 256, 0);
      }
      final totalSums = List<int>.filled(3, 0);
      var totalCount = 0;
      for (final c in colors) {
        final v = c.channel(candidateAxis);
        counts[v] += c.count;
        for (var channel = 0; channel < 3; channel++) {
          final channelValue = c.channel(channel);
          scratch.channelSums[channel][v] += channelValue * c.count;
          totalSums[channel] += c.channel(channel) * c.count;
        }
        totalCount += c.count;
      }
      var leftN = 0;
      var best = -1.0, bestCut = -1;
      final leftChannelSums = List<int>.filled(3, 0);
      for (var cut = 0; cut < 255; cut++) {
        leftN += counts[cut];
        for (var channel = 0; channel < 3; channel++) {
          leftChannelSums[channel] += scratch.channelSums[channel][cut];
        }
        final rightN = totalCount - leftN;
        if (leftN == 0 || rightN == 0) continue;
        final factor = leftN * rightN / totalCount;
        var weightedSquaredDelta = 0.0;
        for (var channel = 0; channel < 3; channel++) {
          final leftChannelSum = leftChannelSums[channel];
          final delta =
              leftChannelSum / leftN -
              (totalSums[channel] - leftChannelSum) / rightN;
          weightedSquaredDelta +=
              (channel == 0
                  ? 3
                  : channel == 1
                  ? 4
                  : 2) *
              delta *
              delta;
        }
        final gain = factor * weightedSquaredDelta;
        if (gain > best) {
          best = gain;
          bestCut = cut;
        }
      }
      if (bestCut >= 0 && best > gain) {
        gain = best;
        axis = candidateAxis;
        cut = bestCut;
      }
    }
  }
}

class _VarianceScratch {
  final counts = List<int>.filled(256, 0);
  final channelSums = List.generate(3, (_) => List<int>.filled(256, 0));
}
