// ignore_for_file: avoid_print
//
// Run Smallest + Thorough against local PNGs:
//   dart run tool/png_bench.dart assets/quiet.png assets/app.png assets/banner.png
// Optional reference outputs use --ref=NAME=PATH:
//   dart run tool/png_bench.dart assets/quiet.png --ref=quiet=assets/quiet-tinypng.png
// Pass --fixtures to append deterministic synthetic images.
// Override mode with --quality=balanced|smallest|lossless and --speed=fast|thorough.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:gifolomora/core/services/png_optimizer.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';

const _repetitions = 5;

Future<void> main(List<String> args) async {
  final inputs = <String>[];
  final references = <String, String>{};
  var fixtures = false;
  var quality = PngQuality.smallest;
  var speed = PngSpeed.thorough;
  for (final arg in args) {
    if (arg == '--fixtures') {
      fixtures = true;
    } else if (arg.startsWith('--quality=')) {
      quality = switch (arg.substring('--quality='.length)) {
        'smallest' => PngQuality.smallest,
        'balanced' => PngQuality.balanced,
        'lossless' => PngQuality.lossless,
        _ => throw FormatException('Bad quality: $arg'),
      };
    } else if (arg.startsWith('--speed=')) {
      speed = switch (arg.substring('--speed='.length)) {
        'fast' => PngSpeed.fast,
        'thorough' => PngSpeed.thorough,
        _ => throw FormatException('Bad speed: $arg'),
      };
    } else if (arg.startsWith('--ref=')) {
      final spec = arg.substring('--ref='.length);
      final at = spec.indexOf('=');
      if (at < 1 || at == spec.length - 1) {
        throw FormatException('Bad reference: $arg');
      }
      references[spec.substring(0, at)] = spec.substring(at + 1);
    } else {
      inputs.add(arg);
    }
  }
  final root = await Directory.systemTemp.createTemp('png-bench-');
  try {
    final jobs = <_Job>[];
    for (final path in inputs) {
      final name = _stem(path);
      jobs.add(_Job(name, File(path).absolute, references[name]));
    }
    if (fixtures) {
      for (final entry in _fixtures().entries) {
        final file = File(
          '${root.path}${Platform.pathSeparator}${entry.key}.png',
        )..writeAsBytesSync(entry.value);
        jobs.add(_Job(entry.key, file, null));
      }
    }
    if (jobs.isEmpty) {
      stderr.writeln(
        'Usage: dart run tool/png_bench.dart <input.png>... [--ref=NAME=PATH] [--fixtures]',
      );
      exitCode = 64;
      return;
    }
    for (final job in jobs) {
      await _run(job, root, quality, speed);
    }
  } finally {
    await root.delete(recursive: true);
  }
}

