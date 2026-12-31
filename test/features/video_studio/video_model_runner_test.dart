import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

void main() {
  const window = 9;
  test('pads short window with last planar RGB frame', () {
    final padded = padVideoWindow(
      [
        Float32List.fromList([1, 2, 3]),
        Float32List.fromList([4, 5, 6]),
      ],
      3,
      windowSize: window,
    );
    expect(padded.length, window * 3);
    expect(padded.sublist(0, 6), [1, 2, 3, 4, 5, 6]);
    for (var i = 2; i < window; i++) {
      expect(padded.sublist(i * 3, i * 3 + 3), [4, 5, 6]);
    }
  });

  test('rejects malformed windows', () {
    expect(
      () => padVideoWindow([], 3, windowSize: window),
      throwsArgumentError,
    );
    expect(
      () => padVideoWindow([Float32List(2)], 3, windowSize: window),
      throwsArgumentError,
    );
    expect(
      () => padVideoWindow(
        List.generate(window + 1, (_) => Float32List(3)),
        3,
        windowSize: window,
      ),
      throwsArgumentError,
    );
  });

  test('preserves complete windows', () {
    final frames = List.generate(
      window,
      (i) => Float32List.fromList([i.toDouble()]),
    );
    expect(
      padVideoWindow(frames, 1, windowSize: window),
      List.generate(window, (i) => i.toDouble()),
    );
  });
  test('selects the longer window below 480p in either orientation', () {
    expect(videoEnhancementUsesLongWindow(854, 479), isTrue);
    expect(videoEnhancementUsesLongWindow(479, 854), isTrue);
    expect(videoEnhancementUsesLongWindow(853, 480), isFalse);
    expect(videoEnhancementUsesLongWindow(480, 853), isFalse);
    expect(videoEnhancementUsesLongWindow(1280, 360), isTrue);
    expect(videoEnhancementUsesLongWindow(1280, 720), isFalse);
  });
  test('unqualified GPU reports unavailable', () async {
    await expectLater(
      VideoModelRunner.open('', device: VideoModelDevice.gpu),
      throwsA(isA<VideoGpuUnavailable>()),
    );
  }, skip: VideoModelRunner.hasVerifiedGpu());
}
