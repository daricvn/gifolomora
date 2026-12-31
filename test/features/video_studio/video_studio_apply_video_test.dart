import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fakes.dart';

VideoStudioState _state(ProviderContainer c) =>
    c.read(videoStudioControllerProvider).value!;

class _BlockingProbeBackend extends FakeFfmpegBackend {
  Completer<MediaInfo?>? bakedProbe;
  final probingBakedFile = Completer<void>();

  @override
  Future<MediaInfo?> probe(String inputPath) async {
    final pending = bakedProbe;
    if (pending != null && inputPath == '/fake/output.mp4') {
      probingBakedFile.complete();
      return pending.future;
    }
    return super.probe(inputPath);
  }
}

class _EnhancementRunner implements VideoEnhancementJobRunner {
  final outputs = <VideoEnhancementOutput>[];
  bool? forceCpu;
  VideoEnhancementTier? tier;
  bool? spline;

  @override
  Future<Result<File, FfmpegError>> run({
    required VideoStudioState edits,
    required VideoEnhancementOutput output,
    required bool forceCpu,
    VideoEnhancementTier tier = VideoEnhancementTier.cpu,
    bool enhanceSpline = false,
    required void Function(FfmpegProgress) onProgress,
  }) async {
    outputs.add(output);
    this.forceCpu = forceCpu;
    this.tier = tier;
    spline = enhanceSpline;
    return Ok(File('/fake/output.mp4'));
  }

  @override
  Future<void> cancel() async {}
}

class _BlockingEnhancementRunner implements VideoEnhancementJobRunner {
  final started = Completer<void>();
  final result = Completer<Result<File, FfmpegError>>();
  var cancelled = false;

  @override
  Future<Result<File, FfmpegError>> run({
    required VideoStudioState edits,
    required VideoEnhancementOutput output,
    required bool forceCpu,
    VideoEnhancementTier tier = VideoEnhancementTier.cpu,
    bool enhanceSpline = false,
    required void Function(FfmpegProgress) onProgress,
  }) {
    started.complete();
    return result.future;
  }

  @override
  Future<void> cancel() async {
    cancelled = true;
  }
}

