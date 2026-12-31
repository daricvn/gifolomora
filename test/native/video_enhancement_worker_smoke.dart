// Build as the Windows model app's Dart target. Pass a video path, a report
// path, and optionally trim-end milliseconds, mode, trim-start milliseconds,
// and one cut in start:end milliseconds for Studio verification.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/utils/logger.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:gifolomora/features/video_studio/controller/windows_video_enhancement_job.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length < 2 || args.length > 6) exit(2);
  final report = File(args[1]);
  final input = File(args[0]);
  final retainedMs = args.length >= 3 ? int.parse(args[2]) : 0;
  final mode = args.length >= 4 ? args[3] : 'cpu';
  final gpu = mode.endsWith('gpu');
  await Log.init();
  final bundle = File(Platform.resolvedExecutable).parent.path;
  final shim = p.join(bundle, 'gm_shim.dll');
  final temp = TempFileService();
  final backend = FfmpegDllBackend.worker(dllPath: shim);
  final ffmpeg = FfmpegService(backend, temp);
  WindowsVideoEnhancementJob runnerFor(bool normalize) =>
      WindowsVideoEnhancementJob(
        libraryPath: p.join(bundle, 'gm_frame_probe.dll'),
        createBackend: () => FfmpegDllBackend.worker(dllPath: shim),
        temp: temp,
        normalize: normalize,
      );
  final studio = ProviderContainer();
  final results = <String, Object>{'log': ?Log.logFilePath};
  var status = 0;
  try {
    final sourceInfo = await ffmpeg.probe(input);
    if (sourceInfo == null) throw StateError('Fixture must contain video');
    if (mode == 'studio' || mode == 'studio-verify' || mode == 'studio-gpu') {
      await studio.read(videoStudioControllerProvider.future);
      final controller = studio.read(videoStudioControllerProvider.notifier);
      await controller.setInput(input);
      if (retainedMs > 0) controller.setTrimEnd(retainedMs);
      if (args.length >= 5) controller.setTrimStart(int.parse(args[4]));
      if (args.length == 6) {
        final cut = args[5].split(':').map(int.parse).toList();
        if (cut.length != 2 || !controller.addCutSegment(cut[0], cut[1])) {
          throw StateError('Studio could not add the requested cut');
        }
      }
      controller.setEnhanceVideo(true);
      final phases = <String>{};
      final subscription = studio.listen(videoStudioControllerProvider, (
        _,
        value,
      ) {
        if (value.valueOrNull?.progress
            case final VideoEnhancementProgress progress) {
          phases.add(progress.phase.name);
        }
      });
      if (!gpu) controller.setUseCpuForVideoEnhancement(true);
      final settings = await studio.read(appSettingsProvider.future);
      final selectedTier = studio.read(videoEnhancementTierProvider(!gpu));
      results['studioDevice'] = {
        'softwareRendering': settings.softwareVideoPreview,
        'selectedTier': selectedTier.name,
        'phases': phases.toList(),
      };
      if (!studio
              .read(videoStudioControllerProvider)
              .requireValue
              .enhanceVideo ||
          !await controller.applyVideoEdits()) {
        final state = studio.read(videoStudioControllerProvider).requireValue;
        throw StateError(
          'Studio Apply failed: ${state.error} ${state.errorDetail}',
        );
      }
      final state = studio.read(videoStudioControllerProvider).requireValue;
      subscription.close();
      results['studioDevice'] = {
        'softwareRendering': settings.softwareVideoPreview,
        'selectedTier': selectedTier.name,
        'phases': phases.toList(),
      };
      if (gpu && (!phases.contains('gpu') || phases.contains('cpu'))) {
        throw StateError('Studio Apply did not complete on DirectML');
      }
      if (!state.enhancementBaked ||
          state.sourceFile == null ||
          state.sourceFile!.path == input.path ||
          state.sourceInfo?.hasAudio != sourceInfo.hasAudio) {
        throw StateError('Studio did not adopt the enhanced video');
      }
      final output = state.sourceInfo!;
      results['studioApply'] = {
        'extension': p.extension(input.path),
        'width': output.width,
        'height': output.height,
        'durationMs': output.durationMs,
        'audio': output.hasAudio,
      };
      if (mode == 'studio-verify') {
        await state.sourceFile!.copy('${report.path}.mp4');
      }
      await temp.cleanJob(state.sourceFile!.parent.path);
      controller.clear();
    } else if (mode.startsWith('benchmark-')) {
      results['benchmark'] = await _benchmarkCfr(
        input: input,
        sourceInfo: sourceInfo,
        retainedMs: retainedMs,
        gpu: gpu,
        backend: backend,
        ffmpeg: ffmpeg,
        temp: temp,
        normalized: runnerFor(true),
        legacy: runnerFor(false),
      );
    } else {
      final runner = studio.read(videoEnhancementJobRunnerProvider);
      if (runner == null) throw StateError('Studio AI runner is unavailable');
      final formats = retainedMs > 0
          ? [VideoEnhancementOutput.mp4]
          : VideoEnhancementOutput.values;
      for (final format in formats) {
        final phases = <String>{};
        final watch = Stopwatch()..start();
        final result = await runner.run(
          edits: VideoStudioState(
            sourceFile: input,
            sourceInfo: sourceInfo,
            enhanceVideo: true,
            trimEndMs: retainedMs,
          ),
          output: format,
          forceCpu: !gpu,
          tier: gpu ? VideoEnhancementTier.gpu : VideoEnhancementTier.cpu,
          onProgress: (progress) {
            if (progress is VideoEnhancementProgress) {
              phases.add(progress.phase.name);
            }
          },
        );
        if (result.isErr) {
          results['phases'] = phases.toList();
          throw StateError(
            '${format.name}: ${result.error} ${result.error.stderr}',
          );
        }
        try {
          final output = await ffmpeg.probe(result.value);
          if (output == null ||
              output.width != sourceInfo.uprightWidth ||
              output.height != sourceInfo.uprightHeight ||
              output.hasAudio !=
                  (sourceInfo.hasAudio &&
                      format != VideoEnhancementOutput.gif) ||
              !phases.contains(gpu ? 'gpu' : 'cpu')) {
            throw StateError('Invalid ${format.name} output');
          }
          results[format.name] = {
            'width': output.width,
            'height': output.height,
            'durationMs': output.durationMs,
            'audio': output.hasAudio,
            'phases': phases.toList(),
            'elapsedMs': watch.elapsedMilliseconds,
          };
        } finally {
          await temp.cleanJob(result.value.parent.path);
        }
      }
    }
  } catch (error, stack) {
    status = 1;
    results['error'] = '$error\n$stack';
  } finally {
    studio.dispose();
    backend.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await report.writeAsString(
      const JsonEncoder.withIndent('  ').convert(results),
    );
  }
  exit(status);
}

