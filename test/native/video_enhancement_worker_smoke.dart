// Build as the Windows model app's Dart target. Pass a video path, a report
// path, and optionally trim-end milliseconds, mode, trim-start milliseconds,
// and one cut in start:end milliseconds for Studio verification.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/files/export_service.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_execution_policy.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';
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
    if (mode == 'studio-actions' ||
        mode == 'studio-actions-gpu' ||
        mode.startsWith('studio-trace')) {
      results['actions'] = await _studioActions(
        input,
        sourceInfo,
        ffmpeg,
        gpu,
        mode,
        shim,
        temp,
        bundle,
        report,
      );
    } else if (mode == 'studio' ||
        mode == 'studio-verify' ||
        mode == 'studio-gpu') {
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

// Intercept the save dialog after the controller finishes its verified job.
class _BenchmarkExport extends ExportService {
  _BenchmarkExport(this.watch, this.ffmpeg, this.artifact);
  final Stopwatch watch;
  final FfmpegService ffmpeg;
  final File? artifact;
  File? output;
  MediaInfo? info;

  Future<File?> _capture(File file) async {
    info = await ffmpeg.probe(file);
    watch.stop();
    if (artifact != null) await file.copy(artifact!.path);
    output = file;
    return null;
  }

  @override
  Future<File?> saveVideo(
    File tempFile, {
    String defaultName = 'edited.mp4',
    String extension = 'mp4',
  }) => _capture(tempFile);

  @override
  Future<File?> saveWebm(
    File tempFile, {
    String defaultName = 'converted.webm',
  }) => _capture(tempFile);
}

Future<Map<String, Object>> _studioActions(
  File input,
  MediaInfo sourceInfo,
  FfmpegService ffmpeg,
  bool gpu,
  String mode,
  String shim,
  TempFileService temp,
  String bundle,
  File report,
) async {
  final results = <String, Object>{};
  final profilePath = Platform.environment['GM_VIDEO_SMOKE_PROFILE_FILE'];
  final profiles = profilePath == null
      ? VideoExecutionPolicy.shippedProfiles
      : await _readProfiles(profilePath);
  final traceRgb = mode.startsWith('studio-trace');
  const actions = ['apply', 'mp4', 'webm', 'gif'];
  final selected = actions.where((action) => mode.contains('-only-$action'));
  for (final action in selected.isEmpty ? actions : selected) {
    final watch = Stopwatch();
    final extension = switch (action) {
      'gif' || 'webm' => action,
      _ => 'mp4',
    };
    final artifact = mode.contains('outputs')
        ? File('${report.path}.$action.$extension')
        : null;
    final exporter = _BenchmarkExport(watch, ffmpeg, artifact);
    final traces = <Map<String, Object?>>[];
    final rgb = <String>[];
    final runner = traceRgb || profilePath != null
        ? WindowsVideoEnhancementJob(
            libraryPath: p.join(bundle, 'gm_frame_probe.dll'),
            createBackend: () => FfmpegDllBackend.worker(dllPath: shim),
            temp: temp,
            usePacked: !mode.contains('serial'),
            executionProfiles: profiles,
            onTrace: (event) {
              if (event.stage == 'attempt-start') rgb.clear();
              traces.add({
                'stage': event.stage,
                'elapsedMs': event.elapsed.inMilliseconds,
                'device': event.device?.name,
                'details': event.details,
              });
            },
            onPreEncodeRgb: traceRgb
                ? (frame) => rgb.add(sha256.convert(frame).toString())
                : null,
          )
        : null;
    final studio = ProviderContainer(
      overrides: [
        exportServiceProvider.overrideWithValue(exporter),
        if (runner != null)
          videoEnhancementJobRunnerProvider.overrideWithValue(runner),
      ],
    );
    try {
      await studio.read(videoStudioControllerProvider.future);
      final controller = studio.read(videoStudioControllerProvider.notifier);
      await controller.setInput(input);
      controller.setEnhanceVideo(true);
      if (mode.contains('resize')) {
        controller.setResize(sourceInfo.uprightWidth ~/ 2);
      }
      if (mode.contains('spline')) controller.setEnhanceSpline(true);
      if (mode.contains('speed')) controller.setSpeed(0.8);
      if (mode.contains('cut') &&
          !controller.addCutSegment(
            sourceInfo.durationMs ~/ 3,
            sourceInfo.durationMs * 2 ~/ 3,
          )) {
        throw StateError('Could not add requested cut');
      }
      if (!gpu) controller.setUseCpuForVideoEnhancement(true);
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
      watch.start();
      final success = switch (action) {
        'apply' => await controller.applyVideoEdits(),
        'gif' => await controller.makeGif(),
        'mp4' => await controller.exportVideo(format: ExportVideoFormat.mp4),
        _ => await controller.exportVideo(format: ExportVideoFormat.webm),
      };
      subscription.close();
      final state = studio.read(videoStudioControllerProvider).requireValue;
      final output = action == 'apply' || action == 'gif'
          ? state.sourceFile
          : exporter.output;
      if ((action == 'apply' || action == 'gif') && !success) {
        throw StateError('$action failed: ${state.error} ${state.errorDetail}');
      }
      if (output == null ||
          !phases.contains(gpu ? 'gpu' : 'cpu') ||
          (gpu && phases.contains('cpu'))) {
        throw StateError('$action did not complete on requested backend');
      }
      final info = action == 'apply' || action == 'gif'
          ? await ffmpeg.probe(output)
          : exporter.info;
      watch.stop();
      if (artifact != null && (action == 'apply' || action == 'gif')) {
        await output.copy(artifact.path);
      }
      final attempt = traces
          .where((event) => event['stage'] == 'attempt-start')
          .lastOrNull;
      final details = attempt?['details'] as Map<String, Object?>?;
      final expectedWidth = details?['outputWidth'] ?? sourceInfo.uprightWidth;
      final expectedHeight =
          details?['outputHeight'] ?? sourceInfo.uprightHeight;
      if (info == null ||
          (info.width != expectedWidth ||
              info.height != expectedHeight ||
              info.hasAudio != (action != 'gif' && sourceInfo.hasAudio))) {
        throw StateError(
          '$action output differs from source geometry or audio',
        );
      }
      results[action] = {
        'elapsedMs': watch.elapsedMilliseconds,
        'phases': phases.toList(),
        'width': info.width,
        'height': info.height,
        'durationMs': info.durationMs,
        'audio': info.hasAudio,
        if (runner != null) 'trace': traces,
        if (traceRgb) 'rgbSha256': rgb,
      };
      await report.writeAsString(
        jsonEncode({'inProgress': true, 'actions': results}),
        flush: true,
      );
      controller.clear();
    } finally {
      studio.dispose();
    }
  }
  return results;
}

Future<List<VideoExecutionProfile>> _readProfiles(String path) async {
  final values = jsonDecode(await File(path).readAsString()) as List;
  return [
    for (final profile in values.cast<Map<String, Object?>>())
      VideoExecutionProfile(
        key: (
          modelHash: profile['modelHash'] as String,
          runtimeHash: profile['runtimeHash'] as String,
          device: VideoModelDevice.values.byName(profile['device'] as String),
          gpuDriver: profile['gpuDriver'] as String? ?? '',
          width: profile['width'] as int,
          height: profile['height'] as int,
          hardware: (
            cpuClass: profile['cpuClass'] as String,
            physicalCores: profile['physicalCores'] as int,
            logicalCores: profile['logicalCores'] as int,
          ),
          intraOpThreads: profile['intraOpThreads'] as int,
          sessions: profile['sessions'] as int,
          lookahead: profile['lookahead'] as bool,
        ),
        peakCommitBytes: profile['peakCommitBytes'] as int,
        remainingDemandBytes: profile['remainingDemandBytes'] as int,
        gpuDemandBytes: profile['gpuDemandBytes'] as int,
        timeRatioToBestSerial: (profile['timeRatioToBestSerial'] as num)
            .toDouble(),
      ),
  ];
}
