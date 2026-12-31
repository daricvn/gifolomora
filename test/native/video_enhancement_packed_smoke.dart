import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_pipeline.dart';
import 'package:gifolomora/core/services/upscale/video_execution_policy.dart';
import 'package:gifolomora/core/services/upscale/video_frame_pixels.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

// Arguments are T9 model, T15 model, cpu|gpu|profile-cpu|profile-gpu|low-cap,
// and an optional JSON report path.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length < 3 || args.length > 4) exit(2);
  final report = <String, Object?>{};
  try {
    final mode = args[2];
    if (mode == 'low-cap') {
      await _checkLowCap(args[1]);
      report['confirmedMemoryFailure'] = true;
    } else if (mode.startsWith('profile-')) {
      report['profiles'] = await _profile(args);
    } else if (mode == 'cpu' || mode == 'gpu') {
      await _run(args, report);
    } else {
      throw ArgumentError.value(mode, 'mode');
    }
  } catch (error, stack) {
    report['error'] = '$error\n$stack';
  }
  final json = const JsonEncoder.withIndent('  ').convert(report);
  if (args.length == 4) {
    await File(args[3]).writeAsString(json, flush: true);
  } else {
    stdout.writeln(json);
    await stdout.flush();
  }
  exit(report.containsKey('error') ? 1 : 0);
}

Future<void> _run(List<String> args, Map<String, Object?> report) async {
  final gpu = args[2] == 'gpu';
  final device = gpu ? VideoModelDevice.gpu : VideoModelDevice.cpu;
  final tier = gpu ? VideoEnhancementTier.gpu : VideoEnhancementTier.cpu;
  for (var model = 0; model < 2; model++) {
    int? peak;
    final reference = await VideoModelRunner.open(
      args[model],
      device: device,
      tier: tier,
    );
    final packed =
        await VideoModelRunner.open(
              args[model],
              device: device,
              tier: tier,
              usePacked: true,
              onPeakCommit: (value) => peak = value,
            )
            as PackedVideoModelRunner;
    try {
      for (final count in [1, reference.windowSize - 1, reference.windowSize]) {
        const width = 17,
            height = 13,
            x = 3,
            y = 2,
            coreWidth = 11,
            coreHeight = 9;
        final frames = List.generate(
          count,
          (t) => Uint8List.fromList(
            List.generate(width * height * 3, (i) {
              final px = (i ~/ 3) % width;
              return ((px - t).abs() < 3 ? 223 : i * 13 + t * 31) & 255;
            }),
          ),
        );
        final planar = [
          for (final rgb in frames) videoRgbToPlanar(rgb, width, height),
        ];
        final expected = await reference.enhanceWindow(
          width: width,
          height: height,
          frames: planar,
          cancelled: () => false,
        );
        final actual = await packed.enhancePackedWindow(
          width: width,
          height: height,
          coreX: x,
          coreY: y,
          coreWidth: coreWidth,
          coreHeight: coreHeight,
          frames: frames,
          cancelled: () => false,
        );
        final stride = width * 4, plane = width * height * 16;
        for (var t = 0; t < count; t++) {
          var at = 0;
          for (var row = 0; row < coreHeight * 4; row++) {
            for (var col = 0; col < coreWidth * 4; col++) {
              final pixel = (y * 4 + row) * stride + x * 4 + col;
              for (var c = 0; c < 3; c++) {
                final value = expected[t][c * plane + pixel];
                if (!value.isFinite ||
                    actual[t][at++] != (value.clamp(0.0, 1.0) * 255).round()) {
                  throw StateError(
                    'RGB mismatch T${reference.windowSize} count=$count frame=$t row=$row col=$col channel=$c',
                  );
                }
              }
            }
          }
        }
      }
    } finally {
      await reference.close();
      await packed.close();
    }
    if (peak == null || peak! <= 0) {
      throw StateError('Missing process peak commit');
    }
    final seamSlots = await _verifySeams(
      args[model],
      device,
      tier,
      reference.windowSize,
    );
    report['T${reference.windowSize}'] = {
      'backend': device.name,
      'exactCroppedCoreRgb': true,
      'exactSeamSlots': seamSlots,
      'peakCommitBytes': peak,
    };
  }
}