Future<Map<String, Object>> _benchmarkCfr({
  required File input,
  required MediaInfo sourceInfo,
  required int retainedMs,
  required bool gpu,
  required FfmpegDllBackend backend,
  required FfmpegService ffmpeg,
  required TempFileService temp,
  required WindowsVideoEnhancementJob normalized,
  required WindowsVideoEnhancementJob legacy,
}) async {
  final samples = <String, List<int>>{
    'normalized': [],
    'directCfr': [],
    'prerender': [],
  };
  var prerenderBytes = 0;
  int? expectedDurationMs;
  for (var round = 0; round < 4; round++) {
    final paths = round.isEven ? samples.keys : samples.keys.toList().reversed;
    for (final path in paths) {
      final watch = Stopwatch()..start();
      String? scratch;
      File? output;
      try {
        var source = input;
        var info = sourceInfo;
        if (path == 'prerender') {
          scratch = await temp.createJobDir();
          source = File(p.join(scratch, 'prerender.mov'));
          final rendered = await backend.run([
            '-y',
            '-nostdin',
            '-xerror',
            '-threads',
            '1',
            '-i',
            input.path,
            '-map',
            '0:v:0',
            '-an',
            '-vf',
            'scale=in_color_matrix=bt709:in_range=limited:out_range=full,format=rgb24,setsar=1',
            '-c:v',
            'png',
            '-threads',
            '1',
            '-video_track_timescale',
            '30000',
            source.path,
          ], source.path);
          if (rendered.isErr) throw StateError('Pre-render failed');
          info = (await ffmpeg.probe(source))!;
          prerenderBytes = await source.length();
        }
        final result = await (path == 'normalized' ? normalized : legacy).run(
          edits: VideoStudioState(
            sourceFile: source,
            sourceInfo: info,
            enhanceVideo: true,
            trimEndMs: retainedMs,
          ),
          output: VideoEnhancementOutput.mp4,
          forceCpu: !gpu,
          tier: gpu ? VideoEnhancementTier.gpu : VideoEnhancementTier.cpu,
          onProgress: (_) {},
        );
        if (result.isErr) throw StateError('$path: ${result.error}');
        output = result.value;
        watch.stop();
        final encoded = (await ffmpeg.probe(output))!;
        expectedDurationMs ??= encoded.durationMs;
        if (encoded.width != sourceInfo.width ||
            encoded.height != sourceInfo.height ||
            encoded.durationMs != expectedDurationMs ||
            encoded.hasAudio) {
          throw StateError('Benchmark output geometry or timing changed');
        }
        if (path == 'normalized' &&
            await output.parent.list().any(
              (entry) => entry.path != output!.path,
            )) {
          throw StateError('Normalized job left temporary media');
        }
        if (round > 0) samples[path]!.add(watch.elapsedMilliseconds);
      } finally {
        if (output != null) await temp.cleanJob(output.parent.path);
        if (scratch != null) await temp.cleanJob(scratch);
      }
    }
  }
  final medians = samples.map(
    (path, times) => MapEntry(path, (times.toList()..sort())[1]),
  );
  final directRatio = medians['normalized']! / medians['directCfr']!;
  final prerenderRatio = medians['normalized']! / medians['prerender']!;
  return {
    'device': gpu ? 'DirectML' : 'CPU',
    'durationMs': expectedDurationMs!,
    'samplesMs': samples,
    'medianMs': medians,
    'preRenderedBytes': prerenderBytes,
    'directRatio': directRatio,
    'prerenderRatio': prerenderRatio,
    'passesTenPercentThreshold': directRatio <= 1.1 && prerenderRatio <= 1.1,
  };
}
