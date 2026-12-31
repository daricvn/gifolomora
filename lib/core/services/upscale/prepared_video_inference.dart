import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../ffmpeg/video_frame_probe.dart';
import '../ffmpeg/video_frame_writer.dart';
import 'video_enhancement_pipeline.dart';
import 'video_execution_policy.dart';
import 'video_enhancement_eligibility.dart';
import 'video_enhancement_timeline.dart';
import 'video_model_runner.dart';

export 'video_enhancement_timeline.dart'
    show PreparedVideoInvalid, VideoEnhancementInputIssue;

const maxVideoEnhancementSeconds = VideoEnhancementTier.maxDurationMs ~/ 1000;

/// Crop in decoded source coordinates, then rotate clockwise.
final class VideoEnhancementGeometry {
  const VideoEnhancementGeometry({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.turns,
  });

  factory VideoEnhancementGeometry.fromSource(
    SourceDescriptor source, {
    required double left,
    required double top,
    required double width,
    required double height,
    required int turns,
  }) {
    if (!left.isFinite ||
        !top.isFinite ||
        !width.isFinite ||
        !height.isFinite) {
      throw const PreparedVideoInvalid('Invalid crop');
    }
    final cropWidth = (width * source.displayWidth).round();
    final cropHeight = (height * source.displayHeight).round();
    if (cropWidth <= 0 ||
        cropWidth > source.displayWidth ||
        cropHeight <= 0 ||
        cropHeight > source.displayHeight) {
      throw const PreparedVideoInvalid('Invalid crop');
    }
    return VideoEnhancementGeometry(
      x: (left * source.displayWidth).round().clamp(
        0,
        source.displayWidth - cropWidth,
      ),
      y: (top * source.displayHeight).round().clamp(
        0,
        source.displayHeight - cropHeight,
      ),
      width: cropWidth,
      height: cropHeight,
      turns: turns,
    );
  }

  final int x, y, width, height, turns;
  int get outputWidth => turns.isOdd ? height : width;
  int get outputHeight => turns.isOdd ? width : height;

  Uint8List apply(Uint8List rgb, int sourceWidth, int sourceHeight) {
    if (x == 0 &&
        y == 0 &&
        width == sourceWidth &&
        height == sourceHeight &&
        turns == 0) {
      return rgb;
    }
    final output = Uint8List(width * height * 3);
    for (var row = 0; row < outputHeight; row++) {
      for (var col = 0; col < outputWidth; col++) {
        final (sx, sy) = switch (turns) {
          1 => (row, height - 1 - col),
          2 => (width - 1 - col, height - 1 - row),
          3 => (width - 1 - row, col),
          _ => (col, row),
        };
        final from = ((y + sy) * sourceWidth + x + sx) * 3;
        output.setRange(
          (row * outputWidth + col) * 3,
          (row * outputWidth + col) * 3 + 3,
          rgb,
          from,
        );
      }
    }
    return output;
  }
}

