import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fakes.dart';

void main() {
  const info = MediaInfo(durationMs: 20000, width: 321, height: 241);
  test('pending enhancement enables Apply without changing Compare', () {
    final source = File('/video.mp4');
    final base = VideoStudioState(
      inputFile: source,
      sourceFile: source,
      sourceInfo: info,
    );
    final enhanced = base.copyWith(enhanceVideo: true);
    expect(base.enhanceVideo, isFalse);
    expect(enhanced.hasPendingApply, isTrue);
    expect(enhanced.hasComparableEdit, isFalse);
    expect(enhanced.isToolEdited(StudioTool.resize), isTrue);
    expect(enhanced.enhancedVideoTargetWidth, 321);
    expect(enhanced.enhancedVideoTargetHeight, 241);
    expect(enhanced.targetWidth, isNull);
    expect(enhanced.copyWith(enhanceVideo: false).targetWidth, isNull);
  });

  test('AI Original Size keeps odd dimensions after crop and rotation', () {
    const state = VideoStudioState(
      sourceInfo: info,
      cropNormalized: Rect.fromLTWH(0, 0, 0.5, 1),
      rotationQuarterTurns: 1,
      enhanceVideo: true,
    );
    expect(state.enhancedVideoTargetWidth, 241);
    expect(state.enhancedVideoTargetHeight, 161);
    expect(state.enhancedGifTargetWidth, 241);
    expect(state.enhancedGifTargetHeight, 161);
  });

  test('4K video offers enhancement and prompts for retained trims', () {
    const source = VideoStudioState(
      sourceInfo: MediaInfo(durationMs: 660000, width: 3840, height: 2160),
      enhanceVideo: true,
    );
    expect(source.supportsEnhancement, isTrue);
    expect(source.enhancementNeedsTrim, isTrue);
    final trimmed = source.copyWith(trimEndMs: 5000);
    expect(trimmed.enhancementNeedsTrim, isFalse);
    expect(
      (trimmed.enhancedVideoTargetWidth, trimmed.enhancedVideoTargetHeight),
      (1920, 1080),
    );
  });

  test('rotated crop, codec rounding and GIF cap derive one target', () {
    const state = VideoStudioState(
      sourceInfo: info,
      cropNormalized: Rect.fromLTWH(0, 0, 0.5, 1),
      rotationQuarterTurns: 1,
      enhanceVideo: true,
      targetWidth: 1001,
    );
    expect(state.rotatedCropWidth, 241);
    expect(state.rotatedCropHeight, 161);
    expect(state.enhancedVideoTargetWidth, 1000);
    expect(state.enhancedVideoTargetHeight, 668);
    expect(state.enhancedGifTargetWidth, 1000);
    final capped = state.copyWith(targetWidth: 1200);
    expect(capped.enhancedGifTargetWidth, 1080);
    expect(
      capped.copyWith(forceOriginalGifWidth: true).enhancedGifTargetWidth,
      1200,
    );
    final smaller = state.copyWith(targetWidth: 120);
    expect(smaller.enhancedVideoTargetWidth, 120);
    expect(smaller.enhancedVideoTargetHeight, 80);
  });

  test('GIF cap can shrink enhanced output below its original size', () {
    const source = MediaInfo(durationMs: 30000, width: 1000, height: 500);
    const state = VideoStudioState(sourceInfo: source, enhanceVideo: true);
    expect(state.enhancedVideoTargetWidth, 1000);
    expect(state.enhancedGifTargetWidth, 800);
    expect(state.enhancedGifTargetHeight, 400);
    expect(
      state.copyWith(forceOriginalGifWidth: true).enhancedGifTargetWidth,
      800,
    );
  });

  test('enhanced output fits 1080p in either orientation', () {
    const landscape = VideoStudioState(
      sourceInfo: MediaInfo(durationMs: 1000, width: 640, height: 360),
      enhanceVideo: true,
      targetWidth: 3000,
    );
    expect(
      (landscape.enhancedVideoTargetWidth, landscape.enhancedVideoTargetHeight),
      (1920, 1080),
    );
    final portrait = landscape.copyWith(rotationQuarterTurns: 1);
    expect(
      (portrait.enhancedVideoTargetWidth, portrait.enhancedVideoTargetHeight),
      (1080, 1920),
    );
    final resized = landscape.copyWith(targetWidth: 1280);
    expect(
      (resized.enhancedVideoTargetWidth, resized.enhancedVideoTargetHeight),
      (1280, 720),
    );
    final fourThree = landscape.copyWith(sourceInfo: info);
    expect(fourThree.enhancementMaxWidth, 1438);
  });

  test('capability gates settings and new input resets them', () async {
    SharedPreferences.setMockInitialValues({});
    final backend = FakeFfmpegBackend()..nextProbeResult = info;
    final container = ProviderContainer(
      overrides: [
        videoEnhancementAvailableProvider.overrideWithValue(true),
        ffmpegServiceProvider.overrideWithValue(FakeFfmpegService(backend)),
        recentsServiceProvider.overrideWithValue(FakeRecentsService()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(videoStudioControllerProvider.future);
    final ctrl = container.read(videoStudioControllerProvider.notifier);
    await ctrl.setInput(File('/a.mp4'));
    ctrl.setEnhanceVideo(true);
    ctrl.setUseCpuForVideoEnhancement(true);
    expect(
      container.read(videoStudioControllerProvider).value!.enhanceVideo,
      isTrue,
    );
    expect(await ctrl.applyVideoEdits(), isFalse);
    expect(await ctrl.exportVideo(), isFalse);
    expect(await ctrl.exportVideo(format: ExportVideoFormat.original), isFalse);
    expect(await ctrl.makeGif(), isFalse);
    expect(backend.runCount, 0);
    expect(
      container.read(videoStudioControllerProvider).value!.error,
      videoEnhancementUnavailableError,
    );
    await ctrl.setInput(File('/b.mp4'));
    expect(
      container.read(videoStudioControllerProvider).value!.enhanceVideo,
      isFalse,
    );
    expect(
      container
          .read(videoStudioControllerProvider)
          .value!
          .useCpuForVideoEnhancement,
      isFalse,
    );
    await ctrl.setInput(File('/c.gif'));
    ctrl.setEnhanceVideo(true);
    expect(
      container.read(videoStudioControllerProvider).value!.enhanceVideo,
      isFalse,
    );
  });
}
