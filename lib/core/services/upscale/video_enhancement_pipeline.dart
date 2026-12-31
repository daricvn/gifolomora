import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'video_enhancement_eligibility.dart';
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
}) async => _NativeWindowSession(
  await VideoModelRunner.open(
    modelPath,
    device: device,
    tier: tier,
    cancelled: cancelled,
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
  void Function(double frames)? onTileProgress,
}) async {
  final sources = intervals.toList(growable: false);
  VideoWindowSession? session;
  var completed = false;
  var writtenFrames = 0;
  void checkCancellation() {
    if (cancelled()) throw const VideoInferenceCancelled();
  }

  try {
    if (width <= 0 || height <= 0) throw ArgumentError('Invalid dimensions');
    checkCancellation();
    session = await openSession();
    checkCancellation();
    for (final source in sources) {
      var end = false;
      TimestampedVideoFrame? pending;
      while (!end) {
        final frames = <TimestampedVideoFrame>[];
        while (frames.length < session.windowSize) {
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
        if (frames.isEmpty) continue;
        if (tileScratch != null &&
            (width > 320 || height > 320 || width * height > 57600)) {
          await _enhanceTiledWindow(
            session,
            frames,
            width,
            height,
            sink,
            tileScratch,
            cancelled,
            checkCancellation,
            (frames) => onTileProgress?.call(writtenFrames + frames),
          );
          writtenFrames += frames.length;
          continue;
        }
        final input = frames
            .map((frame) => videoRgbToPlanar(frame.rgb, width, height))
            .toList();
        final output = await session.enhanceWindow(
          width: width,
          height: height,
          frames: input,
          cancelled: cancelled,
        );
        checkCancellation();
        if (output.length != frames.length) {
          throw StateError('Invalid video output count');
        }
        for (var i = 0; i < frames.length; i++) {
          checkCancellation();
          await sink.write(
            TimestampedVideoFrame(
              rgb: videoPlanarToRgb(output[i], width * 4, height * 4),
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
  } finally {
    try {
      if (session != null) await session.close();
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

/// Infer overlapping tiles and keep their center pixels. Only one row of
/// output tiles stays in memory. The scratch file holds the assembled frames
/// for this window and is discarded before the next window starts.
Future<void> _enhanceTiledWindow(
  VideoWindowSession session,
  List<TimestampedVideoFrame> frames,
  int width,
  int height,
  VideoEnhancementSink sink,
  File scratch,
  bool Function() cancelled,
  void Function() checkCancellation,
  void Function(double) onProgress,
) async {
  const core = 128;
  const context = 32;
  const scale = 4;
  final rowBytes = width * scale * 3;
  final frameBytes = rowBytes * height * scale;
  final tileCount =
      ((width + core - 1) ~/ core) * ((height + core - 1) ~/ core);
  var tilesDone = 0;
  final file = await scratch.open(mode: FileMode.write);
  try {
    for (var y = 0; y < height; y += core) {
      final endY = math.min(y + core, height);
      final top = math.max(0, y - context);
      final bottom = math.min(height, endY + context);
      final bandRows = (endY - y) * scale;
      final bands = List.generate(
        frames.length,
        (_) => Uint8List(bandRows * rowBytes),
      );
      for (var x = 0; x < width; x += core) {
        checkCancellation();
        final endX = math.min(x + core, width);
        final left = math.max(0, x - context);
        final right = math.min(width, endX + context);
        final tileWidth = right - left;
        final tileHeight = bottom - top;
        final planeSize = tileWidth * tileHeight;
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