Future<VideoEnhancementTimeline> scanVideoEnhancementTimeline({
  required String libraryPath,
  required String inputPath,
  required VideoEnhancementTier tier,
  required int width,
  required int height,
  required double speed,
  required bool Function() cancelled,
  List<({int startMs, int endMs})>? keepRanges,
  int? retainedSecondsCap,
  bool normalize = false,
  int videoStreamIndex = -1,
  int audioStreamIndex = -1,
  int? videoStreamId,
  int? audioStreamId,
}) async {
  final probe = normalize
      ? await _openNormalized(
          cancelled,
          () => VideoFrameProbe.openNormalized(
            libraryPath,
            inputPath,
            videoStreamIndex: videoStreamIndex,
            audioStreamIndex: audioStreamIndex,
            cancelled: cancelled,
          ),
        )
      : await _openTimeline(
          libraryPath,
          inputPath,
          tier,
          width,
          height,
          cancelled,
          timingOnly: true,
        );
  try {
    if (normalize &&
        ((videoStreamId != null && probe.videoStreamId != videoStreamId) ||
            (audioStreamId != null && probe.audioStreamId != audioStreamId))) {
      throw const PreparedVideoInvalid(
        'Selected preview track did not match the staged stream',
        VideoEnhancementInputIssue.tracks,
      );
    }
    // Use fixed-size chunks so a scan never grows an unbounded boxed list or
    // copies the collected timestamps at each resize.
    const chunkSize = 4096;
    const scanFrameBudget = 1000000;
    final chunks = <Int64List>[];
    final formatChanges = <int>[];
    final hdrRanges = <VideoFrameRange>[];
    int? hdrStart;
    var hasInterlacedFrames = false;
    var formatGeneration = 0;
    var count = 0;
    var lastDuration = 0;
    var firstPts = 0;
    var lastPts = 0;
    final fullSelectionLimit = keepRanges == null
        ? maxVideoEnhancementSeconds *
              probe.timeBaseDenominator ~/
              probe.timeBaseNumerator
        : null;
    while (true) {
      final frame = await _nextFrame(probe, cancelled, pixels: false);
      if (frame == null) break;
      if (count == scanFrameBudget) {
        throw const PreparedVideoInvalid(
          'Timing scan exceeds the decode work budget',
        );
      }
      if (frame.pts == -0x8000000000000000) {
        throw const PreparedVideoInvalid(
          'Missing display timestamp',
          VideoEnhancementInputIssue.timing,
        );
      }
      if (count == 0) firstPts = frame.pts;
      final fromFirst = frame.pts - firstPts;
      if (count > 0 && (frame.pts < lastPts || fromFirst < 0)) {
        throw const PreparedVideoInvalid(
          'Unordered or out-of-range display timestamps',
          VideoEnhancementInputIssue.timing,
        );
      }
      if (normalize &&
          fullSelectionLimit != null &&
          fromFirst > fullSelectionLimit) {
        // This decoded start alone proves that the displayed selection exceeds
        // the duration limit, regardless of the final frame's duration.
        throw const PreparedVideoInvalid(
          'Retained video exceeds ten minutes',
          VideoEnhancementInputIssue.duration,
        );
      }
      if (!normalize &&
          (frame.duration <= 0 ||
              (count > 0 &&
                  (frame.duration != lastDuration ||
                      BigInt.from(frame.pts) - BigInt.from(firstPts) !=
                          BigInt.from(count) * BigInt.from(lastDuration))))) {
        throw const PreparedVideoInvalid(
          'Irregular frame timing',
          VideoEnhancementInputIssue.timing,
        );
      }
      if (!normalize &&
          count >=
              maxVideoEnhancementSeconds *
                  probe.timeBaseDenominator ~/
                  probe.timeBaseNumerator ~/
                  frame.duration) {
        throw const PreparedVideoInvalid(
          'Video exceeds the duration limit',
          VideoEnhancementInputIssue.duration,
        );
      }
      if (count % chunkSize == 0) chunks.add(Int64List(chunkSize));
      chunks.last[count % chunkSize] = frame.pts;
      if (count != 0 && frame.formatGeneration != formatGeneration) {
        formatChanges.add(count);
      }
      formatGeneration = frame.formatGeneration;
      hasInterlacedFrames = hasInterlacedFrames || frame.interlaced;
      if (frame.hdr) {
        hdrStart ??= count;
      } else if (hdrStart != null) {
        hdrRanges.add((start: hdrStart, end: count));
        hdrStart = null;
      }
      lastPts = frame.pts;
      lastDuration = frame.duration;
      count++;
    }
    if (count == 0) throw const PreparedVideoInvalid('Empty video');
    if (hdrStart != null) hdrRanges.add((start: hdrStart, end: count));
    final pts = Int64List(count);
    for (var i = 0; i < chunks.length; i++) {
      final start = i * chunkSize;
      pts.setRange(start, (start + chunkSize).clamp(0, count), chunks[i]);
    }
    final source = SourceDescriptor(
      video: (
        index: probe.videoStreamIndex,
        id: normalize ? probe.videoStreamId : probe.videoStreamIndex,
      ),
      audio: probe.audioStreamIndex < 0
          ? null
          : (
              index: probe.audioStreamIndex,
              id: normalize ? probe.audioStreamId : probe.audioStreamIndex,
            ),
      audioChannels: probe.audioChannels == 0 ? null : probe.audioChannels,
      audioTrackCount: normalize
          ? probe.audioCount
          : (probe.audioStreamIndex < 0 ? 0 : 1),
      playbackZeroUs: normalize
          ? probe.playbackZeroUs
          : VideoSourceTime.ticks(pts.first)
                .scaled(
                  probe.timeBaseNumerator * 1000000,
                  probe.timeBaseDenominator,
                )
                .round(),
      firstDisplayedPts: pts.first,
      timeBaseNumerator: probe.timeBaseNumerator,
      timeBaseDenominator: probe.timeBaseDenominator,
      codedWidth: probe.width,
      codedHeight: probe.height,
      sarNumerator: normalize ? probe.sarNumerator : 1,
      sarDenominator: normalize ? probe.sarDenominator : 1,
      sourceTurns: normalize ? probe.sourceTurns : 0,
      mirrorX: normalize && probe.mirrorX,
      colorPrimaries: normalize ? probe.colorPrimaries : 0,
      colorTransfer: normalize ? probe.colorTransfer : 0,
      colorMatrix: normalize ? probe.colorMatrix : 0,
      colorRange: normalize ? probe.colorRange : 0,
      fieldOrder: normalize ? probe.fieldOrder : 0,
      bitDepth: normalize ? probe.bitDepth : 0,
    );
    final editSpeed = VideoRate.speed(speed);
    final legacyRanges = normalize
        ? null
        : VideoEnhancementTimeline(
            videoStreamIndex: source.video.index,
            audioStreamIndex: source.audio?.index,
            audioChannels: source.audioChannels,
            ambiguousAudio: probe.audioStreamIndex == -2,
            firstPts: firstPts,
            timeBaseNumerator: source.timeBaseNumerator,
            timeBaseDenominator: source.timeBaseDenominator,
            frameDurationTicks: lastDuration,
            sourceFrameCount: count,
            speedFactor: speed,
            keepRanges: keepRanges,
            retainedSecondsCap: retainedSecondsCap,
          ).ranges;
    final guessedRate =
        normalize && probe.fpsNumerator > 0 && probe.fpsDenominator > 0
        ? VideoRate(probe.fpsNumerator, probe.fpsDenominator)
        : null;
    final plan = await _buildNormalizationPlan(
      source: source,
      sourcePts: pts,
      formatChanges: formatChanges,
      hdrRanges: hdrRanges,
      hasInterlacedFrames: hasInterlacedFrames,
      lastDecodedDuration: lastDuration,
      guessedRate: guessedRate,
      speed: editSpeed,
      keepRanges: keepRanges,
      legacyRanges: legacyRanges,
      retainedSecondsCap: retainedSecondsCap,
      background: normalize && count > chunkSize,
    );
    if (cancelled()) throw const VideoInferenceCancelled();
    return VideoEnhancementTimeline.fromPlan(
      plan,
      speed: editSpeed,
      ambiguousAudio: !normalize && probe.audioStreamIndex == -2,
    );
  } finally {
    await probe.close();
  }
}