Future<void> _run(
  _Job job,
  Directory root,
  PngQuality quality,
  PngSpeed speed,
) async {
  if (!await job.input.exists()) {
    throw FileSystemException('Input not found', job.input.path);
  }
  final source = await job.input.readAsBytes();
  final reference = job.reference == null
      ? null
      : await File(job.reference!).readAsBytes();
  final times = <int>[];
  Uint8List? output;
  // First call warms isolate startup and codec paths. Each call gets a fresh job dir.
  for (var i = 0; i <= _repetitions; i++) {
    final runDir = Directory(
      '${root.path}${Platform.pathSeparator}${job.name}-$i',
    )..createSync();
    final snapshot = File('${runDir.path}${Platform.pathSeparator}source.png')
      ..writeAsBytesSync(source);
    final watch = Stopwatch()..start();
    final candidate = await const PngOptimizer().optimize(
      snapshot.path,
      runDir.path,
      quality,
      speed,
    );
    watch.stop();
    final bytes = await File(candidate.path).readAsBytes();
    if (i > 0) times.add(watch.elapsedMilliseconds);
    output = bytes;
    await runDir.delete(recursive: true);
  }
  final sorted = [...times]..sort();
  final sourceImage = _decode(source, job.input.path);
  final outputImage = _decode(output!, 'optimized ${job.name}');
  final qualityMetrics = _compare(sourceImage, outputImage);
  final referenceBytes = reference?.length;
  final outputEqualsReference = reference != null && _same(output, reference);
  final referenceQuality = reference == null
      ? null
      : _compare(sourceImage, _decode(reference, job.reference!));
  final p95 =
      sorted[((sorted.length * .95).ceil() - 1).clamp(0, sorted.length - 1)];
  print(
    '${job.name} (${quality.name}/${speed.name}): ${source.length} -> ${output.length} bytes; '
    'median=${_median(sorted)}ms p95=${p95}ms; '
    'RGB MAE=${qualityMetrics.mae.toStringAsFixed(3)} RMSE=${qualityMetrics.rmse.toStringAsFixed(3)} '
    'p99/max=${qualityMetrics.p99}/${qualityMetrics.max}; alpha mismatches=${qualityMetrics.alphaMismatch}',
  );
  print(
    '  smoothness flat4=${qualityMetrics.flat4} meanRGB8=${qualityMetrics.meanRgbBlockError8.toStringAsFixed(3)}',
  );
  if (reference != null) {
    print(
      '  ref=${job.reference} bytes=$referenceBytes exact=$outputEqualsReference; '
      'ref RGB MAE=${referenceQuality!.mae.toStringAsFixed(3)} '
      'RMSE=${referenceQuality.rmse.toStringAsFixed(3)} '
      'p99/max=${referenceQuality.p99}/${referenceQuality.max} '
      'alpha mismatches=${referenceQuality.alphaMismatch}; '
      'flat4=${referenceQuality.flat4} '
      'meanRGB8=${referenceQuality.meanRgbBlockError8.toStringAsFixed(3)}',
    );
  }
}

img.Image _decode(Uint8List bytes, String label) =>
    img.decodePng(bytes) ?? (throw FormatException('Cannot decode $label'));

_Metrics _compare(img.Image source, img.Image candidate) {
  if (source.width != candidate.width || source.height != candidate.height) {
    throw FormatException(
      'Dimension mismatch: ${source.width}x${source.height} vs ${candidate.width}x${candidate.height}',
    );
  }
  var absSum = 0.0, squareSum = 0.0, alphaMismatch = 0, maxError = 0;
  final pixelErrors = Uint8List(source.width * source.height);
  var pixel = 0;
  for (var y = 0; y < source.height; y++) {
    for (var x = 0; x < source.width; x++, pixel++) {
      final a = source.getPixel(x, y), b = candidate.getPixel(x, y);
      final aa = a.a.toInt(), ba = b.a.toInt();
      if (aa != ba) alphaMismatch++;
      var worst = 0;
      for (final delta in [
        (a.r.toInt() - b.r.toInt()).abs(),
        (a.g.toInt() - b.g.toInt()).abs(),
        (a.b.toInt() - b.b.toInt()).abs(),
      ]) {
        absSum += delta;
        squareSum += delta * delta;
        if (delta > worst) worst = delta;
      }
      pixelErrors[pixel] = worst;
      if (worst > maxError) maxError = worst;
    }
  }
  pixelErrors.sort();
  final samples = source.width * source.height * 3;
  var flat4 = 0;
  for (var top = 0; top + 4 <= source.height; top += 4) {
    for (var left = 0; left + 4 <= source.width; left += 4) {
      var sum = 0.0, sumSquares = 0.0;
      var minimum = 1 << 30, maximum = -1;
      for (var y = top; y < top + 4; y++) {
        for (var x = left; x < left + 4; x++) {
          final a = source.getPixel(x, y), b = candidate.getPixel(x, y);
          final luminance =
              a.r.toInt() * 4 + a.g.toInt() * 10 + a.b.toInt() * 2;
          sum += luminance / 16;
          sumSquares += luminance * luminance / 256;
          final outputLuminance =
              b.r.toInt() * 4 + b.g.toInt() * 10 + b.b.toInt() * 2;
          if (outputLuminance < minimum) minimum = outputLuminance;
          if (outputLuminance > maximum) maximum = outputLuminance;
        }
      }
      final variance = (sumSquares / 16 - (sum / 16) * (sum / 16)).clamp(
        0,
        double.infinity,
      );
      final standardDeviation = sqrt(variance);
      if (standardDeviation > 0.35 &&
          standardDeviation < 3 &&
          minimum == maximum) {
        flat4++;
      }
    }
  }

  var blockMeanError = 0.0, blockChannels = 0;
  for (var top = 0; top < source.height; top += 8) {
    for (var left = 0; left < source.width; left += 8) {
      final bottom = min(top + 8, source.height);
      final right = min(left + 8, source.width);
      final count = (bottom - top) * (right - left);
      final sourceSums = [0, 0, 0], candidateSums = [0, 0, 0];
      for (var y = top; y < bottom; y++) {
        for (var x = left; x < right; x++) {
          final a = source.getPixel(x, y), b = candidate.getPixel(x, y);
          sourceSums[0] += a.r.toInt();
          sourceSums[1] += a.g.toInt();
          sourceSums[2] += a.b.toInt();
          candidateSums[0] += b.r.toInt();
          candidateSums[1] += b.g.toInt();
          candidateSums[2] += b.b.toInt();
        }
      }
      for (var channel = 0; channel < 3; channel++) {
        blockMeanError +=
            (sourceSums[channel] - candidateSums[channel]).abs() / count;
        blockChannels++;
      }
    }
  }
  return _Metrics(
    absSum / samples,
    sqrt(squareSum / samples),
    pixelErrors[((pixelErrors.length * .99).ceil() - 1).clamp(
      0,
      pixelErrors.length - 1,
    )],
    maxError,
    alphaMismatch,
    flat4,
    blockMeanError / blockChannels,
  );
}

