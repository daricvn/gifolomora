import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_probe.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_writer.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_pipeline.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:path/path.dart' as p;

class _Scratch extends TempFileService {
  _Scratch(this.path);
  final String path;

  @override
  Future<String> createJobDir({String? baseDirOverride}) =>
      super.createJobDir(baseDirOverride: path);
}

class _Source implements VideoIntervalSource {
  _Source(this.reader);
  final VideoFrameProbe reader;

  @override
  Future<TimestampedVideoFrame?> read() async {
    final frame = await reader.next();
    if (frame == null) return null;
    return TimestampedVideoFrame(
      rgb: frame.rgb,
      pts: frame.pts,
      duration: frame.duration,
    );
  }

  @override
  Future<void> close() => reader.close();
}

class _Sink implements VideoEnhancementSink {
  _Sink(this.writer);
  final VideoFrameWriter writer;

  @override
  Future<void> write(TimestampedVideoFrame frame) =>
      writer.write(frame.rgb, frame.pts, frame.duration);

  @override
  Future<void> finish({required bool success}) =>
      success ? writer.finish() : writer.abort();
}

void main() {
  final dll = Platform.environment['GM_FRAME_PROBE_DLL'];
  final model = Platform.environment['VIDEO_MODEL_SMOKE_PATH'];
  final ffmpeg = Platform.environment['GM_SHIM_DLL_PATH'];
  final enabled =
      Platform.isWindows && dll != null && model != null && ffmpeg != null;
  test(
    'native enhancement round-trips a short fractional VFR interval',
    () async {
      final dir = await Directory.systemTemp.createTemp('video_enhance_smoke_');
      addTearDown(() => dir.delete(recursive: true));
      final input = p.join(dir.path, 'input.mov');
      final output = p.join(dir.path, 'enhanced.mov');
      const timing = [(0, 1001), (1001, 2002), (3003, 1001)];
      final initial = await VideoFrameWriter.open(dll!, input, 9, 7, 1, 30000);
      try {
        for (final (pts, duration) in timing) {
          await initial.write(
            Uint8List.fromList(
              List.generate(9 * 7 * 3, (i) => (i + pts) % 256),
            ),
            pts,
            duration,
          );
        }
        await initial.finish();
      } finally {
        await initial.abort();
      }

      final writer = await VideoFrameWriter.open(dll, output, 36, 28, 1, 30000);
      try {
        final reader = await VideoFrameProbe.open(dll, input);
        await enhanceVideoIntervals(
          width: 9,
          height: 7,
          intervals: [_Source(reader)],
          sink: _Sink(writer),
          openSession: () =>
              openVideoWindowSession(model!, VideoModelDevice.cpu),
          cancelled: () => false,
        );
      } finally {
        await writer.abort();
      }
      final enhanced = await VideoFrameProbe.open(dll, output);
      try {
        expect((enhanced.width, enhanced.height), (36, 28));
        expect(
          (enhanced.timeBaseNumerator, enhanced.timeBaseDenominator),
          (1, 30000),
        );
        for (final expected in timing) {
          final frame = (await enhanced.next())!;
          expect((frame.pts, frame.duration), expected);
          expect(frame.rgb.length, 36 * 28 * 3);
          expect(frame.rgb.toSet().length, greaterThan(1));
        }
        expect(await enhanced.next(), isNull);
      } finally {
        await enhanced.close();
      }

      final backend = FfmpegDllBackend(dllPath: ffmpeg!);
      addTearDown(backend.dispose);
      final service = FfmpegService(backend, _Scratch(dir.path));
      final source = File(output);
      for (final format in ['mp4', 'webm', 'gif']) {
        final result = format == 'gif'
            ? await service.bakeVideoToGif(input: source, fps: 15)
            : await service.editVideo(
                input: source,
                scaleW: 32,
                webm: format == 'webm',
                encoderCandidates: ['libx264'],
              );
        expect(result, isA<Ok<File, FfmpegError>>(), reason: format);
        final artifact = (result as Ok<File, FfmpegError>).value;
        try {
          expect(p.extension(artifact.path), '.$format');
          final info = await service.probe(artifact);
          expect(info?.width, format == 'gif' ? 36 : 32);
          expect(info?.durationMs, greaterThan(0));
        } finally {
          await service.cleanCurrentJob();
        }
      }
    },
    skip: enabled
        ? false
        : 'Set GM_FRAME_PROBE_DLL, VIDEO_MODEL_SMOKE_PATH, and GM_SHIM_DLL_PATH',
  );
}