Future<NormalizationPlan> _buildNormalizationPlan({
  required SourceDescriptor source,
  required Int64List sourcePts,
  required List<int> formatChanges,
  required List<VideoFrameRange> hdrRanges,
  required bool hasInterlacedFrames,
  required int lastDecodedDuration,
  required VideoRate speed,
  required VideoRate? guessedRate,
  required List<({int startMs, int endMs})>? keepRanges,
  required List<VideoFrameRange>? legacyRanges,
  required int? retainedSecondsCap,
  required bool background,
}) async {
  // This scope holds decoded data only. The caller also owns native handles
  // and a cancellation closure, which cannot cross the isolate boundary.
  NormalizationPlan build() => NormalizationPlan.fromDecoded(
    source: source,
    sourcePts: sourcePts,
    formatChanges: formatChanges,
    hdrRanges: hdrRanges,
    hasInterlacedFrames: hasInterlacedFrames,
    lastDecodedDuration: lastDecodedDuration,
    speed: speed,
    guessedRate: guessedRate,
    keepRanges: keepRanges,
    legacyRanges: legacyRanges,
    retainedSecondsCap: retainedSecondsCap,
  );
  return background ? Isolate.run(build) : build();
}

Future<VideoFrameProbe> _openNormalized(
  bool Function() cancelled,
  Future<VideoFrameProbe> Function() open,
) async {
  if (cancelled()) throw const VideoInferenceCancelled();
  try {
    return await open();
  } on StateError catch (error) {
    if (cancelled()) throw const VideoInferenceCancelled();
    throw _probeFailure(error);
  }
}

