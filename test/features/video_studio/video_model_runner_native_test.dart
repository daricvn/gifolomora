import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

void main() {
  final model = Platform.environment['VIDEO_MODEL_SMOKE_PATH'];
  test(
    'native worker keeps session across windows and discards tail padding',
    () async {
      final runner = await VideoModelRunner.open(model!);
      try {
        const width = 8;
        const height = 8;
        final frames = List.generate(
          runner.windowSize,
          (i) => Float32List.fromList(
            List.generate(width * height * 3, (j) => (i + j % 5) / 20),
          ),
        );
        final full = await runner.enhanceWindow(
          width: width,
          height: height,
          frames: frames,
          cancelled: () => false,
        );
        expect(runner.windowSize, 9);
        expect(full.length, runner.windowSize);
        expect(
          full.every((frame) => frame.length == width * height * 3 * 16),
          isTrue,
        );
        expect(
          full.every((frame) => frame.every((value) => value.isFinite)),
          isTrue,
        );
        final tail = await runner.enhanceWindow(
          width: width,
          height: height,
          frames: frames.take(2).toList(),
          cancelled: () => false,
        );
        expect(tail.length, 2);
        expect(
          tail.every((frame) => frame.length == width * height * 3 * 16),
          isTrue,
        );
        expect(
          tail.every((frame) => frame.every((value) => value.isFinite)),
          isTrue,
        );
        await expectLater(
          runner.enhanceWindow(
            width: width,
            height: height,
            frames: frames.take(1).toList(),
            cancelled: () => true,
          ),
          throwsA(isA<VideoInferenceCancelled>()),
        );
      } finally {
        await runner.close();
      }
      await runner.close();
    },
    skip: model == null
        ? 'Set VIDEO_MODEL_SMOKE_PATH and UPSCALE_NATIVE_DLL_PATH'
        : false,
  );

  test(
    'qualified DirectML matches CPU on a padded nine-frame window',
    () async {
      const width = 17;
      const height = 13;
      final frames = List.generate(
        3,
        (i) => Float32List.fromList(
          List.generate(width * height * 3, (j) => ((i + j) % 13) / 13),
        ),
      );
      final cpu = await VideoModelRunner.open(model!);
      addTearDown(cpu.close);
      final gpu = await VideoModelRunner.open(
        model,
        device: VideoModelDevice.gpu,
      );
      addTearDown(gpu.close);
      final expected = await cpu.enhanceWindow(
        width: width,
        height: height,
        frames: frames,
        cancelled: () => false,
      );
      final actual = await gpu.enhanceWindow(
        width: width,
        height: height,
        frames: frames,
        cancelled: () => false,
      );
      expect(actual.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        expect(actual[i].length, expected[i].length);
        var maxError = 0.0;
        for (var j = 0; j < expected[i].length; j++) {
          final error = (expected[i][j] - actual[i][j]).abs();
          expect(error.isFinite, isTrue);
          if (error > maxError) maxError = error;
        }
        expect(maxError, lessThan(0.0001));
      }
    },
    skip: model == null || !VideoModelRunner.hasVerifiedGpu(),
  );
  test(
    'fifteen-frame model opens with its own window size and accepts a padded tail',
    () async {
      final path = File('assets/models/nanovsr_226k_t15.onnx').absolute.path;
      for (final device in [
        VideoModelDevice.cpu,
        if (VideoModelRunner.hasVerifiedGpu()) VideoModelDevice.gpu,
      ]) {
        final runner = await VideoModelRunner.open(path, device: device);
        try {
          expect(runner.windowSize, 15);
          final output = await runner.enhanceWindow(
            width: 8,
            height: 8,
            frames: [Float32List(8 * 8 * 3)],
            cancelled: () => false,
          );
          expect(output, hasLength(1));
          expect(output.single, hasLength(32 * 32 * 3));
        } finally {
          await runner.close();
        }
      }
    },
    skip: model == null,
  );
}
