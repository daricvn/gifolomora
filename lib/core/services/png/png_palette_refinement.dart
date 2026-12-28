part of '../png_optimizer.dart';

/// Refines a fixed palette without changing any color's assigned slot.
///
/// Each channel is chosen independently. The replacement must not make the
/// slot's weighted absolute or squared error worse, and no channel may exceed
/// the largest channel error already present in this alpha group.
void _refineFixedPalette(
  List<_Color> colors,
  List<int> palette,
  int first,
  int count,
  Map<int, int> mapping,
) {
  const channelCount = 3;
  const bins = 256;
  const stride = channelCount * bins;
  final histogram = Uint32List(count * stride);
  final assigned = Uint8List(count);
  var groupMaxError = 0;

  for (final color in colors) {
    final slot = mapping[color.rgba]! - first;
    assert(slot >= 0 && slot < count);
    assigned[slot] = 1;
    final rgba = palette[first + slot];
    for (var channel = 0; channel < channelCount; channel++) {
      final value = color.channel(channel);
      final original = _PaletteTree._channel(rgba, channel);
      final error = (value - original).abs();
      if (error > groupMaxError) groupMaxError = error;
      histogram[slot * stride + channel * bins + value] += color.count;
    }
  }

  for (var slot = 0; slot < count; slot++) {
    if (assigned[slot] == 0) continue;
    final paletteIndex = first + slot;
    final rgba = palette[paletteIndex];
    var replacement = rgba;

    for (var channel = 0; channel < channelCount; channel++) {
      final offset = slot * stride + channel * bins;
      final current = _PaletteTree._channel(rgba, channel);
      var totalCount = 0;
      var totalSum = 0;
      var baselineAbsolute = 0;
      var minimum = 255;
      var maximum = 0;
      for (var value = 0; value < bins; value++) {
        final weight = histogram[offset + value];
        if (weight == 0) continue;
        totalCount += weight;
        totalSum += value * weight;
        baselineAbsolute += (value - current).abs() * weight;
        if (value < minimum) minimum = value;
        if (value > maximum) maximum = value;
      }
      if (totalCount == 0) continue;

      // The sum of squared sample values cancels when comparing candidates.
      int squaredCost(int value) => value * (value * totalCount - 2 * totalSum);
      final baselineSquared = squaredCost(current);
      final lower = (maximum - groupMaxError).clamp(0, 255);
      final upper = (minimum + groupMaxError).clamp(0, 255);
      var best = current;
      var bestAbsolute = baselineAbsolute;
      var bestSquared = baselineSquared;
      var leftCount = 0;
      var leftSum = 0;
      for (var value = 0; value < bins; value++) {
        final weight = histogram[offset + value];
        leftCount += weight;
        leftSum += value * weight;
        if (value < lower || value > upper) continue;
        final absolute =
            value * leftCount -
            leftSum +
            (totalSum - leftSum) -
            value * (totalCount - leftCount);
        if (absolute > baselineAbsolute) continue;
        final squared = squaredCost(value);
        if (squared > baselineSquared) continue;
        if (absolute < bestAbsolute ||
            (absolute == bestAbsolute && squared < bestSquared)) {
          best = value;
          bestAbsolute = absolute;
          bestSquared = squared;
        }
      }
      final shift = (3 - channel) * 8;
      replacement = (replacement & ~(255 << shift)) | (best << shift);
    }
    palette[paletteIndex] = replacement;
  }
}