Future<VideoFrameProbe> _openTimeline(
  String libraryPath,
  String inputPath,
  VideoEnhancementTier tier,
  int width,
  int height,
  bool Function() cancelled, {
  bool timingOnly = false,
  bool spline = false,
}) async {
  if (cancelled()) throw const VideoInferenceCancelled();
  final VideoFrameProbe probe;
  try {
    probe = await VideoFrameProbe.open(
      libraryPath,
      inputPath,
      longEdge: tier.longEdge,
      shortEdge: tier.shortEdge,
      timingOnly: timingOnly,
      spline: spline,
    );
  } on StateError catch (error) {
    if (cancelled()) throw const VideoInferenceCancelled();
    throw _probeFailure(error);
  }
  if (probe.width != width ||
      probe.height != height ||
      !tier.acceptsDimensions(width, height) ||
      probe.timeBaseNumerator <= 0 ||
      probe.timeBaseDenominator <= 0) {
    await probe.close();
    throw const PreparedVideoInvalid('Invalid dimensions or time base');
  }
  return probe;
}

PreparedVideoInvalid _probeFailure(StateError error) {
  final issue = switch (error is VideoFrameProbeError ? error.code : null) {
    -20001 => VideoEnhancementInputIssue.container,
    -20002 => VideoEnhancementInputIssue.codec,
    -20003 => VideoEnhancementInputIssue.pixelAspect,
    -20004 => VideoEnhancementInputIssue.format,
    -20005 => VideoEnhancementInputIssue.tracks,
    _ => VideoEnhancementInputIssue.read,
  };
  return PreparedVideoInvalid(error.message, issue);
}

Future<VideoProbeFrame?> _nextFrame(
  VideoFrameProbe probe,
  bool Function() cancelled, {
  required bool pixels,
}) async {
  if (cancelled()) throw const VideoInferenceCancelled();
  try {
    final frame = await probe.next(skipPixels: !pixels, cancelled: cancelled);
    if (cancelled()) throw const VideoInferenceCancelled();
    return frame;
  } on StateError catch (error) {
    if (cancelled()) throw const VideoInferenceCancelled();
    throw _probeFailure(error);
  }
}

