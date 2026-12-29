import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/upscale/upscale_engine.dart';
import 'package:gifolomora/core/services/upscale/upscale_inspector.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:image/image.dart' as img;

class _Backend implements FfmpegBackend {
  List<String>? lastArgs;
  final unavailableEncoders = <String>{};
  bool failEncoderProbe = false;

  @override
  Future<Result<File, FfmpegError>> run(
    List<String> args,
    String outputPath, {
    void Function(FfmpegProgress)? onProgress,
    int? totalFrames,
    int? totalMs,
  }) async {
    lastArgs = args;
    final input = File(args[args.indexOf('-i') + 1]);
    final decoded = img.decodeImage(await input.readAsBytes())!;
    await File(outputPath).writeAsBytes(img.encodePng(decoded));
    return Ok(File(outputPath));
  }

  @override
  Future<MediaInfo?> probe(String inputPath) async => null;
  @override
  Future<bool> supportsEncoder(String encoderName) async {
    if (failEncoderProbe) throw StateError('probe failed');
    return !unavailableEncoders.contains(encoderName);
  }

  @override
  Future<void> cancel() async {}
  @override
  void dispose() {}
}

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('upscale-engine-');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('preflights and rejects APNG before image decode', () async {
    final png = img.encodePng(img.Image(width: 3, height: 5));
    final at = 8 + 25;
    final chunk = <int>[
      0,
      0,
      0,
      8,
      97,
      99,
      84,
      76,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    ];
    final apng = <int>[...png.take(at), ...chunk, ...png.skip(at)];
    final path = '${root.path}/fake.png';
    await File(path).writeAsBytes(apng);
    await expectLater(
      UpscaleInspector.inspect(path),
      throwsA(UpscaleInspectionFailure.animated),
    );
  });

  test(
    'Sharpen keeps odd dimensions, alpha, and makes no resize command',
    () async {
      final source = img.Image(width: 7, height: 5, numChannels: 4);
      source.getPixel(3, 2).setRgba(200, 30, 10, 80);
      final input = '${root.path}/in.png';
      await File(input).writeAsBytes(img.encodePng(source));
      final backend = _Backend();
      final engine = StillImageEngine(
        FfmpegService(backend, TempFileService()),
      );
      final output = await engine.process(
        input,
        root.path,
        const UpscaleOptions(
          size: KeepOriginal(),
          method: UpscaleMethod.sharpen,
        ),
        () => false,
      );
      expect(output.actual, const ImageSize(7, 5));
      final decoded = img.decodeImage(await File(output.path!).readAsBytes())!;
      expect(decoded.getPixel(3, 2).a, 80);
      expect(backend.lastArgs!.join(' '), contains('unsharp=5:5:0.6:5:5:0'));
      expect(backend.lastArgs!.join(' '), isNot(contains('scale=')));
    },
  );

  test('explicit JPEG falls back to PNG for transparent input', () async {
    final source = img.Image(width: 7, height: 5, numChannels: 4)
      ..getPixel(3, 2).setRgba(200, 30, 10, 80);
    final input = '${root.path}/transparent.png';
    await File(input).writeAsBytes(img.encodePng(source));
    final backend = _Backend();
    final engine = StillImageEngine(FfmpegService(backend, TempFileService()));
    final output = await engine.process(
      input,
      root.path,
      const UpscaleOptions(
        size: KeepOriginal(),
        method: UpscaleMethod.sharpen,
        outputFormat: UpscaleOutputFormat.jpeg,
      ),
      () => false,
    );
    expect(output.extension, 'png');
    expect(output.fallback, UpscaleFallback.alpha);
    expect(output.fallbackReason, UpscaleFallbackReason.transparency);
    expect(output.effectiveSettings!.outputFormat, UpscaleOutputFormat.png);
    expect(backend.lastArgs!.join(' '), contains('-c:v png'));
    expect(backend.lastArgs!.join(' '), isNot(contains('mjpeg')));
  });

  test(
    'explicit unavailable WebP fails and probe errors stay distinct',
    () async {
      final input = '${root.path}/opaque.png';
      await File(
        input,
      ).writeAsBytes(img.encodePng(img.Image(width: 7, height: 5)));
      final backend = _Backend()..unavailableEncoders.add('libwebp');
      final engine = StillImageEngine(
        FfmpegService(backend, TempFileService()),
      );
      await expectLater(
        engine.process(
          input,
          root.path,
          const UpscaleOptions(
            size: KeepOriginal(),
            method: UpscaleMethod.sharpen,
            outputFormat: UpscaleOutputFormat.webp,
          ),
          () => false,
        ),
        throwsA(UpscaleProblem.encoderUnavailable),
      );
      backend.failEncoderProbe = true;
      await expectLater(
        engine.process(
          input,
          root.path,
          const UpscaleOptions(
            size: KeepOriginal(),
            method: UpscaleMethod.sharpen,
            outputFormat: UpscaleOutputFormat.png,
          ),
          () => false,
        ),
        throwsA(UpscaleProblem.probe),
      );
    },
  );

  test('Original falls back when source encoder is unavailable', () async {
    final input = '${root.path}/source.jpg';
    await File(
      input,
    ).writeAsBytes(img.encodeJpg(img.Image(width: 7, height: 5), quality: 95));
    final backend = _Backend()..unavailableEncoders.add('mjpeg');
    final engine = StillImageEngine(FfmpegService(backend, TempFileService()));
    final output = await engine.process(
      input,
      root.path,
      const UpscaleOptions(size: KeepOriginal(), method: UpscaleMethod.sharpen),
      () => false,
    );
    expect(output.extension, 'png');
    expect(output.fallback, UpscaleFallback.encoder);
    expect(output.fallbackReason, UpscaleFallbackReason.unavailableEncoder);
  });
}