Future<int> _verifySeams(
  String model,
  VideoModelDevice device,
  VideoEnhancementTier tier,
  int window,
) async {
  const width = 321, height = 17;
  const seams = [128, 256];
  final frames = List.generate(window + 2, (frame) {
    final rgb = Uint8List(width * height * 3);
    for (var i = 0; i < rgb.length; i++) {
      final x = (i ~/ 3) % width;
      final moving = seams.any((seam) => (x - seam - frame + 5).abs() < 2);
      rgb[i] = (moving ? 223 : i * 29 + frame * 13) & 255;
    }
    return TimestampedVideoFrame(rgb: rgb, pts: frame * 3, duration: 3);
  });
  final directory = await Directory.systemTemp.createTemp('video-seams-');
  final scratch = File('${directory.path}${Platform.pathSeparator}cores.rgb');
  try {
    Future<List<Digest>> compare(bool packed) async {
      final sink = _DigestSink();
      await enhanceVideoIntervals(
        width: width,
        height: height,
        intervals: [_FrameSource(frames)],
        sink: sink,
        openSession: () => openVideoWindowSession(
          model,
          device,
          tier: tier,
          usePacked: packed,
        ),
        cancelled: () => false,
        tileScratch: scratch,
      );
      if (sink.digests.length != frames.length) {
        throw StateError('Incorrect seam fixture frame count');
      }
      return sink.digests;
    }

    final expected = await compare(false);
    final actual = await compare(true);
    for (var i = 0; i < frames.length; i++) {
      if (expected[i] != actual[i]) {
        throw StateError('Tile seam RGB differs at slot $i');
      }
    }
    return frames.length;
  } finally {
    if (await scratch.exists()) await scratch.delete();
    await directory.delete();
  }
}

final class _FrameSource implements VideoIntervalSource {
  _FrameSource(this.frames);

  final List<TimestampedVideoFrame> frames;
  int _index = 0;

  @override
  Future<TimestampedVideoFrame?> read() async =>
      _index < frames.length ? frames[_index++] : null;

  @override
  Future<void> close() async {}
}

final class _DigestSink implements VideoEnhancementSink {
  final digests = <Digest>[];

  @override
  Future<void> write(TimestampedVideoFrame frame) async {
    if (frame.pts != digests.length * 3 || frame.duration != 3) {
      throw StateError('Tile seam timing changed');
    }
    digests.add(sha256.convert(frame.rgb));
  }

  @override
  Future<void> finish({required bool success}) async {
    if (!success) digests.clear();
  }
}

Future<void> _checkLowCap(String model) async {
  VideoModelRunner? worker;
  try {
    worker = await VideoModelRunner.open(
      model,
      processMemoryLimit: 64 * 1024 * 1024,
      usePacked: true,
    );
    await _measure(worker as PackedVideoModelRunner, 192);
  } on VideoInferenceMemoryFailure {
    return;
  } finally {
    await worker?.close();
  }
  throw StateError(
    '64 MiB model job cap did not yield confirmed memory failure',
  );
}

