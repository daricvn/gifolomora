import 'dart:math' as math;
import 'dart:typed_data';

import 'video_enhancement_eligibility.dart';

enum VideoEnhancementInputIssue {
  container,
  codec,
  pixelAspect,
  format,
  tracks,
  timing,
  read,
  duration,
}

final class PreparedVideoInvalid implements Exception {
  const PreparedVideoInvalid(this.reason, [this.issue]);
  final String reason;
  final VideoEnhancementInputIssue? issue;
  @override
  String toString() => 'PreparedVideoInvalid: $reason';
}

final class VideoRate {
  factory VideoRate(int numerator, int denominator) {
    if (numerator <= 0 || denominator <= 0) {
      throw const PreparedVideoInvalid('Invalid rational rate');
    }
    final divisor = numerator.gcd(denominator);
    final num = numerator ~/ divisor;
    final den = denominator ~/ divisor;
    if (num > 0x7fffffff || den > 0x7fffffff) {
      throw const PreparedVideoInvalid('Rate exceeds the FFmpeg time base');
    }
    return VideoRate._(num, den);
  }

  const VideoRate._(this.numerator, this.denominator);
  final int numerator, denominator;

  /// Use the decimal spelling of the UI value as the exact edit speed.
  factory VideoRate.speed(double speed) {
    if (!speed.isFinite || speed < 0.1 || speed > 10) {
      throw const PreparedVideoInvalid('Invalid speed');
    }
    // Video Studio's speed control snaps to two decimal places.
    return VideoRate((speed * 100).round(), 100);
  }
}

typedef VideoFrameRange = ({int start, int end});

/// An exact position in the selected stream's time base.
final class VideoSourceTime implements Comparable<VideoSourceTime> {
  factory VideoSourceTime(BigInt numerator, BigInt denominator) {
    assert(denominator > BigInt.zero);
    final divisor = numerator.gcd(denominator);
    return VideoSourceTime._(numerator ~/ divisor, denominator ~/ divisor);
  }

  const VideoSourceTime._(this.numerator, this.denominator);
  factory VideoSourceTime.ticks(int value) =>
      VideoSourceTime._(BigInt.from(value), BigInt.one);

  final BigInt numerator, denominator;

  VideoSourceTime operator +(VideoSourceTime other) => VideoSourceTime(
    numerator * other.denominator + other.numerator * denominator,
    denominator * other.denominator,
  );
  VideoSourceTime operator -(VideoSourceTime other) => VideoSourceTime(
    numerator * other.denominator - other.numerator * denominator,
    denominator * other.denominator,
  );
  VideoSourceTime scaled(int num, int den) => VideoSourceTime(
    numerator * BigInt.from(num),
    denominator * BigInt.from(den),
  );

  int round() {
    final magnitude =
        (numerator.abs() * BigInt.two + denominator) ~/
        (denominator * BigInt.two);
    return (numerator.isNegative ? -magnitude : magnitude).toInt();
  }

  @override
  int compareTo(VideoSourceTime other) =>
      (numerator * other.denominator).compareTo(other.numerator * denominator);
}

final class VideoNormalizationSpan {
  const VideoNormalizationSpan({
    required this.sourceStartTicks,
    required this.sourceEndTicks,
    required this.slotStart,
    required this.slotEnd,
    required this.sourceStartSample,
    required this.sourceEndSample,
    required this.outputStartSample,
    required this.outputEndSample,
  });

  final VideoSourceTime sourceStartTicks, sourceEndTicks;
  final int slotStart, slotEnd;

  /// Source samples are relative to the first displayed video PTS. Output
  /// samples are cumulative across the retained spans, before edit speed.
  final int sourceStartSample,
      sourceEndSample,
      outputStartSample,
      outputEndSample;
}

