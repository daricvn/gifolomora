// Android/iOS backend using ffmpeg_kit_flutter_new.
// VERIFY: check pub.dev for current package name, version, and API before enabling Android builds.
// If package is unavailable, swap this file for your preferred ffmpeg_kit fork.
import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';

import '../../utils/logger.dart';
import '../../utils/result.dart';
import 'ffmpeg_backend.dart';
import 'ffmpeg_progress.dart';

class FfmpegKitBackend implements FfmpegBackend {
  static const _tag = 'FfmpegKitBackend';
  static const _mediaMetadataChannel = MethodChannel(
    'gifolomora/media_metadata',
  );

  bool _cancelled = false;

  @override
  Future<Result<File, FfmpegError>> run(
    List<String> args,
    String outputPath, {
    void Function(FfmpegProgress)? onProgress,
    int? totalFrames,
    int? totalMs,
  }) async {
    _cancelled = false;
    // Strip -progress pipe:1 — the kit drives progress via statisticsCallback.
    final filteredArgs = _stripProgressFlag(args);
    final completer = Completer<int?>();
    final stderr = StringBuffer();

    // executeWithArgumentsAsync, never a joined command string: the kit's
    // string parser strips bare quotes, so args like select='between(t,a,b)'
    // or drawtext=text='hi' lose their quoting and the filtergraph parser
    // then splits on the inner commas — guaranteed failure. Passing argv
    // directly involves no re-parsing at all.
    await FFmpegKit.executeWithArgumentsAsync(
      filteredArgs,
      (session) async {
        final rc = await session.getReturnCode();
        if (!completer.isCompleted) completer.complete(rc?.getValue());
      },
      (log) {
        stderr.writeln(log.getMessage());
      },
      (stats) {
        if (_cancelled) return;
        final timeMs = stats.getTime();
        final frames = stats.getVideoFrameNumber();
        double fraction = 0;
        if (totalMs != null && totalMs > 0) {
          fraction = (timeMs / totalMs).clamp(0.0, 1.0);
        } else if (totalFrames != null && totalFrames > 0) {
          fraction = (frames / totalFrames).clamp(0.0, 1.0);
        }
        onProgress?.call(
          FfmpegProgress(
            fraction: fraction,
            framesDone: frames,
            timeMs: timeMs,
          ),
        );
      },
    );

    final exitCode = await completer.future;
    if (exitCode == 0) {
      return Ok(File(outputPath));
    }
    Log.e(_tag, 'FFmpeg failed (exit=$exitCode)', stderr.toString());
    return Err(
      FfmpegError(
        message: 'FFmpeg exited with code $exitCode',
        exitCode: exitCode,
        stderr: stderr.toString(),
      ),
    );
  }

  @override
  Future<MediaInfo?> probe(String inputPath) async {
    try {
      final session = await FFprobeKit.getMediaInformation(inputPath);
      final info = session.getMediaInformation();
      if (info == null) return null;

      final streams = info.getStreams();
      final video = streams.firstWhereOrNull((s) => s.getType() == 'video');
      if (video == null) return null;

      final hasAudio = streams.any((s) => s.getType() == 'audio');
      final durationSec = double.tryParse(info.getDuration() ?? '') ?? 0;
      final streamProperties = video.getAllProperties();
      final ffprobeRotation = parseRotationQuarterTurns(
        streamProperties?['side_data_list'],
        video.getTags()?['rotate'],
      );
      final rotation = ffprobeRotation == 0
          ? (await _probeAndroidRotation(inputPath) ?? ffprobeRotation)
          : ffprobeRotation;
      return MediaInfo(
        durationMs: (durationSec * 1000).round(),
        width: int.tryParse(video.getWidth()?.toString() ?? '') ?? 0,
        height: int.tryParse(video.getHeight()?.toString() ?? '') ?? 0,
        fps: _parseFps(video.getRealFrameRate()),
        hasAudio: hasAudio,
        rotationQuarterTurns: rotation,
      );
    } catch (e, st) {
      Log.e(_tag, 'probe failed for $inputPath', e, st);
      return null;
    }
  }

  /// FFmpegKit's structured media-information bridge can omit display-matrix
  /// side data on some Android files. Ask Android's platform retriever only
  /// when FFprobe supplied no right-angle rotation; failures leave the
  /// existing zero-orientation default intact.
  Future<int?> _probeAndroidRotation(String inputPath) async {
    if (!Platform.isAndroid) return null;
    try {
      final turns = await _mediaMetadataChannel.invokeMethod<int>(
        'videoRotationQuarterTurns',
        {'path': inputPath},
      );
      return turns == null ? null : turns % 4;
    } on PlatformException catch (e) {
      Log.d(_tag, 'Android rotation metadata unavailable: ${e.code}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> supportsEncoder(String encoderName) async {
    try {
      final session = await FFmpegKit.execute('-hide_banner -encoders');
      final returnCode = await session.getReturnCode();
      if (returnCode == null || !ReturnCode.isSuccess(returnCode)) {
        throw StateError('FFmpeg -encoders probe failed');
      }
      final logs = await session.getAllLogsAsString();
      if (logs == null || logs.trim().isEmpty) {
        throw StateError('FFmpeg -encoders probe returned no encoder list');
      }
      final exactEncoder = RegExp(
        r'^\s*[A-Z.]{6}\s+' + RegExp.escape(encoderName) + r'(?:\s|$)',
        multiLine: true,
      );
      return exactEncoder.hasMatch(logs);
    } catch (e) {
      Log.e(_tag, 'supportsEncoder($encoderName) failed', e);
      rethrow;
    }
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
    await FFmpegKit.cancel();
  }

  @override
  void dispose() {}

  static List<String> _stripProgressFlag(List<String> args) {
    final result = <String>[];
    for (int i = 0; i < args.length; i++) {
      if (args[i] == '-progress') {
        i++; // skip 'pipe:1'
        continue;
      }
      result.add(args[i]);
    }
    return result;
  }

  double? _parseFps(String? fr) {
    if (fr == null) return null;
    final parts = fr.split('/');
    if (parts.length == 2) {
      final n = double.tryParse(parts[0]);
      final d = double.tryParse(parts[1]);
      if (n != null && d != null && d != 0) return n / d;
    }
    return double.tryParse(fr);
  }
}

extension _IterableX<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T) test) {
    for (final e in this) {
      if (test(e)) return e;
    }
    return null;
  }
}
