// Opt-in integration checks against the same shim and runtime shipped with
// the Windows runner. Set GM_SHIM_DLL_PATH and put its directory on PATH.
// Model tests also need UPSCALE_NATIVE_DLL_PATH and UPSCALE_ORT_DLL_PATH.
// Set UPSCALE_PIPELINE_BENCHMARK=1 to run the optional timing probe. Set
// UPSCALE_BENCHMARK_WIDTH and UPSCALE_BENCHMARK_HEIGHT (default 256), and
// UPSCALE_BENCHMARK_REPEATS (default 15).
// This measures the Flutter test runner with the selected DLLs, not a release
// application; use release application timings for the performance gate.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/upscale/model_runner.dart';
import 'package:gifolomora/core/services/upscale/upscale_engine.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final shim = Platform.environment['GM_SHIM_DLL_PATH'];
  final available =
      Platform.isWindows && shim != null && File(shim).existsSync();
  final models =
      available &&
      ModelRunner.enabled &&
      Platform.environment.containsKey('UPSCALE_NATIVE_DLL_PATH') &&
      Platform.environment.containsKey('UPSCALE_ORT_DLL_PATH');
  group('Windows offline still-image pipeline', skip: !available, () {
    late Directory job;
    late StillImageEngine engine;
    setUp(() async {
      job = await Directory.systemTemp.createTemp('upscale-windows-');
      final backend = FfmpegDllBackend(dllPath: shim!);
      engine = StillImageEngine(
        FfmpegService(backend, TempFileService()),
        runner: ModelRunner(),
      );
      addTearDown(() async {
        await engine.close();
        backend.dispose();
        await job.delete(recursive: true);
      });
    });

    img.Image fixture(int width, int height) {
      final source = img.Image(width: width, height: height, numChannels: 4);
      for (final pixel in source) {
        final value = switch (pixel.x - width ~/ 2) {
          < -1 => 64,
          -1 => 80,
          0 => 156,
          _ => 172,
        };
        pixel.setRgba(value, value, value, pixel.y < 4 ? pixel.y * 55 : 255);
      }
      return source;
    }

    Future<img.Image> run(
      List<int> bytes,
      String ext,
      UpscaleOptions options,
    ) async {
      final input = File(p.join(job.path, 'input.$ext'));
      await input.writeAsBytes(bytes);
      final result = await engine.process(
        input.path,
        job.path,
        options,
        () => false,
      );
      expect(await input.readAsBytes(), bytes);
      final decoded = img.decodeImage(await File(result.path!).readAsBytes())!;
      expect(ImageSize(decoded.width, decoded.height), result.plan.target);
      if (ext == 'webp') {
        expect(result.extension, 'png');
        expect(result.fallback, UpscaleFallback.encoder);
      } else {
        expect(result.extension, ext);
      }
      return decoded;
    }

    test(
      'JPEG quality revisions retain detail and match direct export bytes',
      () async {
        final source = img.Image(width: 97, height: 65, numChannels: 3);
        for (final pixel in source) {
          pixel.setRgb(
            (pixel.x * 53 + pixel.y * 19) % 256,
            (pixel.x * 7 + pixel.y * 47) % 256,
            (pixel.x * 23 + pixel.y * 11) % 256,
          );
        }
        final input = File(p.join(job.path, 'source.png'));
        final sourceBytes = img.encodePng(source);
        await input.writeAsBytes(sourceBytes);
        const high = UpscaleOptions(
          outputFormat: UpscaleOutputFormat.jpeg,
          jpegQuality: 100,
        );
        final low = high.copyWith(jpegQuality: 70);
        final prepared = await engine.prepare(
          input.path,
          job.path,
          high,
          () => false,
        );
        final first = await engine.finish(
          prepared,
          low,
          p.join(job.path, 'low'),
          const PreviewRevision(1),
          () => false,
        );
        final second = await engine.finish(
          prepared,
          high,
          p.join(job.path, 'high'),
          const PreviewRevision(2),
          () => false,
        );
        final direct = await engine.process(
          input.path,
          job.path,
          high,
          () => false,
        );
        final highBytes = await File(second.path).readAsBytes();
        expect(second.outputBytes, greaterThan(first.outputBytes));
        expect(await File(direct.path!).readAsBytes(), highBytes);
        final reference = img.decodePng(
          await File(p.join(job.path, 'finished-pixels.png')).readAsBytes(),
        )!;
        int error(img.Image result) {
          var sum = 0;
          for (final pixel in result) {
            final expected = reference.getPixel(pixel.x, pixel.y);
            sum +=
                (pixel.r - expected.r).abs().toInt() +
                (pixel.g - expected.g).abs().toInt() +
                (pixel.b - expected.b).abs().toInt();
          }
          return sum;
        }

        expect(
          error(img.decodeJpg(highBytes)!),
          lessThan(error(img.decodeJpg(await File(first.path).readAsBytes())!)),
        );
        expect(await input.readAsBytes(), sourceBytes);
      },
    );

    test(
      'Sharpen increases contrast, preserves flat pixels and exact alpha',
      () async {
        final source = fixture(33, 25);
        final output = await run(
          img.encodePng(source),
          'png',
          const UpscaleOptions(
            method: UpscaleMethod.sharpen,
            size: KeepOriginal(),
          ),
        );
        expect(
          output.getPixel(16, 12).r - output.getPixel(15, 12).r,
          greaterThan(76),
        );
        expect(output.getPixel(5, 12).r, closeTo(64, 2));
        for (final pixel in source) {
          expect(output.getPixel(pixel.x, pixel.y).a, pixel.a);
        }
      },
    );

    for (final method in UpscaleMethod.values) {
      for (final model
          in method == UpscaleMethod.model
              ? UpscaleModel.values
              : const [UpscaleModel.photoM]) {
        test(
          '$method $model reopens each format at every permitted size',
          () async {
            final source = fixture(33, 25);
            for (final size in const [
              KeepOriginal(),
              Multiply(2),
              Multiply(3),
              Multiply(4),
              FitWithin(53, 57),
            ]) {
              final config = UpscaleOptions(
                method: method,
                model: model,
                size: size,
              );
              if (!config.valid) continue;
              await run(img.encodePng(source), 'png', config);
              await run(img.encodeJpg(source), 'jpg', config);
              await run(
                img.encodeBmp(source.convert(numChannels: 3)),
                'bmp',
                config,
              );
              await run(
                base64Decode(
                  'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
                ),
                'webp',
                config,
              );
            }
          },
          skip: !available || (method == UpscaleMethod.model && !models),
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }
    }

    for (final model in UpscaleModel.values) {
      test(
        'opaque 512px $model preview matches direct export',
        () async {
          final input = File(p.join(job.path, 'opaque.png'));
          final source = img.Image(width: 512, height: 512, numChannels: 3);
          for (final pixel in source) {
            pixel.setRgb(
              pixel.x % 256,
              pixel.y % 256,
              (pixel.x ^ pixel.y) % 256,
            );
          }
          await input.writeAsBytes(img.encodePng(source));
          final options = UpscaleOptions(
            method: UpscaleMethod.model,
            model: model,
            size: const Multiply(2),
            outputFormat: UpscaleOutputFormat.png,
            modelStrength: 100,
            sharpen: false,
          );
          final prepared = await engine.prepare(
            input.path,
            job.path,
            options,
            () => false,
          );
          final preview = await engine.finish(
            prepared,
            options,
            p.join(job.path, 'preview'),
            const PreviewRevision(1),
            () => false,
          );
          final directJob = await Directory(
            p.join(job.path, 'direct'),
          ).create();
          final direct = await engine.process(
            input.path,
            directJob.path,
            options,
            () => false,
          );
          expect(direct.actual, const ImageSize(1024, 1024));
          expect(
            await File(direct.path!).readAsBytes(),
            await File(preview.path).readAsBytes(),
          );
        },
        skip: !models,
        timeout: const Timeout(Duration(minutes: 3)),
      );

      test(
        'pipeline timing probe $model',
        () async {
          final width = int.parse(
            Platform.environment['UPSCALE_BENCHMARK_WIDTH'] ?? '256',
          );
          final height = int.parse(
            Platform.environment['UPSCALE_BENCHMARK_HEIGHT'] ?? '256',
          );
          final repeats = int.parse(
            Platform.environment['UPSCALE_BENCHMARK_REPEATS'] ?? '15',
          );
          expect(width, inInclusiveRange(1, 1024));
          expect(height, inInclusiveRange(1, 1024));
          expect(repeats, greaterThan(0));
          final source = img.Image(
            width: width,
            height: height,
            numChannels: 4,
          );
          for (final pixel in source) {
            pixel.setRgba(
              (pixel.x * 53 + pixel.y * 19) % 256,
              (pixel.x * 7 + pixel.y * 47) % 256,
              (pixel.x * 23 + pixel.y * 11) % 256,
              255,
            );
          }
          final input = File(p.join(job.path, 'benchmark-input.png'));
          await input.writeAsBytes(img.encodePng(source));
          final options = UpscaleOptions(
            method: UpscaleMethod.model,
            model: model,
            size: const Multiply(2),
            outputFormat: UpscaleOutputFormat.png,
            modelStrength: 100,
            sharpen: false,
          );
          final timesUs = <int>[];
          int? outputBytes;
          for (var i = 0; i <= repeats; i++) {
            final owner = await Directory(p.join(job.path, 'run-$i')).create();
            final watch = Stopwatch()..start();
            final result = await engine.process(
              input.path,
              owner.path,
              options,
              () => false,
            );
            watch.stop();
            expect(result.path, isNotNull);
            expect(result.actual, ImageSize(width * 2, height * 2));
            expect(result.extension, 'png');
            expect(result.outputBytes, greaterThan(0));
            outputBytes ??= result.outputBytes;
            final bytes = await File(result.path!).readAsBytes();
            final decoded = img.decodePng(bytes);
            expect(decoded, isNotNull);
            expect(decoded!.width, width * 2);
            expect(decoded.height, height * 2);
            timesUs.add(watch.elapsedMicroseconds);
          }
          stdout.writeln(
            jsonEncode({
              'probe': 'windows_pipeline',
              'model': model.name,
              'width': width,
              'height': height,
              'first_us': timesUs.first,
              'repeated_us': timesUs.sublist(1),
              'output_bytes': outputBytes,
            }),
          );
        },
        skip:
            !models ||
            Platform.environment['UPSCALE_PIPELINE_BENCHMARK'] != '1',
        timeout: const Timeout(Duration(minutes: 30)),
      );
    }

    test('hidden RGB does not tint transparent edges', () async {
      final source = fixture(35, 29);
      for (final pixel in source) {
        if (pixel.x < 12) {
          pixel.setRgba(255, 0, 0, 0);
        } else {
          pixel.setRgba(0, 224, 0, 255);
        }
      }
      final output = await run(
        img.encodePng(source),
        'png',
        const UpscaleOptions(),
      );
      expect(output.any((p) => p.a > 32 && p.a < 223), isTrue);
      for (final background in [0, 255]) {
        for (final pixel in output.where((p) => p.a > 32 && p.a < 223)) {
          final alpha = pixel.a / 255;
          final backgroundPart = background * (1 - alpha);
          expect(pixel.r * alpha + backgroundPart, closeTo(backgroundPart, 5));
          expect(
            pixel.g * alpha + backgroundPart,
            closeTo(224 * alpha + backgroundPart, 6),
          );
        }
      }
    });

    test('runtime stops between tiles and frees the session', () async {
      final runner = ModelRunner();
      final input = File(p.join(job.path, 'in.rgba'));
      final output = File(p.join(job.path, 'out.rgba'));
      final image = fixture(521, 259);
      await input.writeAsBytes(image.getBytes(order: img.ChannelOrder.rgba));
      try {
        // Output is allocated by the native call before running the first tile.
        await expectLater(
          runner.enhance(
            input.path,
            output.path,
            const ImageSize(521, 259),
            UpscaleModel.photoM,
            output.existsSync,
          ),
          throwsA(UpscaleProblem.cancelled),
        );
        expect(File('${output.path}.cancel').existsSync(), isFalse);
        await output.delete();
      } finally {
        await runner.close();
      }
    }, skip: !models);

    for (final model in UpscaleModel.values) {
      test(
        '$model restores oriented alpha after native 4× and Lanczos',
        () async {
          final source = fixture(321, 197);
          final output = await run(
            img.encodePng(source),
            'png',
            UpscaleOptions(
              method: UpscaleMethod.model,
              model: model,
              size: const KeepOriginal(),
            ),
          );
          for (final pixel in source) {
            expect(output.getPixel(pixel.x, pixel.y).a, pixel.a);
          }
          await run(
            img.encodePng(source),
            'png',
            UpscaleOptions(method: UpscaleMethod.model, model: model),
          );
        },
        skip: !models,
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }
  });
}
