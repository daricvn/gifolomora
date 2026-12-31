import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'video_enhancement_eligibility.dart';
import 'video_execution_policy.dart';
import 'video_frame_pixels.dart';
import 'video_model_runner.dart';

/// Ticks retain the caller's timebase; the coordinator does not rescale timing.
final class TimestampedVideoFrame {
  const TimestampedVideoFrame({
    required this.rgb,
    required this.pts,
    required this.duration,
    this.startsWindow = false,
  });
  final Uint8List rgb;
  final int pts;
  final int duration;
  final bool startsWindow;
}

/// Each source yields exactly one retained interval, then returns null.
abstract interface class VideoIntervalSource {
  Future<TimestampedVideoFrame?> read();
  Future<void> close();
}

/// Finish owns output cleanup; false means output must be discarded.
abstract interface class VideoEnhancementSink {
  Future<void> write(TimestampedVideoFrame frame);
  Future<void> finish({required bool success});
}

abstract interface class VideoWindowSession {
  int get windowSize;
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  });
  Future<void> close();
}

/// Opens one backend for the complete attempt, including all intervals.
Future<VideoWindowSession> openVideoWindowSession(
  String modelPath,
  VideoModelDevice device, {
  VideoEnhancementTier tier = VideoEnhancementTier.cpu,
  bool Function()? cancelled,
  int intraOpThreads = 0,
  int? processMemoryLimit,
  bool usePacked = true,
  void Function(int?)? onPeakCommit,
}) async => _NativeWindowSession(
  await VideoModelRunner.open(
    modelPath,
    device: device,
    tier: tier,
    cancelled: cancelled,
    intraOpThreads: intraOpThreads,
    processMemoryLimit: processMemoryLimit,
    usePacked: usePacked,
    onPeakCommit: onPeakCommit,
  ),
);

final class _NativeWindowSession implements VideoWindowSession {
  _NativeWindowSession(this.runner);
  final VideoModelRunner runner;
  @override
  int get windowSize => runner.windowSize;
  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) => runner.enhanceWindow(
    width: width,
    height: height,
    frames: frames,
    cancelled: cancelled,
  );
  @override
  Future<void> close() => runner.close();
}

