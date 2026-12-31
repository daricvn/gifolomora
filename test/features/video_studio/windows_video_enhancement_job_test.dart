import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:gifolomora/features/video_studio/controller/windows_video_enhancement_job.dart';
import 'package:path/path.dart' as p;

class _Scratch extends TempFileService {
  _Scratch(this.path);
  final String path;

  @override
  Future<String> createJobDir({String? baseDirOverride}) =>
      super.createJobDir(baseDirOverride: path);
}

/// Flutter's test executable does not export the native worker launcher.
/// Exercise the production producer/command via the matching FFmpeg CLI.
class _ProcessStreamingBackend extends FfmpegDllBackend {
  _ProcessStreamingBackend({
    required super.dllPath,
    required this.ffmpeg,
    this.failOnWrite = false,
  });

  final String ffmpeg;
  final bool failOnWrite;
  Process? _stream;

  @override
  Future<Result<File, FfmpegError>> runStreaming(
    List<String> args,
    String outputPath, {
    required int frameBytes,
    required int frameCount,
    required FfmpegFrameProducer produce,
    void Function()? onWorkerExit,
    void Function(FfmpegProgress)? onProgress,
    int? totalMs,
  }) async {
    final process = _stream = await Process.start(ffmpeg, args);
    final stdoutDone = process.stdout.drain<void>();
    final diagnostics = process.stderr.map(String.fromCharCodes).join();
    final sinkDone = process.stdin.done.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    var count = 0;
    try {
      await produce((frame) async {
        expect(frame.length, frameBytes);
        if (failOnWrite) {
          throw FileSystemException(
            'Disk is full',
            outputPath,
            const OSError('Disk is full', 112),
          );
        }
        process.stdin.add(frame);
        await process.stdin.flush();
        count++;
      });
      expect(count, frameCount);
      await process.stdin.close();
      final code = await process.exitCode;
      final stderr = await diagnostics;
      return code == 0
          ? Ok(File(outputPath))
          : Err(
              FfmpegError(
                message: 'FFmpeg failed',
                stderr: stderr,
                exitCode: code,
              ),
            );
    } finally {
      process.kill();
      await process.exitCode;
      try {
        await process.stdin.close();
      } on IOException {
        // An early encoder exit can close the read end first.
      }
      await stdoutDone;
      await diagnostics;
      await sinkDone;
      _stream = null;
    }
  }