/// Sends every frozen cadence slot to the model, sharing RGB across holds.
Future<void> produceVideoEnhancement({
  required String libraryPath,
  required String inputPath,
  required String modelPath,
  required String scratchPath,
  required VideoEnhancementTier tier,
  required VideoModelDevice device,
  required int width,
  required int height,
  required int outputWidth,
  required int outputHeight,
  required VideoEnhancementGeometry geometry,
  required VideoEnhancementTimeline timeline,
  required bool spline,
  required bool Function() cancelled,
  required Future<void> Function(Uint8List) writeFrame,
  void Function(double frames)? onProgress,
  void Function(Uint8List)? onPreEncodeRgb,
  bool usePacked = true,
  VideoExecutionPolicy? executionPolicy,
  void Function(int?)? onPeakCommit,
  bool normalize = false,
  int? modelWidth,
  int? modelHeight,
}) async {
  final plan = timeline.normalizationPlan;
  if (plan == null) {
    throw const PreparedVideoInvalid('Missing decoded timing plan');
  }
  final sourceWidth = normalize ? plan.source.displayWidth : width;
  final sourceHeight = normalize ? plan.source.displayHeight : height;
  if (geometry.x < 0 ||
      geometry.y < 0 ||
      geometry.width <= 0 ||
      geometry.height <= 0 ||
      geometry.x + geometry.width > sourceWidth ||
      geometry.y + geometry.height > sourceHeight ||
      geometry.turns < 0 ||
      geometry.turns > 3) {
    throw const PreparedVideoInvalid('Invalid crop or rotation');
  }
  final fitted = tier.fit(geometry.outputWidth, geometry.outputHeight);
  final rasterWidth = normalize
      ? modelWidth ?? fitted.width
      : geometry.outputWidth;
  final rasterHeight = normalize
      ? modelHeight ?? fitted.height
      : geometry.outputHeight;
  if (!tier.acceptsDimensions(rasterWidth, rasterHeight)) {
    throw const PreparedVideoInvalid('Invalid model raster');
  }
  Future<VideoFrameProbe> openReplay() async {
    final probe = normalize
        ? await _openNormalized(
            cancelled,
            () => VideoFrameProbe.openNormalized(
              libraryPath,
              inputPath,
              videoStreamIndex: timeline.videoStreamIndex,
              audioStreamIndex: timeline.audioStreamIndex ?? -2,
              cropX: geometry.x,
              cropY: geometry.y,
              cropWidth: geometry.width,
              cropHeight: geometry.height,
              outputWidth: rasterWidth,
              outputHeight: rasterHeight,
              manualTurns: geometry.turns,
              spline: spline,
              forceFullDecode: plan.needsFullDecode,
              cancelled: cancelled,
            ),
          )
        : await _openTimeline(
            libraryPath,
            inputPath,
            tier,
            width,
            height,
            cancelled,
            spline: spline,
          );
    if (probe.timeBaseNumerator != timeline.timeBaseNumerator ||
        probe.timeBaseDenominator != timeline.timeBaseDenominator ||
        probe.videoStreamIndex != timeline.videoStreamIndex ||
        (normalize &&
            (probe.videoStreamId != plan.source.video.id ||
                probe.audioStreamId !=
                    (plan.source.audio?.id ?? probe.audioStreamId) ||
                probe.outputWidth != rasterWidth ||
                probe.outputHeight != rasterHeight)) ||
        probe.audioStreamIndex !=
            (timeline.ambiguousAudio ? -2 : timeline.audioStreamIndex ?? -1) ||
        probe.audioChannels != (timeline.audioChannels ?? 0)) {
      await probe.close();
      throw const PreparedVideoInvalid('Source metadata changed');
    }
    return probe;
  }

  final replay = _NormalizationReplay(
    await openReplay(),
    openReplay,
    plan.sourcePts,
    cancelled,
    normalize,
  );
  try {
    final intervals = [
      for (final span in plan.spans)
        if (span.slotStart < span.slotEnd)
          _RetainedSource(replay, plan, span, geometry, normalize, spline),
    ];
    var written = 0;
    var activeWorkers = 1;
    VideoGpuMemory? gpuMemory;
    final sink = _StreamSink(
      library: libraryPath,
      inputWidth: rasterWidth * 4,
      inputHeight: rasterHeight * 4,
      width: outputWidth,
      height: outputHeight,
      spline: spline,
      canParallel: () =>
          executionPolicy?.canContinue(
            workers: activeWorkers,
            lookahead: true,
            gpuMemory: gpuMemory,
          ) ??
          false,
      cancelled: cancelled,
      writeFrame: (frame, rgb) async {
        if (frame.pts != written || frame.duration != 1) {
          throw StateError('Unexpected enhanced frame index');
        }
        if (cancelled()) throw const VideoInferenceCancelled();
        onPreEncodeRgb?.call(rgb);
        await writeFrame(rgb);
        written++;
        onProgress?.call(written.toDouble());
      },
    );
    await enhanceVideoIntervals(
      width: rasterWidth,
      height: rasterHeight,
      intervals: intervals,
      sink: sink,
      openSession: () => openVideoWindowSession(
        modelPath,
        device,
        tier: tier,
        cancelled: cancelled,
        intraOpThreads: executionPolicy?.intraOpThreads ?? 0,
        processMemoryLimit: executionPolicy?.processMemoryLimit,
        usePacked: usePacked,
        onPeakCommit: onPeakCommit,
      ),
      cancelled: cancelled,
      tileScratch: File(scratchPath),
      executionPolicy: executionPolicy,
      onTileProgress: onProgress,
      onWindowReady: (workers, memory) {
        activeWorkers = workers;
        gpuMemory = memory;
      },
    );
    if (written != timeline.retainedFrameCount) {
      throw const PreparedVideoInvalid('Unexpected enhanced frame count');
    }
  } finally {
    await replay.probe.close();
  }
}

final class _NormalizationReplay {
  _NormalizationReplay(
    this.probe,
    this.open,
    this.sourcePts,
    this.cancelled,
    this.canSeek,
  );

  VideoFrameProbe probe;
  final Future<VideoFrameProbe> Function() open;
  final Int64List sourcePts;
  final bool Function() cancelled;
  final bool canSeek;
  int nextIndex = 0;
  int reads = 0;
  int? cachedIndex;
  Uint8List? cached;
  bool seekDisabled = false;