int _median(List<int> sorted) => sorted[sorted.length ~/ 2];
String _stem(String path) => path
    .split(RegExp(r'[/\\]'))
    .last
    .replaceFirst(RegExp(r'\.png$', caseSensitive: false), '');
bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _Job {
  const _Job(this.name, this.input, this.reference);
  final String name;
  final File input;
  final String? reference;
}

class _Metrics {
  const _Metrics(
    this.mae,
    this.rmse,
    this.p99,
    this.max,
    this.alphaMismatch,
    this.flat4,
    this.meanRgbBlockError8,
  );
  final double mae, rmse;
  final int p99, max, alphaMismatch;
  final int flat4;
  final double meanRgbBlockError8;
}

Map<String, Uint8List> _fixtures() => {
  'gradient': _paint(
    (x, y) => [30 + x % 180, 50 + y % 160, 80 + (x + y) % 140, 255],
  ),
  'flat-art': _paint(
    (x, y) => x < 48
        ? [245, 240, 230, 255]
        : (y < 48 ? [30, 80, 190, 255] : [210, 60, 50, 255]),
  ),
  'sharp-text': _paint((x, y) {
    final ink =
        (x > 13 && x < 18 && y > 12 && y < 115) ||
        (y > 54 && y < 59 && x > 13 && x < 80);
    return ink ? [20, 20, 20, 255] : [250, 250, 250, 255];
  }),
  'noise': _paint((x, y) {
    final n = (x * 1103515245 + y * 12345 + 42) & 0x7fffffff;
    return [n & 255, (n >> 8) & 255, (n >> 16) & 255, 255];
  }),
  'alpha-ramp': _paint((x, y) => [x * 2, y * 2, (x + y), (x + y) & 255]),
};

Uint8List _paint(List<int> Function(int, int) color) {
  final image = img.Image(width: 128, height: 128, numChannels: 4);
  for (var y = 0; y < 128; y++) {
    for (var x = 0; x < 128; x++) {
      final c = color(x, y);
      image.setPixelRgba(x, y, c[0], c[1], c[2], c[3]);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}