/// Single authority for frame selection and audio in a staged source. Source
/// ordinals stay stable across sequential replay and any verified seek.
final class NormalizationPlan {
  NormalizationPlan._({
    required this.source,
    required Int64List sourcePts,
    required Int32List frameIdentities,
    required List<VideoNormalizationSpan> spans,
    required this.sourceRate,
    required this.outputRate,
    required this.exactCfr,
    required this.quantizedCfr,
    required this.finalDurationTicks,
    required Set<int> formatChangeSlots,
    required this.hasHdr,
    required this.needsFullDecode,
  }) : sourcePts = Int64List.fromList(sourcePts).asUnmodifiableView(),
       frameIdentities = frameIdentities.asUnmodifiableView(),
       spans = List.unmodifiable(spans),
       formatChangeSlots = Set.unmodifiable(formatChangeSlots);

  factory NormalizationPlan.fromDecoded({
    required SourceDescriptor source,
    required Int64List sourcePts,
    required int lastDecodedDuration,
    required VideoRate speed,
    List<int> formatChanges = const [],
    List<VideoFrameRange> hdrRanges = const [],
    bool hasInterlacedFrames = false,
    VideoRate? guessedRate,
    List<({int startMs, int endMs})>? keepRanges,
    List<VideoFrameRange>? legacyRanges,
    int? retainedSecondsCap,
  }) {
    if (sourcePts.isEmpty || sourcePts.first != source.firstDisplayedPts) {
      throw const PreparedVideoInvalid('Empty or inconsistent video timeline');
    }
    if (source.timeBaseNumerator <= 0 || source.timeBaseDenominator <= 0) {
      throw const PreparedVideoInvalid('Invalid source time base');
    }
    final starts = Int64List(sourcePts.length);
    for (var i = 0; i < sourcePts.length; i++) {
      final pts = sourcePts[i];
      if (pts == -0x8000000000000000 || (i > 0 && pts < sourcePts[i - 1])) {
        throw const PreparedVideoInvalid(
          'Missing or unordered display timestamps',
          VideoEnhancementInputIssue.timing,
        );
      }
      final start = pts - source.firstDisplayedPts;
      if (start < 0) {
        throw const PreparedVideoInvalid(
          'Display timestamps exceed supported range',
        );
      }
      starts[i] = start;
    }

    final cadence = _decodedCadence(
      source,
      starts,
      lastDecodedDuration,
      guessedRate,
    );
    final nominalPeriod = cadence.exact || cadence.quantized
        ? _durationInTicks(
            source,
            cadence.rate.denominator,
            cadence.rate.numerator,
          )
        : null;
    final outputRate = VideoRate(
      cadence.rate.numerator * speed.numerator,
      cadence.rate.denominator * speed.denominator,
    );
    final maxRetained = _durationInTicks(
      source,
      VideoEnhancementTier.maxDurationMs,
      1000,
    );
    final displayedEnd =
        VideoSourceTime.ticks(starts.last) + cadence.lastDuration;
    final markOrigin =
        _durationInTicks(source, source.playbackZeroUs, 1000000) -
        VideoSourceTime.ticks(source.firstDisplayedPts);
    final zero = VideoSourceTime.ticks(0);
    final sourceSpans = <({VideoSourceTime start, VideoSourceTime end})>[];
    if (legacyRanges != null) {
      for (final range in legacyRanges) {
        sourceSpans.add((
          start: VideoSourceTime.ticks(lastDecodedDuration * range.start),
          end: VideoSourceTime.ticks(lastDecodedDuration * range.end),
        ));
      }
    } else if (keepRanges == null) {
      sourceSpans.add((start: zero, end: displayedEnd));
    } else {
      final ordered = [...keepRanges]
        ..sort((a, b) => a.startMs.compareTo(b.startMs));
      for (final range in ordered) {
        final uiStart =
            markOrigin + _durationInTicks(source, range.startMs, 1000);
        final uiEnd = markOrigin + _durationInTicks(source, range.endMs, 1000);
        final start = uiStart.compareTo(zero) < 0 ? zero : uiStart;
        final end = uiEnd.compareTo(displayedEnd) > 0 ? displayedEnd : uiEnd;
        if (start.compareTo(end) >= 0) continue;
        final previous = sourceSpans.lastOrNull;
        if (previous != null && start.compareTo(previous.end) <= 0) {
          if (end.compareTo(previous.end) > 0) {
            sourceSpans[sourceSpans.length - 1] = (
              start: previous.start,
              end: end,
            );
          }
        } else {
          sourceSpans.add((start: start, end: end));
        }
      }
    }
    final duration = sourceSpans.fold(
      zero,
      (sum, span) => sum + (span.end - span.start),
    );
    if (duration.compareTo(zero) <= 0) {
      throw const PreparedVideoInvalid('No retained video frames');
    }
    if (duration.compareTo(maxRetained) > 0) {
      throw const PreparedVideoInvalid(
        'Retained video exceeds ten minutes',
        VideoEnhancementInputIssue.duration,
      );
    }

    final cap = retainedSecondsCap == null
        ? null
        : _durationInTicks(source, retainedSecondsCap, 1);
    final maxSlots = cap == null
        ? null
        : retainedSecondsCap! *
              cadence.rate.numerator ~/
              cadence.rate.denominator;
    int frameSlots(VideoSourceTime ticks) => ticks
        .scaled(
          source.timeBaseNumerator * cadence.rate.numerator,
          source.timeBaseDenominator * cadence.rate.denominator,
        )
        .round();
    int samples(VideoSourceTime ticks) => ticks
        .scaled(source.timeBaseNumerator * 48000, source.timeBaseDenominator)
        .round();
    final retainedDuration = cap == null || duration.compareTo(cap) < 0
        ? duration
        : cap;
    final slotsUncapped = frameSlots(retainedDuration);
    final totalSlots = math.max(
      1,
      maxSlots == null ? slotsUncapped : math.min(slotsUncapped, maxSlots),
    );
    if (totalSlots > 1000000) {
      throw const PreparedVideoInvalid(
        'Retained frame count exceeds the work budget',
      );
    }
    final identities = Int32List(totalSlots);
    final spans = <VideoNormalizationSpan>[];
    var retained = zero;
    var slotStart = 0;
    var identity = 0;
    for (final span in sourceSpans) {
      final remaining = retainedDuration - retained;
      if (remaining.compareTo(zero) <= 0) break;
      final spanDuration = span.end - span.start;
      final used = spanDuration.compareTo(remaining) <= 0
          ? spanDuration
          : remaining;
      final end = span.start + used;
      final cumulative = retained + used;
      final finalSpan = cumulative.compareTo(retainedDuration) == 0;
      final slotEnd = finalSpan
          ? totalSlots
          : math.min(totalSlots, frameSlots(cumulative));
      final count = slotEnd - slotStart;
      if (count > 0 &&
          slotStart == 0 &&
          slotEnd == starts.length &&
          span.start.compareTo(zero) == 0 &&
          end.compareTo(displayedEnd) == 0 &&
          (cadence.exact || cadence.quantized)) {
        for (var slot = slotStart; slot < slotEnd; slot++) {
          identities[slot] = slot;
        }
        identity = slotEnd - 1;
      } else {
        for (var slot = 0; slot < count; slot++) {
          final center = span.start + used.scaled(2 * slot + 1, 2 * count);
          if (nominalPeriod != null) {
            identity =
                ((center.numerator * nominalPeriod.denominator) ~/
                        (center.denominator * nominalPeriod.numerator))
                    .toInt()
                    .clamp(0, starts.length - 1);
          } else {
            while (identity + 1 < starts.length &&
                VideoSourceTime.ticks(starts[identity + 1]).compareTo(center) <=
                    0) {
              identity++;
            }
          }
          identities[slotStart + slot] = identity;
        }
      }
      spans.add(
        VideoNormalizationSpan(
          sourceStartTicks:
              span.start + VideoSourceTime.ticks(source.firstDisplayedPts),
          sourceEndTicks: end + VideoSourceTime.ticks(source.firstDisplayedPts),
          slotStart: slotStart,
          slotEnd: slotEnd,
          sourceStartSample: samples(span.start),
          sourceEndSample: samples(end),
          outputStartSample: samples(retained),
          outputEndSample: samples(cumulative),
        ),
      );
      retained = cumulative;
      slotStart = slotEnd;
    }
    final formatChangeSlots = <int>{};
    if (formatChanges.isNotEmpty) {
      var nextChange = 0;
      for (var slot = 0; slot < identities.length; slot++) {
        final previousChange = nextChange;
        while (nextChange < formatChanges.length &&
            formatChanges[nextChange] <= identities[slot]) {
          nextChange++;
        }
        if (slot > 0 && nextChange != previousChange) {
          formatChangeSlots.add(slot);
        }
      }
    }
    var hasHdr = false;
    if (hdrRanges.isNotEmpty) {
      var nextRange = 0;
      for (final index in identities) {
        while (nextRange < hdrRanges.length &&
            hdrRanges[nextRange].end <= index) {
          nextRange++;
        }
        if (nextRange == hdrRanges.length) break;
        if (hdrRanges[nextRange].start <= index) {
          hasHdr = true;
          break;
        }
      }
    }
    return NormalizationPlan._(
      source: source,
      sourcePts: sourcePts,
      frameIdentities: identities,
      spans: spans,
      sourceRate: cadence.rate,
      outputRate: outputRate,
      exactCfr: cadence.exact,
      quantizedCfr: cadence.quantized,
      finalDurationTicks: cadence.lastDuration,
      formatChangeSlots: formatChangeSlots,
      hasHdr: hasHdr,
      needsFullDecode: hasInterlacedFrames || formatChanges.isNotEmpty,
    );
  }