  @override
  Future<void> cancel() async {
    _stream?.kill();
    await super.cancel();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('an unresolved explicit preview track fails before staging', () async {
    final runner = WindowsVideoEnhancementJob(
      libraryPath: 'unused.dll',
      createBackend: () => throw StateError('Job unexpectedly opened FFmpeg'),
      temp: TempFileService(),
    );
    final result = await runner.run(
      edits: VideoStudioState(
        sourceFile: File('unused.mkv'),
        sourceInfo: const MediaInfo(durationMs: 1000, width: 32, height: 24),
        enhanceVideo: true,
        enhancementAudioStream: (index: null, id: null, multiple: true),
      ),
      output: VideoEnhancementOutput.apply,
      forceCpu: true,
      onProgress: (_) => fail('Job unexpectedly started work'),
    );
    expect(result.isErr, isTrue);
    expect(result.error.message, videoEnhancementTrackError);
  });
  final probe = Platform.environment['GM_FRAME_PROBE_DLL'];
  final shim = Platform.environment['GM_SHIM_DLL_PATH'];
  final ffmpeg = Platform.environment['GM_FFMPEG_EXE'];
  final enabled =
      Platform.isWindows &&
      probe != null &&
      shim != null &&
      ffmpeg != null &&
      Platform.environment['UPSCALE_NATIVE_DLL_PATH'] != null;
  test(
    'Windows production job encodes a silent H.264 source in all formats',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'enhancement_job_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final input = p.join(directory.path, 'source.mp4');
      final backend = FfmpegDllBackend(dllPath: shim!);
      addTearDown(backend.dispose);
      final seed = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=18x14:rate=30000/1001',
        '-frames:v',
        '9',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        input,
      ], input);
      expect(seed.isOk, isTrue, reason: '$seed');
      final info = (await backend.probe(input))!;
      final state = VideoStudioState(
        sourceFile: File(input),
        sourceInfo: info,
        enhanceVideo: true,
      );
      final temp = _Scratch(directory.path);
      final runner = WindowsVideoEnhancementJob(
        libraryPath: probe!,
        normalize: false,
        createBackend: () =>
            _ProcessStreamingBackend(dllPath: shim, ffmpeg: ffmpeg!),
        temp: temp,
      );
      addTearDown(runner.cancel);
      for (final output in VideoEnhancementOutput.values) {
        final progress = <FfmpegProgress>[];
        final result = await runner.run(
          edits: state,
          output: output,
          forceCpu: true,
          onProgress: progress.add,
        );
        expect(
          result,
          isA<Ok<File, FfmpegError>>(),
          reason: '${output.name}: $result',
        );
        final file = (result as Ok<File, FfmpegError>).value;
        expect(file.parent.listSync().map((e) => p.basename(e.path)), [
          p.basename(file.path),
        ]);
        final actual = (await backend.probe(file.path))!;
        expect((actual.width, actual.height), (18, 14));
        expect(actual.durationMs, greaterThan(100));
        if (output != VideoEnhancementOutput.gif) {
          expect(actual.durationMs, closeTo(info.durationMs, 2));
        }
        expect(
          progress
              .whereType<VideoEnhancementProgress>()
              .map((p) => p.phase)
              .toSet(),
          {
            VideoEnhancementPhase.preparing,
            VideoEnhancementPhase.cpu,
            VideoEnhancementPhase.encoding,
          },
        );
        await temp.cleanJob(file.parent.path);
      }
      final rotated = await runner.run(
        edits: state.copyWith(
          cropNormalized: const Rect.fromLTWH(0, 0, 2 / 3, 0.5),
          rotationQuarterTurns: 1,
        ),
        output: VideoEnhancementOutput.mp4,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(rotated.isOk, isTrue);
      final rotatedInfo = (await backend.probe(rotated.value.path))!;
      expect((rotatedInfo.width, rotatedInfo.height), (7, 12));
      await temp.cleanJob(rotated.value.parent.path);

      final audibleInput = p.join(directory.path, 'audible.mp4');
      expect(
        (await backend.run([
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=18x14:rate=30000/1001',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:sample_rate=48000',
          '-t',
          '1.001',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          '-ac',
          '2',
          audibleInput,
        ], audibleInput)).isOk,
        isTrue,
      );
      final audioState = state.copyWith(
        sourceFile: File(audibleInput),
        sourceInfo: (await backend.probe(audibleInput))!,
        cutSegments: [(startMs: 300, endMs: 500)],
        speedFactor: 1.25,
        enhanceSpline: true,
      );
      for (final format in [
        VideoEnhancementOutput.mp4,
        VideoEnhancementOutput.webm,
      ]) {
        final audible = await runner.run(
          edits: audioState,
          output: format,
          forceCpu: true,
          onProgress: (_) {},
        );
        expect(audible.isOk, isTrue, reason: '$audible');
        final outputInfo = (await backend.probe(audible.value.path))!;
        expect(outputInfo.hasAudio, isTrue);
        expect(
          outputInfo.durationMs,
          closeTo(641, format == VideoEnhancementOutput.webm ? 25 : 3),
        );
        await temp.cleanJob(audible.value.parent.path);
      }
      final ambiguousInput = p.join(directory.path, 'ambiguous.mp4');
      expect(
        (await backend.run([
          '-y',
          '-i',
          audibleInput,
          '-map',
          '0:v',
          '-map',
          '0:a',
          '-map',
          '0:a',
          '-c',
          'copy',
          '-disposition:a:0',
          'default',
          '-disposition:a:1',
          'default',
          ambiguousInput,
        ], ambiguousInput)).isOk,
        isTrue,
      );
      final ambiguous = state.copyWith(
        sourceFile: File(ambiguousInput),
        sourceInfo: (await backend.probe(ambiguousInput))!,
      );
      final blocked = await runner.run(
        edits: ambiguous,
        output: VideoEnhancementOutput.mp4,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(blocked.isErr, isTrue, reason: '$blocked');
      expect(blocked.error.message, videoEnhancementAudioError);
      final silentGif = await runner.run(
        edits: ambiguous,
        output: VideoEnhancementOutput.gif,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(silentGif.isOk, isTrue, reason: '$silentGif');
      await temp.cleanJob(silentGif.value.parent.path);
      await File(ambiguousInput).delete();
      await File(audibleInput).delete();

      for (final (width, height) in [(12, 10), (90, 70)]) {
        final resized = await runner.run(
          edits: state.copyWith(targetWidth: width),
          output: VideoEnhancementOutput.mp4,
          forceCpu: true,
          onProgress: (_) {},
        );
        expect(resized.isOk, isTrue);
        final resizedInfo = (await backend.probe(resized.value.path))!;
        expect((resizedInfo.width, resizedInfo.height), (width, height));
        await temp.cleanJob(resized.value.parent.path);
      }

      Future<void>? cancellation;
      final cancelled = await runner.run(
        edits: state,
        output: VideoEnhancementOutput.mp4,
        forceCpu: false,
        onProgress: (progress) {
          if (progress case VideoEnhancementProgress(
            phase: VideoEnhancementPhase.cpu,
            fraction: > 0.05,
          )) {
            cancellation ??= runner.cancel();
          }
        },
      );
      await cancellation;
      expect(cancelled.error.cancelled, isTrue);

      final diskFull =
          await WindowsVideoEnhancementJob(
            libraryPath: probe,
            normalize: false,
            createBackend: () => _ProcessStreamingBackend(
              dllPath: shim,
              ffmpeg: ffmpeg!,
              failOnWrite: true,
            ),
            temp: temp,
          ).run(
            edits: state,
            output: VideoEnhancementOutput.mp4,
            forceCpu: true,
            onProgress: (_) {},
          );
      expect(diskFull.error.message, videoEnhancementStorageError);

      final trimmed = await runner.run(
        edits: state.copyWith(trimStartMs: 10),
        output: VideoEnhancementOutput.mp4,
        forceCpu: false,
        onProgress: (_) {},
      );
      expect(trimmed.isOk, isTrue, reason: '$trimmed');
      expect(
        (await backend.probe(trimmed.value.path))?.durationMs,
        closeTo(267, 2),
      );
      await temp.cleanJob(trimmed.value.parent.path);
      final variable = p.join(directory.path, 'variable.mov');
      final variableSeed = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=18x14:rate=25:duration=0.16',
        '-vf',
        "setpts='if(eq(N,0),0,if(eq(N,1),1,if(eq(N,2),3,6)))'",
        '-fps_mode',
        'passthrough',
        '-c:v',
        'png',
        variable,
      ], variable);
      expect(variableSeed.isOk, isTrue);
      final variableInfo = (await backend.probe(variable))!;
      final unsupportedTiming = await runner.run(
        edits: state.copyWith(
          sourceFile: File(variable),
          sourceInfo: variableInfo,
        ),
        output: VideoEnhancementOutput.mp4,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(unsupportedTiming.error.message, videoEnhancementTimingError);
      await File(variable).delete();

      // A 30-second clip can exceed the former 150-frame cap.
      final longInput = p.join(directory.path, 'long.mp4');
      expect(
        (await backend.run([
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=18x14:rate=6:duration=30',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          longInput,
        ], longInput)).isOk,
        isTrue,
      );
      final longInfo = (await backend.probe(longInput))!;
      final longResult = await runner.run(
        edits: state.copyWith(
          sourceFile: File(longInput),
          sourceInfo: longInfo,
        ),
        output: VideoEnhancementOutput.mp4,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(longResult.isOk, isTrue);
      expect((await backend.probe(longResult.value.path))?.durationMs, 30000);
      await temp.cleanJob(longResult.value.parent.path);
      await File(longInput).delete();

      // Eligibility uses uncropped source dimensions.
      final hdInput = p.join(directory.path, '1080p.mp4');
      expect(
        (await backend.run([
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=1920x1080:rate=10',
          '-frames:v',
          '1',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          hdInput,
        ], hdInput)).isOk,
        isTrue,
      );
      final hdInfo = (await backend.probe(hdInput))!;
      final hdResult = await runner.run(
        edits: state.copyWith(
          sourceFile: File(hdInput),
          sourceInfo: hdInfo,
          cropNormalized: const Rect.fromLTWH(0, 0, 384 / 1920, 144 / 1080),
        ),
        output: VideoEnhancementOutput.mp4,
        forceCpu: true,
        onProgress: (_) {},
      );
      expect(hdResult.error.message, videoEnhancementInputError);
      await File(hdInput).delete();
      expect(directory.listSync().map((e) => p.basename(e.path)), [
        'source.mp4',
      ]);
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  final gpuBenchmark = Platform.environment['GM_VIDEO_BENCHMARK'] == 'gpu';
  final benchmarkTier = gpuBenchmark
      ? VideoEnhancementTier.gpu
      : VideoEnhancementTier.cpu;
  test(
    'Landscape and portrait inference window benchmark',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'enhancement_480p_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final temp = _Scratch(directory.path);
      final backend = FfmpegDllBackend(dllPath: shim!);
      addTearDown(backend.dispose);
      final runner = WindowsVideoEnhancementJob(
        libraryPath: probe!,
        normalize: false,
        createBackend: () =>
            _ProcessStreamingBackend(dllPath: shim, ffmpeg: ffmpeg!),
        temp: temp,
      );
      final phase = gpuBenchmark
          ? VideoEnhancementPhase.gpu
          : VideoEnhancementPhase.cpu;
      const window = 9;
      final count = gpuBenchmark ? 2 * window + 3 : window;
      for (final (width, height) in [
        (benchmarkTier.longEdge, benchmarkTier.shortEdge),
        (benchmarkTier.shortEdge, benchmarkTier.longEdge),
      ]) {
        final source = File(p.join(directory.path, '${width}x$height.mp4'));
        final seed = await backend.run([
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=${width}x$height:rate=30',
          '-frames:v',
          '$count',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          source.path,
        ], source.path);
        expect(seed.isOk, isTrue);
        final info = (await backend.probe(source.path))!;
        final highWater = <String, int>{};
        var peakRss = ProcessInfo.currentRss;
        final timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
          peakRss = math.max(peakRss, ProcessInfo.currentRss);
          for (final file
              in directory.listSync(recursive: true).whereType<File>()) {
            final name = p.basename(file.path);
            if (file.parent.path == directory.path) continue;
            try {
              highWater[name] = math.max(
                highWater[name] ?? 0,
                file.lengthSync(),
              );
            } on FileSystemException {
              // An attempt can remove a scratch file between listing and stat.
            }
          }
        });
        final watch = Stopwatch()..start();
        final phases = <VideoEnhancementPhase>{};
        final Result<File, FfmpegError> result;
        try {
          result = await runner.run(
            edits: VideoStudioState(
              sourceFile: source,
              sourceInfo: info,
              enhanceVideo: true,
            ),
            output: VideoEnhancementOutput.mp4,
            forceCpu: !gpuBenchmark,
            tier: benchmarkTier,
            onProgress: (progress) {
              if (progress is VideoEnhancementProgress) {
                phases.add(progress.phase);
              }
            },
          );
        } finally {
          watch.stop();
          timer.cancel();
        }
        expect(result.isOk, isTrue, reason: '$result');
        expect(phases, contains(phase));
        highWater['output.mp4'] = await result.value.length();
        expect(highWater['window.rgb'], width * height * 16 * 3 * window);
        final fps = count * 1000 / watch.elapsedMilliseconds;
        // ignore: avoid_print
        print(
          '${width}x$height ${phase.name} ${fps.toStringAsFixed(2)} fps, peak RSS $peakRss bytes, disk $highWater',
        );
        await temp.cleanJob(result.value.parent.path);
      }
    },
    skip:
        !enabled ||
        !['1', 'gpu'].contains(Platform.environment['GM_VIDEO_BENCHMARK']),
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