class _TrackingFfmpegService extends FakeFfmpegService {
  _TrackingFfmpegService(super.backend);
  final cleaned = <String>[];
  @override
  Future<void> cleanJobAt(String jobDir) async {
    cleaned.add(jobDir);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('VideoStudio — Apply / Export (video stage)', () {
    late _BlockingProbeBackend backend;
    late FakeExportService export;
    late ProviderContainer c;

    Future<VideoStudioController> loadVideo() async {
      await c.read(videoStudioControllerProvider.future);
      final ctrl = c.read(videoStudioControllerProvider.notifier);
      await ctrl.setInput(File('/input.mp4'));
      return ctrl;
    }

    setUp(() {
      backend = _BlockingProbeBackend()
        ..nextResult = Ok(File('/fake/output.mp4'))
        ..nextProbeResult = const MediaInfo(
          durationMs: 1000,
          width: 320,
          height: 240,
        );
      export = FakeExportService();
      c = ProviderContainer(
        overrides: [
          ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
          exportServiceProvider.overrideWithValue(export),
          recentsServiceProvider.overrideWithValue(FakeRecentsService()),
        ],
      );
    });

    tearDown(() => c.dispose());

    test(
      'enhancement Apply bakes once and later export reuses source',
      () async {
        final runner = _EnhancementRunner();
        c.dispose();
        c = ProviderContainer(
          overrides: [
            ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
            exportServiceProvider.overrideWithValue(export),
            recentsServiceProvider.overrideWithValue(FakeRecentsService()),
            videoEnhancementAvailableProvider.overrideWithValue(true),
            videoEnhancementJobRunnerProvider.overrideWithValue(runner),
            videoSplineAvailableProvider.overrideWithValue(true),
          ],
        );
        final ctrl = await loadVideo();
        ctrl.setEnhanceVideo(true);
        ctrl.setEnhanceSpline(true);
        ctrl.setUseCpuForVideoEnhancement(true);
        expect(await ctrl.applyVideoEdits(), isTrue);
        expect(runner.outputs, [VideoEnhancementOutput.apply]);
        expect(runner.forceCpu, isTrue);
        expect(runner.tier, VideoEnhancementTier.cpu);
        expect(runner.spline, isTrue);
        expect(_state(c).enhancementBaked, isTrue);
        expect(_state(c).enhanceVideo, isFalse);
        expect(_state(c).enhanceSpline, isFalse);
        expect(await ctrl.exportVideo(), isTrue);
        expect(runner.outputs, hasLength(1));
      },
    );

    test('enhancement routes each direct output through one job', () async {
      final runner = _EnhancementRunner();
      c.dispose();
      c = ProviderContainer(
        overrides: [
          ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
          exportServiceProvider.overrideWithValue(export),
          recentsServiceProvider.overrideWithValue(FakeRecentsService()),
          videoEnhancementAvailableProvider.overrideWithValue(true),
          videoEnhancementJobRunnerProvider.overrideWithValue(runner),
        ],
      );
      final ctrl = await loadVideo();
      ctrl.setEnhanceVideo(true);
      ctrl.setResize(160);
      expect(
        await ctrl.exportVideo(format: ExportVideoFormat.original),
        isFalse,
      );
      expect(await ctrl.exportVideo(), isTrue);
      expect(await ctrl.exportVideo(format: ExportVideoFormat.webm), isTrue);
      expect(await ctrl.makeGif(), isTrue);
      expect(_state(c).enhancementBaked, isTrue);
      expect(_state(c).enhanceVideo, isFalse);
      expect(runner.outputs, [
        VideoEnhancementOutput.mp4,
        VideoEnhancementOutput.webm,
        VideoEnhancementOutput.gif,
      ]);
      expect(await ctrl.makeWebm(), isTrue);
      expect(_state(c).enhancementBaked, isTrue);
    });

    test('cancel ignores and cleans late enhancement output', () async {
      final runner = _BlockingEnhancementRunner();
      final ffmpeg = _TrackingFfmpegService(backend);
      c.dispose();
      c = ProviderContainer(
        overrides: [
          ffmpegServiceProvider.overrideWithValue(ffmpeg),
          exportServiceProvider.overrideWithValue(export),
          recentsServiceProvider.overrideWithValue(FakeRecentsService()),
          videoEnhancementAvailableProvider.overrideWithValue(true),
          videoEnhancementJobRunnerProvider.overrideWithValue(runner),
          videoSplineAvailableProvider.overrideWithValue(true),
        ],
      );
      final ctrl = await loadVideo();
      ctrl.setEnhanceVideo(true);
      ctrl.setEnhanceSpline(true);
      final pending = ctrl.applyVideoEdits();
      await runner.started.future;
      await ctrl.cancel();
      runner.result.complete(Ok(File('/late/output.mp4')));
      expect(await pending, isFalse);
      expect(runner.cancelled, isTrue);
      expect(ffmpeg.cleaned, contains(File('/late/output.mp4').parent.path));
      expect(_state(c).sourceFile!.path, '/input.mp4');
      expect(_state(c).enhanceVideo, isTrue);
      expect(_state(c).enhanceSpline, isTrue);
    });

    test(
      'larger WebM input can Apply on CPU without a qualified GPU',
      () async {
        final runner = _EnhancementRunner();
        c.dispose();
        c = ProviderContainer(
          overrides: [
            ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
            exportServiceProvider.overrideWithValue(export),
            recentsServiceProvider.overrideWithValue(FakeRecentsService()),
            videoEnhancementJobRunnerProvider.overrideWithValue(runner),
            videoEnhancementGpuVerifiedProvider.overrideWithValue(false),
          ],
        );
        backend.nextProbeResult = const MediaInfo(
          durationMs: 600000,
          width: 719,
          height: 1279,
          hasAudio: true,
        );
        await c.read(videoStudioControllerProvider.future);
        final ctrl = c.read(videoStudioControllerProvider.notifier);
        await ctrl.setInput(File('/input.webm'));
        await c.read(appSettingsProvider.future);
        ctrl.setCrop(const Rect.fromLTWH(0, 0, .5, .5));
        ctrl.setTrimEnd(20000);
        ctrl.setEnhanceVideo(true);
        ctrl.setUseCpuForVideoEnhancement(true);
        expect(_state(c).enhanceVideo, isTrue);
        expect(_state(c).useCpuForVideoEnhancement, isTrue);
        expect(await ctrl.applyVideoEdits(), isTrue);
        expect(runner.tier, VideoEnhancementTier.cpu);
        expect(runner.forceCpu, isTrue);
        expect(runner.outputs, [VideoEnhancementOutput.apply]);
      },
    );

    test(
      'classic Spline edit sharpens large clips and preserves sound',
      () async {
        c.dispose();
        c = ProviderContainer(
          overrides: [
            ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
            exportServiceProvider.overrideWithValue(export),
            recentsServiceProvider.overrideWithValue(FakeRecentsService()),
            videoSplineAvailableProvider.overrideWithValue(true),
            videoEnhancementAvailableProvider.overrideWithValue(false),
          ],
        );
        backend.nextProbeResult = const MediaInfo(
          durationMs: 601000,
          width: 3840,
          height: 2160,
          hasAudio: true,
        );
        final ctrl = await loadVideo();
        ctrl.setEnhanceSpline(true);
        expect(_state(c).originalExportExt, isNull);
        expect(_state(c).hasComparableEdit, isFalse);
        expect(
          await ctrl.exportVideo(format: ExportVideoFormat.original),
          isFalse,
        );
        expect(await ctrl.applyVideoEdits(), isTrue);
        expect(
          backend.lastRunArgs!.join(' '),
          contains('unsharp=5:5:0.25:5:5:0'),
        );
        expect(backend.lastRunArgs, isNot(contains('-an')));
        expect(_state(c).enhanceSpline, isFalse);
        expect(_state(c).hasComparableEdit, isTrue);
        ctrl.setEnhanceSpline(true);
        expect(await ctrl.makeGif(), isTrue);
        expect(
          backend.lastRunArgs!.join(' '),
          contains('unsharp=5:5:0.25:5:5:0'),
        );
        expect(_state(c).enhanceSpline, isFalse);
        ctrl.setEnhanceSpline(true);
        expect(_state(c).enhanceSpline, isFalse);
      },
    );

    test('applyVideoEdits with nothing pending returns false', () async {
      final ctrl = await loadVideo();
      final ok = await ctrl.applyVideoEdits();
      expect(ok, isFalse);
      expect(_state(c).editsApplied, isFalse);
    });

    test(
      'applyVideoEdits bakes edits, swaps preview, sets editsApplied',
      () async {
        final ctrl = await loadVideo();
        ctrl.setResize(160); // targetWidth set → hasEdits

        final ok = await ctrl.applyVideoEdits();

        expect(ok, isTrue);
        expect(_state(c).editsApplied, isTrue);
        expect(_state(c).sourceFile!.path, equals('/fake/output.mp4'));
        // Baked → layers reset so a later export does not double-apply.
        expect(_state(c).targetWidth, isNull);
      },
    );

    test(
      'Export after Apply saves the baked file without re-encoding',
      () async {
        final ctrl = await loadVideo();
        ctrl.setResize(160);
        await ctrl.applyVideoEdits();
        final runsAfterApply = backend.runCount;

        final ok = await ctrl.exportVideo();

        expect(ok, isTrue);
        // Saved the already-baked source, no new encode pass.
        expect(export.savedVideoSource!.path, equals('/fake/output.mp4'));
        expect(backend.runCount, equals(runsAfterApply));
      },
    );

    test(
      'rotation-only Apply keeps original geometry and installs a new baseline',
      () async {
        final ctrl = await loadVideo();
        final original = _state(c).sourceInfo;
        backend.nextProbeResult = const MediaInfo(
          durationMs: 1000,
          width: 240,
          height: 320,
        );
        ctrl.rotateLeft();
        expect(await ctrl.applyVideoEdits(), isTrue);
        expect(backend.lastRunArgs!.join(' '), contains('transpose=cclock'));
        expect(_state(c).rotationQuarterTurns, 0);
        expect(_state(c).rotatedCanvasWidth, 240);
        expect(_state(c).originalMediaInfo, same(original));
        expect(_state(c).originalFile!.path, '/input.mp4');
        ctrl.rotateRight();
        expect(_state(c).hasPendingApply, isTrue);
        ctrl.resetRotation();
        final runs = backend.runCount;
        expect(_state(c).hasComparableEdit, isTrue);
        expect(_state(c).rotationQuarterTurns, 0);
        expect(await ctrl.applyVideoEdits(), isFalse);
        expect(await ctrl.exportVideo(), isTrue);
        expect(backend.runCount, runs);
      },
    );

    test(
      'MP4 and WebM export rotation, and Original is rejected until reset',
      () async {
        final ctrl = await loadVideo();
        ctrl.rotateRight();
        expect(_state(c).originalExportExt, isNull);
        expect(
          await ctrl.exportVideo(format: ExportVideoFormat.original),
          isFalse,
        );
        expect(backend.runCount, 0);
        expect(await ctrl.exportVideo(), isTrue);
        expect(backend.lastRunArgs!.join(' '), contains('transpose=clock'));
        expect(backend.lastRunArgs, isNot(contains('copy')));
        expect(await ctrl.exportVideo(format: ExportVideoFormat.webm), isTrue);
        expect(backend.lastRunArgs!.join(' '), contains('transpose=clock'));
        expect(_state(c).rotationQuarterTurns, 1);

        for (var i = 0; i < 3; i++) {
          ctrl.rotateRight();
        }
        final runs = backend.runCount;
        expect(_state(c).rotationQuarterTurns, 0);
        expect(
          await ctrl.exportVideo(format: ExportVideoFormat.original),
          isTrue,
        );
        expect(export.savedVideoSource!.path, '/input.mp4');
        expect(backend.runCount, runs);
        expect(await ctrl.exportVideo(), isTrue);
        expect(backend.lastRunArgs, contains('copy'));
      },
    );

    test('failed Apply keeps pending rotation', () async {
      final ctrl = await loadVideo();
      ctrl.rotateRight();
      backend.nextResult = const Err(FfmpegError(message: 'encode failed'));
      expect(await ctrl.applyVideoEdits(), isFalse);
      expect(_state(c).rotationQuarterTurns, 1);
      expect(_state(c).sourceFile!.path, '/input.mp4');
      expect(_state(c).hasPendingApply, isTrue);
      expect(_state(c).error, 'encode failed');
    });

    test('cancel after encoding prevents a late bake install', () async {
      final ctrl = await loadVideo();
      ctrl.rotateLeft();
      final result = Completer<MediaInfo?>();
      backend.bakedProbe = result;
      final apply = ctrl.applyVideoEdits();
      await backend.probingBakedFile.future;
      await ctrl.cancel();
      result.complete(backend.nextProbeResult);
      expect(await apply, isFalse);
      expect(_state(c).isProcessing, isFalse);
      expect(_state(c).rotationQuarterTurns, 3);
      expect(_state(c).sourceFile!.path, '/input.mp4');
    });

    test(
      'Make GIF bakes rotated source-space text and uses the rotated width cap',
      () async {
        backend.nextProbeResult = const MediaInfo(
          durationMs: 12000,
          width: 1920,
          height: 1080,
          rotationQuarterTurns: 1,
        );
        final ctrl = await loadVideo();
        ctrl.setCrop(const Rect.fromLTWH(0.1, 0.1, 0.5, 0.75));
        ctrl.rotateRight();
        ctrl.addText();
        ctrl.updateSelectedText(text: 'Turn me');
        expect(await ctrl.makeGif(), isTrue);
        final graph = backend.lastRunArgs!.firstWhere(
          (arg) => arg.contains('drawtext'),
        );
        expect(graph, contains('crop=540:1440:108:192'));
        expect(graph.indexOf('drawtext'), lessThan(graph.indexOf('crop=')));
        expect(graph, contains('transpose=clock'));
        expect(graph, contains('scale=1280:'));
        expect(_state(c).rotationQuarterTurns, 0);
        expect(_state(c).textItems, isEmpty);
        expect(_state(c).originalMediaInfo!.rotationQuarterTurns, 1);
      },
    );

    test('Make GIF keeps unrotated video text editable', () async {
      final ctrl = await loadVideo();
      ctrl.addText();
      ctrl.updateSelectedText(text: 'Editable');
      expect(await ctrl.makeGif(), isTrue);
      expect(backend.lastRunArgs!.join(' '), isNot(contains('drawtext')));
      expect(_state(c).textItems.single.text, 'Editable');
    });

    test(
      'changing an option after Apply clears editsApplied (re-encodes)',
      () async {
        final ctrl = await loadVideo();
        ctrl.setResize(160);
        await ctrl.applyVideoEdits();
        expect(_state(c).editsApplied, isTrue);

        ctrl.setSpeed(2.0); // any option change clears the applied flag
        expect(_state(c).editsApplied, isFalse);
      },
    );

    test(
      'apply with cut segment is not a no-op (encode runs, editsApplied set)',
      () async {
        // Source must be long enough that cut leaves ≥ 1000ms kept.
        backend.nextProbeResult = const MediaInfo(
          durationMs: 5000,
          width: 320,
          height: 240,
        );
        final ctrl = await loadVideo();

        // Cut 1000ms from a 5000ms source → 4000ms kept ≥ 1000ms.
        final ok = ctrl.addCutSegment(1000, 2000);
        expect(ok, isTrue);
        expect(_state(c).hasCut, isTrue);

        final runsBefore = backend.runCount;
        final applied = await ctrl.applyVideoEdits();

        expect(applied, isTrue);
        expect(_state(c).editsApplied, isTrue);
        expect(backend.runCount, greaterThan(runsBefore));
      },
    );
  });
}