  Future<VideoProbeFrame?> _read({required bool pixels}) {
    if (++reads > 2 * sourcePts.length + 18000) {
      throw const PreparedVideoInvalid('Replay exceeds the decode work budget');
    }
    return _nextFrame(probe, cancelled, pixels: pixels);
  }

  Future<Uint8List> rgbAt(int index) async {
    if (index == cachedIndex) return cached!;
    if (canSeek && !seekDisabled && index - nextIndex > 240) {
      final preroll = index - 120;
      // A repeated PTS has no independently verifiable seek identity.
      final anchor = sourcePts[preroll];
      if (anchor != sourcePts[preroll - 1] &&
          anchor != sourcePts[preroll + 1]) {
        try {
          await probe.seek(anchor, cancelled: cancelled);
          final frame = await _read(pixels: false);
          if (frame != null) {
            final located = _findPts(frame.pts);
            if (located >= nextIndex &&
                located <= preroll &&
                (located == 0 || sourcePts[located - 1] != frame.pts) &&
                (located + 1 == sourcePts.length ||
                    sourcePts[located + 1] != frame.pts)) {
              nextIndex = located + 1;
            } else {
              throw const _UnverifiedSeek();
            }
          } else {
            throw const _UnverifiedSeek();
          }
          return await _readThrough(index, retryAnchor: true);
        } on _UnverifiedSeek {
          await _restartSequentially();
        } on StateError {
          if (cancelled()) throw const VideoInferenceCancelled();
          await _restartSequentially();
        }
      }
    }
    return _readThrough(index);
  }

  Future<void> _restartSequentially() async {
    seekDisabled = true;
    await probe.close();
    probe = await open();
    nextIndex = 0;
  }

  int _findPts(int pts) {
    var first = 0;
    var last = sourcePts.length;
    while (first < last) {
      final middle = (first + last) ~/ 2;
      if (sourcePts[middle] < pts) {
        first = middle + 1;
      } else {
        last = middle;
      }
    }
    return first < sourcePts.length && sourcePts[first] == pts ? first : -1;
  }

  Future<Uint8List> _readThrough(int target, {bool retryAnchor = false}) async {
    if (target < nextIndex) {
      throw const PreparedVideoInvalid('Unordered frame identity');
    }
    while (nextIndex <= target) {
      final selected = nextIndex == target;
      final frame = await _read(pixels: selected);
      if (frame == null || frame.pts != sourcePts[nextIndex]) {
        if (retryAnchor) throw const _UnverifiedSeek();
        throw const PreparedVideoInvalid(
          'Source display timestamps changed during replay',
        );
      }
      nextIndex++;
      if (selected) {
        cachedIndex = target;
        return cached = frame.rgb;
      }
    }
    throw const PreparedVideoInvalid('Missing selected frame');
  }
}

final class _UnverifiedSeek implements Exception {
  const _UnverifiedSeek();
}

final class _RetainedSource implements VideoIntervalSource {
  _RetainedSource(
    this.replay,
    this.plan,
    this.span,
    this.geometry,
    this.normalized,
    this.spline,
  ) : slot = span.slotStart;

  final _NormalizationReplay replay;
  final NormalizationPlan plan;
  final VideoNormalizationSpan span;
  final VideoEnhancementGeometry geometry;
  final bool normalized, spline;
  int slot;
  int? previousIdentity;
  Uint8List? previousRgb;

  @override
  Future<TimestampedVideoFrame?> read() async {
    if (slot == span.slotEnd) return null;
    final identity = plan.frameIdentities[slot];
    if (previousIdentity != identity) {
      final rgb = await replay.rgbAt(identity);
      previousRgb = normalized
          ? (spline
                ? await _sharpenNormalizedFrame(
                    rgb,
                    replay.probe.outputWidth,
                    replay.probe.outputHeight,
                  )
                : rgb)
          : await _transformFrame(
              rgb,
              geometry,
              replay.probe.width,
              replay.probe.height,
              spline,
            );
      previousIdentity = identity;
    }
    return TimestampedVideoFrame(
      rgb: previousRgb!,
      pts: slot,
      duration: 1,
      startsWindow: plan.formatChangeSlots.contains(slot++),
    );
  }

  @override
  Future<void> close() async {}
}

Future<Uint8List> _sharpenNormalizedFrame(
  Uint8List rgb,
  int width,
  int height,
) => Isolate.run(() => _sharpenLuma(rgb, width, height));

