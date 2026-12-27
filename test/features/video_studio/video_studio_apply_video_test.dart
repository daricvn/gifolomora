import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/providers.dart';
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
        ..nextProbeResult =
            const MediaInfo(durationMs: 1000, width: 320, height: 240);
      export = FakeExportService();
      c = ProviderContainer(overrides: [
        ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
        exportServiceProvider.overrideWithValue(export),
        recentsServiceProvider.overrideWithValue(FakeRecentsService()),
      ]);
    });

    tearDown(() => c.dispose());

    test('applyVideoEdits with nothing pending returns false', () async {
      final ctrl = await loadVideo();
      final ok = await ctrl.applyVideoEdits();
      expect(ok, isFalse);
      expect(_state(c).editsApplied, isFalse);
    });

    test('applyVideoEdits bakes edits, swaps preview, sets editsApplied',
        () async {
      final ctrl = await loadVideo();
      ctrl.setResize(160); // targetWidth set → hasEdits

      final ok = await ctrl.applyVideoEdits();

      expect(ok, isTrue);
      expect(_state(c).editsApplied, isTrue);
      expect(_state(c).sourceFile!.path, equals('/fake/output.mp4'));
      // Baked → layers reset so a later export does not double-apply.
      expect(_state(c).targetWidth, isNull);
    });

    test('Export after Apply saves the baked file without re-encoding',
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
    });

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

    test('changing an option after Apply clears editsApplied (re-encodes)',
        () async {
      final ctrl = await loadVideo();
      ctrl.setResize(160);
      await ctrl.applyVideoEdits();
      expect(_state(c).editsApplied, isTrue);

      ctrl.setSpeed(2.0); // any option change clears the applied flag
      expect(_state(c).editsApplied, isFalse);
    });

    test('apply with cut segment is not a no-op (encode runs, editsApplied set)',
        () async {
      // Source must be long enough that cut leaves ≥ 1000ms kept.
      backend.nextProbeResult =
          const MediaInfo(durationMs: 5000, width: 320, height: 240);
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
    });
  });
}