/// Callers own timing validation, storage budgets and backend fallback.
Future<void> enhanceVideoIntervals({
  required int width,
  required int height,
  required Iterable<VideoIntervalSource> intervals,
  required VideoEnhancementSink sink,
  required Future<VideoWindowSession> Function() openSession,
  required bool Function() cancelled,
  File? tileScratch,
  VideoExecutionPolicy? executionPolicy,
  void Function(double frames)? onTileProgress,
  void Function(int workers, VideoGpuMemory? gpuMemory)? onWindowReady,
}) async {
  final sources = intervals.toList(growable: false);
  VideoWindowSession? session;
  VideoWindowSession? extraSession;
  Future<
    ({
      List<TimestampedVideoFrame>? frames,
      List<Uint8List>? output,
      VideoWindowSession? used,
      Object? error,
      StackTrace? stack,
    })
  >?
  prefetched;
  var completed = false;
  var writtenFrames = 0;
  Object? prefetchFailure;
  StackTrace? prefetchFailureStack;
  var stopping = false;
  bool shouldStop() => cancelled() || stopping || prefetchFailure != null;
  void checkCancellation() {
    if (cancelled() || stopping) throw const VideoInferenceCancelled();
    if (prefetchFailure != null) {
      Error.throwWithStackTrace(prefetchFailure!, prefetchFailureStack!);
    }
  }

  Future<VideoWindowSession?> keepExtraSession() async {
    final extra = extraSession;
    if (extra == null ||
        (executionPolicy?.canContinue(workers: 2, lookahead: false) ?? false)) {
      return extra;
    }
    extraSession = null;
    await extra.close();
    checkCancellation();
    return null;
  }

  try {
    if (width <= 0 || height <= 0) throw ArgumentError('Invalid dimensions');
    checkCancellation();
    session = await openSession();
    checkCancellation();
    if (executionPolicy != null &&
        executionPolicy.sessions > 1 &&
        executionPolicy.canContinue(workers: 2, lookahead: false)) {
      final extra = await openSession();
      extraSession = extra;
      checkCancellation();
      if (extra.windowSize != session.windowSize) {
        throw StateError('Mismatched video window size');
      }
    }
    final tiled =
        tileScratch != null &&
        (width > 320 || height > 320 || width * height > 57600);
    Future<List<Uint8List>> inferWindow(
      VideoWindowSession worker,
      List<TimestampedVideoFrame> frames,
    ) async {
      checkCancellation();
      final runner = worker is _NativeWindowSession ? worker.runner : null;
      if (runner is PackedVideoModelRunner) {
        return runner.enhancePackedWindow(
          width: width,
          height: height,
          coreX: 0,
          coreY: 0,
          coreWidth: width,
          coreHeight: height,
          frames: [for (final frame in frames) frame.rgb],
          cancelled: shouldStop,
        );
      }
      final output = await worker.enhanceWindow(
        width: width,
        height: height,
        frames: [
          for (final frame in frames)
            videoRgbToPlanar(frame.rgb, width, height),
        ],
        cancelled: shouldStop,
      );
      return [
        for (final plane in output)
          videoPlanarToRgb(plane, width * 4, height * 4),
      ];
    }

    void notifyWindowReady() {
      final runner = session is _NativeWindowSession ? session.runner : null;
      onWindowReady?.call(
        extraSession == null ? 1 : 2,
        runner is PackedVideoModelRunner ? runner.gpuMemory : null,
      );
    }

    for (final source in sources) {
      var end = false;
      TimestampedVideoFrame? pending;
      Future<List<TimestampedVideoFrame>> readWindow() async {
        final frames = <TimestampedVideoFrame>[];
        while (!end && frames.length < session!.windowSize) {
          checkCancellation();
          final frame = pending ?? await source.read();
          pending = null;
          checkCancellation();
          if (frame == null) {
            end = true;
            break;
          }
          if (frame.startsWindow && frames.isNotEmpty) {
            pending = frame;
            break;
          }
          frames.add(frame);
        }
        return frames;
      }

      while (true) {
        final ready = prefetched;
        List<TimestampedVideoFrame> frames;
        List<Uint8List>? preparedOutput;
        VideoWindowSession? used;
        if (ready == null) {
          frames = await readWindow();
        } else {
          final result = await ready;
          prefetched = null;
          if (result.error != null) {
            Error.throwWithStackTrace(result.error!, result.stack!);
          }
          frames = result.frames!;
          preparedOutput = result.output;
          used = result.used;
        }
        if (frames.isEmpty) break;
        final currentRunner = session is _NativeWindowSession
            ? session.runner
            : null;
        if (extraSession != null && await keepExtraSession() == null) {
          used = null;
        }
        if (!end &&
            executionPolicy != null &&
            executionPolicy.lookahead &&
            executionPolicy.canContinue(
              workers: extraSession == null ? 1 : 2,
              lookahead: true,
              gpuMemory: currentRunner is PackedVideoModelRunner
                  ? currentRunner.gpuMemory
                  : null,
            )) {
          final idle = extraSession == null
              ? null
              : (identical(used, extraSession) ? session : extraSession);
          prefetched = (() async {
            try {
              final next = await readWindow();
              checkCancellation();
              if (!tiled &&
                  idle != null &&
                  next.isNotEmpty &&
                  executionPolicy.canContinue(
                    workers: 2,
                    lookahead: true,
                    gpuMemory: currentRunner is PackedVideoModelRunner
                        ? currentRunner.gpuMemory
                        : null,
                  )) {
                final output = await inferWindow(idle, next);
                checkCancellation();
                return (
                  frames: next,
                  output: output,
                  used: idle,
                  error: null,
                  stack: null,
                );
              }
              return (
                frames: next,
                output: null,
                used: null,
                error: null,
                stack: null,
              );
            } catch (error, stack) {
              prefetchFailure ??= error;
              prefetchFailureStack ??= stack;
              return (
                frames: null,
                output: null,
                used: null,
                error: error,
                stack: stack,
              );
            }
          })();
        }
        if (tiled) {
          await _enhanceTiledWindow(
            session,
            extraSession == null ? null : keepExtraSession,
            frames,
            width,
            height,
            sink,
            tileScratch,
            shouldStop,
            checkCancellation,
            notifyWindowReady,
            (frames) => onTileProgress?.call(writtenFrames + frames),
          );
          writtenFrames += frames.length;
          continue;
        }
        final output = preparedOutput ?? await inferWindow(session, frames);
        checkCancellation();
        if (output.length != frames.length) {
          throw StateError('Invalid video output count');
        }
        for (var i = 0; i < frames.length; i++) {
          if (output[i].length != width * height * 16 * 3) {
            throw StateError('Invalid video output size');
          }
          checkCancellation();
          notifyWindowReady();
          await sink.write(
            TimestampedVideoFrame(
              rgb: output[i],
              pts: frames[i].pts,
              duration: frames[i].duration,
            ),
          );
          checkCancellation();
        }
        writtenFrames += frames.length;
      }
    }
    checkCancellation();
    completed = true;
  } catch (error) {
    stopping = true;
    if (error is VideoInferenceCancelled &&
        !cancelled() &&
        prefetchFailure != null) {
      Error.throwWithStackTrace(prefetchFailure!, prefetchFailureStack!);
    }
    rethrow;
  } finally {
    // The replay reader must settle before sources or its probe are closed.
    await prefetched;
    try {
      try {
        await extraSession?.close();
      } finally {
        if (session != null) await session.close();
      }
      if (completed) checkCancellation();
    } catch (_) {
      completed = false;
      rethrow;
    } finally {
      try {
        Object? cleanupError;
        StackTrace? cleanupStack;
        for (final source in sources) {
          try {
            await source.close();
          } catch (error, stack) {
            completed = false;
            cleanupError ??= error;
            cleanupStack ??= stack;
          }
        }
        if (cleanupError != null) {
          Error.throwWithStackTrace(cleanupError, cleanupStack!);
        }
      } finally {
        await sink.finish(success: completed);
      }
    }
  }
}

