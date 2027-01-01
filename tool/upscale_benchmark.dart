// Build with flutter build windows --release -t tool/upscale_benchmark.dart.
// Set UPSCALE_BENCHMARK_RESULT to an output JSON path and UPSCALE_BENCHMARK_MODEL
// to photoM or illustration. Set UPSCALE_BENCHMARK_REPEATS to override 15 reused jobs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/upscale/model_runner.dart';
import 'package:gifolomora/core/services/upscale/upscale_engine.dart';
import 'package:gifolomora/core/services/upscale/upscale_inspector.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

Future<void> main() async {
  final output = Platform.environment['UPSCALE_BENCHMARK_RESULT'];
  if (output == null) exit(2);
  final progress = File('$output.progress');
  try {
    await _benchmark(output, progress);
  } on Object catch (error, stackTrace) {
    try {
      progress.writeAsStringSync(
        'Benchmark failed: $error\n$stackTrace\n',
        mode: FileMode.append,
        flush: true,
      );
    } finally {
      exit(1);
    }
  }
  exit(0);
}

Future<void> _benchmark(String output, File progress) async {
  WidgetsFlutterBinding.ensureInitialized();
  void mark(String message) => progress.writeAsStringSync(
    '$message\n',
    mode: FileMode.append,
    flush: true,
  );
  mark('started');
  final name = Platform.environment['UPSCALE_BENCHMARK_MODEL'] ?? 'photoM';
  final model = UpscaleModel.values.byName(name);
  final inputPath = Platform.environment['UPSCALE_BENCHMARK_INPUT'];
  final keepOriginal =
      Platform.environment['UPSCALE_BENCHMARK_KEEP_ORIGINAL'] == '1';
  final forceCpu = Platform.environment['UPSCALE_BENCHMARK_CPU'] == '1';
  final repeats = int.parse(
    Platform.environment['UPSCALE_BENCHMARK_REPEATS'] ?? '15',
  );
  if (repeats < 1) throw ArgumentError.value(repeats, 'repeats');
  final shim = FfmpegDllBackend.tryResolvePath();
  if (shim == null) throw StateError('FFmpeg shim unavailable');
  final job = await Directory.systemTemp.createTemp('upscale-release-bench-');
  try {
    final source = img.Image(width: 512, height: 512, numChannels: 4);
    for (final pixel in source) {
      pixel.setRgba(
        (pixel.x * 53 + pixel.y * 19) % 256,
        (pixel.x * 7 + pixel.y * 47) % 256,
        (pixel.x * 23 + pixel.y * 11) % 256,
        255,
      );
    }
    final input = inputPath == null
        ? await File(
            p.join(job.path, 'input.png'),
          ).writeAsBytes(img.encodePng(source))
        : File(inputPath);
    final size = keepOriginal
        ? await UpscaleInspector.inspect(
            input.path,
            model: true,
          ).then((inspection) => inspection.size)
        : const ImageSize(1024, 1024);
    mark('input ready');
    final times = <int>[];
    FfmpegDllBackend? backend;
    StillImageEngine? engine;
    try {
      for (var i = 0; i <= repeats; i++) {
        final owner = await Directory(p.join(job.path, 'run-$i')).create();
        mark('job $i started');
        final watch = Stopwatch()..start();
        backend ??= FfmpegDllBackend.worker(dllPath: shim);
        engine ??= StillImageEngine(
          FfmpegService(backend, TempFileService()),
          runner: ModelRunner(forceCpu: () async => forceCpu),
        );
        final result = await engine.process(
          input.path,
          owner.path,
          UpscaleOptions(
            method: UpscaleMethod.model,
            model: model,
            size: keepOriginal ? const KeepOriginal() : const Multiply(2),
            outputFormat: UpscaleOutputFormat.png,
            modelStrength: 100,
            sharpen: false,
          ),
          () => false,
        );
        if (result.path == null ||
            result.actual != size ||
            result.extension != 'png' ||
            result.fallback != null ||
            (result.outputBytes ?? 0) <= 0) {
          throw StateError('Invalid result');
        }
        final decoded = img.decodePng(await File(result.path!).readAsBytes());
        if (decoded == null ||
            decoded.width != size.width ||
            decoded.height != size.height) {
          throw StateError('Invalid PNG');
        }
        watch.stop();
        times.add(watch.elapsedMicroseconds);
        mark('job $i finished');
      }
    } finally {
      await engine?.close();
      backend?.dispose();
    }
    await File(output).writeAsString(
      jsonEncode({
        'model': name,
        'first_us': times.first,
        'repeated_us': times.sublist(1),
      }),
    );
  } finally {
    await job.delete(recursive: true);
  }
}