  final SourceDescriptor source;
  final Int64List sourcePts;
  final Int32List frameIdentities;
  final List<VideoNormalizationSpan> spans;
  final Set<int> formatChangeSlots;
  final bool hasHdr;
  final bool needsFullDecode;
  final VideoRate sourceRate, outputRate;
  final bool exactCfr, quantizedCfr;
  final VideoSourceTime finalDurationTicks;

  int get frameCount => frameIdentities.length;
}

VideoSourceTime _durationInTicks(
  SourceDescriptor source,
  int units,
  int perSecond,
) => VideoSourceTime(
  BigInt.from(units) * BigInt.from(source.timeBaseDenominator),
  BigInt.from(perSecond) * BigInt.from(source.timeBaseNumerator),
);

const _commonRates = [
  VideoRate._(24, 1),
  VideoRate._(25, 1),
  VideoRate._(30, 1),
  VideoRate._(50, 1),
  VideoRate._(60, 1),
  VideoRate._(24000, 1001),
  VideoRate._(30000, 1001),
  VideoRate._(60000, 1001),
];

typedef _DecodedCadence = ({
  VideoRate rate,
  VideoSourceTime lastDuration,
  bool exact,
  bool quantized,
});

_DecodedCadence _decodedCadence(
  SourceDescriptor source,
  Int64List starts,
  int lastDuration,
  VideoRate? guessedRate,
) {
  final firstInterval = starts.length > 1 ? starts[1] : lastDuration;
  var exact =
      firstInterval > 0 && (lastDuration <= 0 || lastDuration == firstInterval);
  for (var i = 1; exact && i < starts.length; i++) {
    exact = starts[i] - starts[i - 1] == firstInterval;
  }
  if (exact) {
    final den =
        BigInt.from(firstInterval) * BigInt.from(source.timeBaseNumerator);
    final num = BigInt.from(source.timeBaseDenominator);
    final gcd = num.gcd(den);
    if (den ~/ gcd <= BigInt.from(0x7fffffff)) {
      return (
        rate: VideoRate((num ~/ gcd).toInt(), (den ~/ gcd).toInt()),
        lastDuration: VideoSourceTime.ticks(firstInterval),
        exact: true,
        quantized: false,
      );
    }
  }
  final intervals = <int>[
    for (var i = 1; i < starts.length; i++)
      if (starts[i] > starts[i - 1]) starts[i] - starts[i - 1],
  ];
  intervals.sort();
  final double median;
  if (intervals.isEmpty) {
    median = lastDuration.toDouble();
  } else {
    final middle = intervals.length ~/ 2;
    median = intervals.length.isOdd
        ? intervals[middle].toDouble()
        : intervals[middle - 1] / 2 + intervals[middle] / 2;
  }
  if (median <= 0) {
    throw const PreparedVideoInvalid(
      'Missing final frame duration',
      VideoEnhancementInputIssue.timing,
    );
  }
  final observedFps =
      source.timeBaseDenominator / source.timeBaseNumerator / median;
  final roundedRate = VideoRate(observedFps.round().clamp(1, 60), 1);

  if (starts.length >= 3 && intervals.length == starts.length - 1) {
    final candidates = [?guessedRate, ..._commonRates, roundedRate];
    VideoRate? best;
    VideoSourceTime? bestPeriod;
    BigInt? bestErrorNumerator, bestErrorDenominator;
    for (final rate in candidates) {
      final period = _durationInTicks(source, rate.denominator, rate.numerator);
      final numerator = period.numerator;
      final denominator = period.denominator;
      var maximum = BigInt.zero;
      for (var i = 1; i < starts.length; i++) {
        final error =
            (BigInt.from(starts[i]) * denominator - BigInt.from(i) * numerator)
                .abs();
        if (error > maximum) maximum = error;
        if (maximum > denominator) break;
      }
      if (maximum > denominator) continue;
      if (lastDuration > 0) {
        final endError =
            ((BigInt.from(starts.last) + BigInt.from(lastDuration)) *
                        denominator -
                    BigInt.from(starts.length) * numerator)
                .abs();
        if (endError > denominator) continue;
        if (endError > maximum) maximum = endError;
      }
      if (bestErrorNumerator == null ||
          maximum * bestErrorDenominator! < bestErrorNumerator * denominator) {
        best = rate;
        bestPeriod = period;
        bestErrorNumerator = maximum;
        bestErrorDenominator = denominator;
      }
    }
    if (best != null) {
      final tail = lastDuration > 0
          ? VideoSourceTime.ticks(lastDuration)
          : bestPeriod!.scaled(starts.length, 1) -
                VideoSourceTime.ticks(starts.last);
      if (tail.numerator > BigInt.zero) {
        return (rate: best, lastDuration: tail, exact: false, quantized: true);
      }
    }
  }
  if (lastDuration <= 0) {
    throw const PreparedVideoInvalid(
      'Missing final frame duration for VFR video',
      VideoEnhancementInputIssue.timing,
    );
  }
  var closest = roundedRate;
  var distance = double.infinity;
  for (final candidate in _commonRates) {
    final difference =
        (candidate.numerator / candidate.denominator - observedFps).abs();
    if (difference < distance && difference <= observedFps * 0.01) {
      distance = difference;
      closest = candidate;
    }
  }
  return (
    rate: closest,
    lastDuration: VideoSourceTime.ticks(lastDuration),
    exact: false,
    quantized: false,
  );
}