/// Fixed core and clipped context geometry used by the reference pipeline.
final class VideoTileDescriptor {
  const VideoTileDescriptor(
    this.x,
    this.y,
    this.endX,
    this.endY,
    this.left,
    this.top,
    this.right,
    this.bottom,
  );
  final int x, y, endX, endY, left, top, right, bottom;
  int get width => right - left;
  int get height => bottom - top;
}

List<List<VideoTileDescriptor>> videoTileBands(int width, int height) {
  const core = 128, context = 32;
  return [
    for (var y = 0; y < height; y += core)
      [
        for (var x = 0; x < width; x += core)
          VideoTileDescriptor(
            x,
            y,
            math.min(x + core, width),
            math.min(y + core, height),
            math.max(0, x - context),
            math.max(0, y - context),
            math.min(width, x + core + context),
            math.min(height, y + core + context),
          ),
      ],
  ];
}

/// Infer overlapping tiles and keep their center pixels. Only one row of
/// output tiles stays in memory. The scratch file holds the assembled frames
/// for this window and is discarded before the next window starts.
Future<void> _enhanceTiledWindow(
  VideoWindowSession session,
  Future<VideoWindowSession?> Function()? keepExtraSession,
  List<TimestampedVideoFrame> frames,
  int width,
  int height,
  VideoEnhancementSink sink,
  File scratch,
  bool Function() cancelled,
  void Function() checkCancellation,
  void Function() notifyWindowReady,
  void Function(double) onProgress,
) async {
  const scale = 4;
  final tileBands = videoTileBands(width, height);
  final rowBytes = width * scale * 3;
  final frameBytes = rowBytes * height * scale;
  final tileCount = tileBands.fold<int>(0, (sum, band) => sum + band.length);
  var tilesDone = 0;
  final file = await scratch.open(mode: FileMode.write);
  try {
    for (final band in tileBands) {
      final y = band.first.y;
      final endY = band.first.endY;
      final bandRows = (endY - y) * scale;
      final bands = List.generate(
        frames.length,
        (_) => Uint8List(bandRows * rowBytes),
      );
      for (var tileIndex = 0; tileIndex < band.length; tileIndex++) {
        checkCancellation();
        final descriptor = band[tileIndex];
        final x = descriptor.x, endX = descriptor.endX;
        final left = descriptor.left, top = descriptor.top;
        final tileWidth = descriptor.width;
        final tileHeight = descriptor.height;
        final planeSize = tileWidth * tileHeight;
        final native = session is _NativeWindowSession ? session : null;
        final packedRunner = native?.runner;
        if (packedRunner is PackedVideoModelRunner) {
          Future<List<Uint8List>> run(
            PackedVideoModelRunner runner,
            VideoTileDescriptor tile,
          ) => runner.enhancePackedWindow(
            width: tile.width,
            height: tile.height,
            coreX: tile.x - tile.left,
            coreY: tile.y - tile.top,
            coreWidth: tile.endX - tile.x,
            coreHeight: tile.endY - tile.y,
            frames: [
              for (final frame in frames)
                _tileRgb(
                  frame.rgb,
                  width,
                  tile.left,
                  tile.top,
                  tile.width,
                  tile.height,
                ),
            ],
            cancelled: cancelled,
          );
          final extra = keepExtraSession == null
              ? null
              : await keepExtraSession();
          checkCancellation();
          final other = extra is _NativeWindowSession ? extra.runner : null;
          final useExtra =
              other is PackedVideoModelRunner && tileIndex + 1 < band.length;
          final selected = [descriptor, if (useExtra) band[++tileIndex]];
          final packedResults = await Future.wait([
            run(packedRunner, descriptor),
            if (useExtra) run(other, selected.last),
          ]);
          checkCancellation();
          for (var j = 0; j < selected.length; j++) {
            final tile = selected[j], packed = packedResults[j];
            if (packed.length != frames.length) {
              throw StateError('Invalid video output count');
            }
            final packedRowBytes = (tile.endX - tile.x) * scale * 3;
            for (var i = 0; i < frames.length; i++) {
              if (packed[i].length != packedRowBytes * bandRows) {
                throw StateError('Invalid video tile size');
              }
              for (var row = 0; row < bandRows; row++) {
                final target = row * rowBytes + tile.x * scale * 3;
                bands[i].setRange(
                  target,
                  target + packedRowBytes,
                  packed[i],
                  row * packedRowBytes,
                );
              }
            }
            onProgress(frames.length * 0.9 * ++tilesDone / tileCount);
          }
          continue;
        }
        final input = [
          for (final frame in frames)
            _tileInput(frame.rgb, width, left, top, tileWidth, tileHeight),
        ];
        final tiles = await session.enhanceWindow(
          width: tileWidth,
          height: tileHeight,
          frames: input,
          cancelled: cancelled,
        );
        checkCancellation();
        if (tiles.length != frames.length) {
          throw StateError('Invalid video output count');
        }
        for (var i = 0; i < frames.length; i++) {
          final tile = tiles[i];
          final outputPlane = planeSize * scale * scale;
          if (tile.length != outputPlane * 3) {
            throw StateError('Invalid video tile size');
          }
          for (var row = 0; row < bandRows; row++) {
            var source =
                ((y - top) * scale + row) * tileWidth * scale +
                (x - left) * scale;
            var target = row * rowBytes + x * scale * 3;
            for (var col = 0; col < (endX - x) * scale; col++, source++) {
              for (var channel = 0; channel < 3; channel++) {
                final value = tile[channel * outputPlane + source];
                if (!value.isFinite) {
                  throw const FormatException('Non-finite model output');
                }
                bands[i][target++] = (value.clamp(0.0, 1.0) * 255).round();
              }
            }
          }
          // Give the UI isolate a chance to deliver cancellation between frames.
          await Future<void>.delayed(Duration.zero);
          checkCancellation();
        }
        // Leave some of the window's progress for writing the assembled frames.
        onProgress(frames.length * 0.9 * ++tilesDone / tileCount);
      }
      for (var i = 0; i < frames.length; i++) {
        checkCancellation();
        await file.setPosition(i * frameBytes + y * scale * rowBytes);
        await file.writeFrom(bands[i]);
      }
    }
    for (var i = 0; i < frames.length; i++) {
      checkCancellation();
      await file.setPosition(i * frameBytes);
      final rgb = await file.read(frameBytes);
      if (rgb.length != frameBytes) throw StateError('Incomplete video frame');
      notifyWindowReady();
      await sink.write(
        TimestampedVideoFrame(
          rgb: rgb,
          pts: frames[i].pts,
          duration: frames[i].duration,
        ),
      );
      onProgress(frames.length * 0.9 + (i + 1) * 0.1);
      checkCancellation();
    }
  } finally {
    try {
      await file.close();
    } finally {
      await scratch.delete();
    }
  }
}

Float32List _tileInput(
  Uint8List rgb,
  int width,
  int x,
  int y,
  int tileWidth,
  int tileHeight,
) {
  final planeSize = tileWidth * tileHeight;
  final result = Float32List(planeSize * 3);
  for (var row = 0; row < tileHeight; row++) {
    var source = ((y + row) * width + x) * 3;
    var target = row * tileWidth;
    for (var col = 0; col < tileWidth; col++, target++) {
      result[target] = rgb[source++] / 255;
      result[planeSize + target] = rgb[source++] / 255;
      result[2 * planeSize + target] = rgb[source++] / 255;
    }
  }
  return result;
}

Uint8List _tileRgb(
  Uint8List rgb,
  int width,
  int x,
  int y,
  int tileWidth,
  int tileHeight,
) {
  final rowBytes = tileWidth * 3;
  final result = Uint8List(rowBytes * tileHeight);
  for (var row = 0; row < tileHeight; row++) {
    final source = ((y + row) * width + x) * 3;
    result.setRange(row * rowBytes, (row + 1) * rowBytes, rgb, source);
  }
  return result;
}