Future<Uint8List> _transformFrame(
  Uint8List rgb,
  VideoEnhancementGeometry geometry,
  int width,
  int height,
  bool spline,
) {
  if (!spline &&
      geometry.x == 0 &&
      geometry.y == 0 &&
      geometry.width == width &&
      geometry.height == height &&
      geometry.turns == 0) {
    return Future.value(rgb);
  }
  return Isolate.run(() {
    final cropped = geometry.apply(rgb, width, height);
    return spline
        ? _sharpenLuma(cropped, geometry.outputWidth, geometry.outputHeight)
        : cropped;
  });
}

Uint8List _sharpenLuma(Uint8List rgb, int width, int height) {
  const kernel = [1, 4, 6, 4, 1];
  final luma = Uint8List(width * height);
  final horizontal = Uint16List(luma.length);
  for (var i = 0; i < luma.length; i++) {
    final k = i * 3;
    luma[i] = (77 * rgb[k] + 150 * rgb[k + 1] + 29 * rgb[k + 2] + 128) >> 8;
  }
  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      for (var k = 0; k < 5; k++) {
        horizontal[row + x] +=
            kernel[k] * luma[row + (x + k - 2).clamp(0, width - 1)];
      }
    }
  }
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var blurred = 0;
      for (var k = 0; k < 5; k++) {
        blurred +=
            kernel[k] *
            horizontal[(y + k - 2).clamp(0, height - 1) * width + x];
      }
      final pixel = y * width + x;
      final delta = ((luma[pixel] * 256 - blurred) / 1024).round();
      for (var channel = pixel * 3; channel < pixel * 3 + 3; channel++) {
        rgb[channel] = (rgb[channel] + delta).clamp(0, 255);
      }
    }
  }
  return rgb;
}

final class _StreamSink implements VideoEnhancementSink {
  _StreamSink({
    required this.library,
    required this.inputWidth,
    required this.inputHeight,
    required this.width,
    required this.height,
    required this.spline,
    required this.canParallel,
    required this.cancelled,
    required this.writeFrame,
  });
  final String library;
  final int inputWidth, inputHeight, width, height;
  final bool spline;
  final bool Function() canParallel;
  final bool Function() cancelled;
  final Future<void> Function(TimestampedVideoFrame, Uint8List) writeFrame;
  final _workers = <VideoFrameResampler>[];
  final _pending =
      <
        ({
          TimestampedVideoFrame frame,
          int worker,
          Future<({Uint8List? rgb, Object? error, StackTrace? stack})> result,
        })
      >[];
  bool _failed = false;

  @override
  Future<void> write(TimestampedVideoFrame frame) async {
    if (_failed || cancelled()) throw const VideoInferenceCancelled();
    final limit = canParallel() ? 2 : 1;
    if (limit == 1 && _pending.isNotEmpty) await _drainOne();
    if (limit == 1 && _workers.length > 1) _workers.removeLast().close();
    if (_workers.length < limit) _workers.add(await VideoFrameResampler.open());
    final worker = _pending.isEmpty ? 0 : 1 - _pending.first.worker;
    final result = _workers[worker]
        .resample(
          library,
          frame.rgb,
          inputWidth: inputWidth,
          inputHeight: inputHeight,
          width: width,
          height: height,
          spline: spline,
        )
        .then(
          (rgb) => (rgb: rgb, error: null, stack: null),
          onError: (Object error, StackTrace stack) =>
              (rgb: null, error: error, stack: stack),
        );
    _pending.add((frame: frame, worker: worker, result: result));
    if (_pending.length == limit) await _drainOne();
  }

  Future<void> _drainOne() async {
    final item = _pending.removeAt(0);
    final result = await item.result;
    try {
      if (result.error != null) {
        Error.throwWithStackTrace(result.error!, result.stack!);
      }
      if (cancelled()) throw const VideoInferenceCancelled();
      await writeFrame(item.frame, result.rgb!);
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }

  @override
  Future<void> finish({required bool success}) async {
    try {
      if (success && !_failed) {
        while (_pending.isNotEmpty) {
          await _drainOne();
        }
      }
    } finally {
      for (final item in _pending) {
        await item.result;
      }
      _pending.clear();
      for (final worker in _workers) {
        worker.close();
      }
    }
  }
}