final class VideoEnhancementTimeline {
  VideoEnhancementTimeline.fromPlan(
    NormalizationPlan plan, {
    required this.speed,
    this.ambiguousAudio = false,
  }) : normalizationPlan = plan,
       videoStreamIndex = plan.source.video.index,
       audioStreamIndex = plan.source.audio?.index,
       audioChannels = plan.source.audioChannels,
       firstPts = plan.source.firstDisplayedPts,
       timeBaseNumerator = plan.source.timeBaseNumerator,
       timeBaseDenominator = plan.source.timeBaseDenominator,
       frameDurationTicks = plan.finalDurationTicks.round(),
       sourceFrameCount = plan.sourcePts.length,
       sourceRate = plan.sourceRate {
    outputRate = plan.outputRate;
    ranges = List.unmodifiable([
      for (final span in plan.spans)
        if (span.slotStart < span.slotEnd)
          (
            start: plan.frameIdentities[span.slotStart],
            end: plan.frameIdentities[span.slotEnd - 1] + 1,
          ),
    ]);
  }

  VideoEnhancementTimeline({
    required this.videoStreamIndex,
    required this.audioStreamIndex,
    required this.audioChannels,
    required this.ambiguousAudio,
    required this.firstPts,
    required this.timeBaseNumerator,
    required this.timeBaseDenominator,
    required this.frameDurationTicks,
    required this.sourceFrameCount,
    required double speedFactor,
    List<({int startMs, int endMs})>? keepRanges,
    int? retainedSecondsCap,
  }) : normalizationPlan = null,
       sourceRate = VideoRate(
         timeBaseDenominator,
         frameDurationTicks * timeBaseNumerator,
       ),
       speed = VideoRate.speed(speedFactor) {
    outputRate = VideoRate(
      sourceRate.numerator * speed.numerator,
      sourceRate.denominator * speed.denominator,
    );
    final source = keepRanges == null
        ? [(start: 0, end: sourceFrameCount)]
        : keepRanges.map(
            (range) => (
              start: _frameBoundary(range.startMs),
              end: _frameBoundary(range.endMs),
            ),
          );
    var remaining = retainedSecondsCap == null
        ? sourceFrameCount
        : retainedSecondsCap * sourceRate.numerator ~/ sourceRate.denominator;
    final retained = <VideoFrameRange>[];
    for (final range in source) {
      if (remaining == 0) break;
      if (range.start >= range.end) continue;
      final previous = retained.lastOrNull;
      final start = previous == null || previous.end < range.start
          ? range.start
          : previous.end;
      if (start >= range.end) continue;
      final end = range.end.clamp(start, start + remaining);
      remaining -= end - start;
      if (previous != null && start == previous.end) {
        retained[retained.length - 1] = (start: previous.start, end: end);
      } else {
        retained.add((start: start, end: end));
      }
    }
    if (retained.isEmpty) {
      throw const PreparedVideoInvalid('No retained video frames');
    }
    ranges = List.unmodifiable(retained);
  }