Future<List<Object>> _profile(List<String> args) async {
  final gpu = args[2] == 'profile-gpu';
  final hardware = VideoExecutionPolicy.windowsHardware();
  final runtimeDirectory = File(Platform.resolvedExecutable).parent.uri;
  final runtimeHashes = [
    for (final dll in ['onnxruntime.dll', if (gpu) 'DirectML.dll'])
      (await sha256
              .bind(File.fromUri(runtimeDirectory.resolve(dll)).openRead())
              .first)
          .toString(),
  ];
  final profiles = <Object>[];
  for (final model in args.take(2)) {
    final worker =
        await VideoModelRunner.open(
              model,
              device: gpu ? VideoModelDevice.gpu : VideoModelDevice.cpu,
              tier: gpu ? VideoEnhancementTier.gpu : VideoEnhancementTier.cpu,
              usePacked: true,
            )
            as PackedVideoModelRunner;
    int? steadyPeak;
    final profile = <String, Object?>{};
    try {
      final cold = worker.peakCommitBytes;
      final samples = [
        for (final edge in [
          192,
          192,
          192,
          160,
          192,
          160,
          192,
          160,
          192,
          160,
          192,
        ])
          await _measure(worker, edge),
      ];
      final last = worker.peakCommitBytes;
      if (last != null &&
          samples[samples.length - 5]['peakCommitBytes'] == last) {
        steadyPeak = last;
      }
      profile.addAll({
        'window': worker.windowSize,
        'modelHash': (await sha256.bind(File(model).openRead()).first)
            .toString(),
        'runtimeHash': runtimeHashes.join('/'),
        'device': gpu ? 'gpu' : 'cpu',
        'gpuDriver': gpu
            ? VideoModelRunner.verifiedGpuDriver()?.toRadixString(16)
            : null,
        'intraOpThreads': 0,
        'sessions': 1,
        'cpuClass': hardware?.cpuClass,
        'physicalCores': hardware?.physicalCores,
        'logicalCores': hardware?.logicalCores,
        'coldCommitBytes': cold,
        'samples': samples,
        'steadyPeak': steadyPeak,
      });
    } finally {
      await worker.close();
    }
    final cores = hardware?.physicalCores ?? 0;
    if (!gpu && steadyPeak != null && cores >= 8) {
      profile['simultaneousCpu'] = await _profilePair(model, steadyPeak, cores);
    }
    profiles.add(profile);
  }
  return profiles;
}

Future<Map<String, Object?>> _profilePair(
  String model,
  int peak,
  int cores,
) async {
  final cap = (peak * 5 + 3) ~/ 4;
  final threads = (cores - 2) ~/ 2;
  bool hasHeadroom() {
    final headroom = VideoExecutionPolicy.windowsHeadroom();
    if (headroom == null || headroom.batterySaver) return false;
    // Standalone worker probe with shared mappings and no decoder or encoder.
    const probeOverhead = 512 * 1024 * 1024;
    return 2 * cap + probeOverhead <=
        math.min(headroom.availableRam, headroom.remainingCommit) ~/ 2;
  }

  final workers = <PackedVideoModelRunner>[];
  final samples = <Object>[];
  try {
    if (hasHeadroom()) {
      for (var i = 0; i < 2; i++) {
        workers.add(
          await VideoModelRunner.open(
                model,
                intraOpThreads: threads,
                processMemoryLimit: cap,
                usePacked: true,
              )
              as PackedVideoModelRunner,
        );
      }
      for (final edge in [192, 192, 160, 192, 160, 192]) {
        if (!hasHeadroom()) break;
        final watch = Stopwatch()..start();
        final readings = await Future.wait([
          _measure(workers[0], edge),
          _measure(workers[1], edge == 192 ? 160 : 192),
        ]);
        samples.add({
          'elapsedMs': watch.elapsedMilliseconds,
          'workers': readings,
        });
      }
    }
  } finally {
    await Future.wait([for (final worker in workers) worker.close()]);
  }
  return {'threads': threads, 'capBytes': cap, 'samples': samples};
}

Future<Map<String, Object?>> _measure(
  PackedVideoModelRunner worker,
  int edge,
) async {
  final watch = Stopwatch()..start();
  await worker.enhancePackedWindow(
    width: edge,
    height: edge,
    coreX: 32,
    coreY: 32,
    coreWidth: 128,
    coreHeight: 128,
    frames: [Uint8List(edge * edge * 3)],
    cancelled: () => false,
  );
  return {
    'edge': edge,
    'elapsedMs': watch.elapsedMilliseconds,
    'peakCommitBytes': worker.peakCommitBytes,
    'gpuUsage': worker.gpuMemory?.usage,
    'gpuBudget': worker.gpuMemory?.budget,
  };
}
