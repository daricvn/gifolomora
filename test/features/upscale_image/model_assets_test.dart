import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/model_runner.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final model in UpscaleModel.values) {
    for (final corrupt in [false, true]) {
      test(
        '$model checks the correct asset and rejects ${corrupt ? "corrupt" : "missing"} weights',
        () async {
          final job = await Directory.systemTemp.createTemp(
            'upscale-asset-test-',
          );
          final runner = ModelRunner();
          final paths = <String>[];
          messenger.setMockMessageHandler('flutter/assets', (data) async {
            paths.add(
              String.fromCharCodes(
                data!.buffer.asUint8List(
                  data.offsetInBytes,
                  data.lengthInBytes,
                ),
              ),
            );
            return corrupt ? ByteData(128) : null;
          });
          try {
            final output = File('${job.path}/output.rgba');
            await expectLater(
              runner.enhance(
                '${job.path}/input.rgba',
                output.path,
                const ImageSize(1, 1),
                model,
                () => false,
              ),
              throwsA(UpscaleProblem.modelUnavailable),
            );
            expect(paths, [
              model == UpscaleModel.photoM
                  ? 'assets/models/4xLocalSRPhoto_PULSE-96x12.onnx'
                  : 'assets/models/4xLocalSRIllustration_PULSE-64x8.onnx',
            ]);
            expect(await output.exists(), isFalse);
          } finally {
            messenger.setMockMessageHandler('flutter/assets', null);
            await runner.close();
            await job.delete(recursive: true);
          }
        },
        skip:
            !ModelRunner.enabled || !Platform.isWindows && !Platform.isAndroid,
      );
    }
  }
}