  final int videoStreamIndex, firstPts, timeBaseNumerator, timeBaseDenominator;
  final int? audioStreamIndex, audioChannels;
  final bool ambiguousAudio;
  final int frameDurationTicks, sourceFrameCount;
  final VideoRate sourceRate, speed;
  final NormalizationPlan? normalizationPlan;
  SourceDescriptor? get sourceDescriptor => normalizationPlan?.source;
  late final List<VideoFrameRange> ranges;
  late final VideoRate outputRate;
  late final int retainedFrameCount =
      normalizationPlan?.frameCount ??
      ranges.fold(0, (total, range) => total + range.end - range.start);
  int get outputSampleCount => _roundedSamples(retainedFrameCount, outputRate);
  int get outputDurationMs =>
      (retainedFrameCount * outputRate.denominator * 1000 +
          outputRate.numerator ~/ 2) ~/
      outputRate.numerator;

  int samplesAtFrame(int index) => _roundedSamples(index, sourceRate);

  static int _roundedSamples(int frames, VideoRate rate) =>
      (frames * rate.denominator * 48000 + rate.numerator ~/ 2) ~/
      rate.numerator;

  /// Retain frame starts in [start, end), so both boundaries round up.
  int _frameBoundary(int milliseconds) {
    final divisor = 1000 * sourceRate.denominator;
    return ((milliseconds * sourceRate.numerator + divisor - 1) ~/ divisor)
        .clamp(0, sourceFrameCount);
  }
}
