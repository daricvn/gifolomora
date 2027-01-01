// Benchmark both shipped GIF presets with five timed runs after one warm-up.
// Usage: dart run tool/gif_bench.dart --out=bench_out --fixtures input.gif...
// Use separate --out directories for baseline and candidate executables.
// Quality validation lives in tool/gif_quality.py.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:gifolomora/core/services/gif_optimizer.dart';

Future<void> main(List<String> args) async {
  var outputPath = 'bench_out';
  var fixtures = false;
  final paths = <String>[];
  final controls =
      <
        ({
          String name,
          int colors,
          int lossy,
          int frameDrop,
          bool localPalettes,
          int? loopCount,
        })
      >[];
  for (final arg in args) {
    if (arg == '--fixtures') {
      fixtures = true;
    } else if (arg.startsWith('--out=')) {
      outputPath = arg.substring(6);
    } else if (arg.startsWith('--control=')) {
      controls.add(_parseControl(arg.substring(10)));
    } else {
      paths.add(arg);
    }
  }
  final presetNames = <String>{'standalone', 'studio'};
  for (final control in controls) {
    if (!presetNames.add(control.name)) {
      throw ArgumentError('Duplicate preset name: ${control.name}');
    }
  }
  final outDir = Directory(outputPath);
  if (outDir.existsSync()) {
    throw ArgumentError('Output directory already exists: $outputPath');
  }
  outDir.createSync(recursive: true);
  final sources = <String, File>{};
  for (final path in paths) {
    final name = path
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'\.gif$', caseSensitive: false), '');
    if (sources.containsKey(name)) {
      throw ArgumentError('Duplicate input: $name');
    }
    sources[name] = File(path);
  }
  if (fixtures) {
    for (final entry in <String, Uint8List>{
      'plasma': _plasma(),
      'cartoon': _cartoon(),
      'noisy': _noisy(),
      'static': _static(),
      'dupframes': _dupFrames(),
    }.entries) {
      if (sources.containsKey(entry.key)) {
        throw ArgumentError('Duplicate input: ${entry.key}');
      }
      sources[entry.key] = File('${outDir.path}/${entry.key}_src.gif')
        ..writeAsBytesSync(entry.value);
    }
  }
  if (sources.isEmpty) throw ArgumentError('Supply GIF paths or --fixtures');
  final revision = await _git(['rev-parse', 'HEAD']);
  final diff = await Process.run('git', ['diff', 'HEAD', '--binary']);
  final untracked = await _git(['ls-files', '--others', '--exclude-standard']);
  final diffContent = StringBuffer(diff.stdout as String);
  final benchmarkRoot = Directory('.bench').absolute.path;
  for (final path in untracked.split('\n').where((path) => path.isNotEmpty)) {
    final file = File(path);
    final absolute = file.absolute.path;
    final generatedOutput =
        absolute.startsWith('$benchmarkRoot${Platform.pathSeparator}') ||
        absolute.startsWith('${outDir.absolute.path}${Platform.pathSeparator}');
    if (file.existsSync() && !generatedOutput) {
      diffContent
        ..write('\nUNTRACKED:$path:')
        ..write(sha256.convert(await file.readAsBytes()));
    }
  }
  final diffHash = sha256
      .convert(utf8.encode(diffContent.toString()))
      .toString();
  final entries = <Map<String, Object?>>[];
  for (final entry in sources.entries) {
    final sourceBytes = await entry.value.readAsBytes();
    final sourceHash = sha256.convert(sourceBytes).toString();
    final staged = File('${outDir.path}/sources/${entry.key}_$sourceHash.gif')
      ..createSync(recursive: true);
    await staged.writeAsBytes(sourceBytes);
    for (final preset in [
      (
        name: 'standalone',
        colors: 128,
        lossy: 40,
        frameDrop: 0,
        localPalettes: false,
        loopCount: null as int?,
      ),
      (
        name: 'studio',
        colors: 246,
        lossy: 15,
        frameDrop: 0,
        localPalettes: false,
        loopCount: null as int?,
      ),
      ...controls,
    ]) {
      final times = <int>[];
      Uint8List? reference;
      for (var run = 0; run < 6; run++) {
        final out = File('${outDir.path}/${entry.key}_${preset.name}_$run.gif');
        final sw = Stopwatch()..start();
        await GifOptimizer.optimize(
          staged,
          out,
          colors: preset.colors,
          lossy: preset.lossy,
          frameDrop: preset.frameDrop,
          localPalettes: preset.localPalettes,
          loopCount: preset.loopCount,
        );
        sw.stop();
        final bytes = await out.readAsBytes();
        if (reference != null &&
            (bytes.length != reference.length ||
                !bytes.asMap().entries.every(
                  (e) => e.value == reference![e.key],
                ))) {
          throw StateError(
            'Output differs between runs: ${entry.key} ${preset.name}',
          );
        }
        reference = bytes;
        if (run > 0) times.add(sw.elapsedMicroseconds);
        if (run < 5) await out.delete();
      }
      times.sort();
      print(
        '${entry.key} ${preset.name}: ${times[2] / 1000} ms (${times.map((t) => t / 1000).join(', ')})',
      );
      final output = File('${outDir.path}/${entry.key}_${preset.name}_5.gif');
      entries.add({
        'source_sha256': sourceHash,
        'source_path': 'sources/${staged.uri.pathSegments.last}',
        'options': {
          'colors': preset.colors,
          'lossy': preset.lossy,
          'frameDrop': preset.frameDrop,
          'localPalettes': preset.localPalettes,
          'loopCount': preset.loopCount,
        },
        'output_path': '${entry.key}_${preset.name}_5.gif',
        'output_bytes': output.lengthSync(),
        'timings_us': times,
      });
    }
  }
  final manifest = {
    'schema': 1,
    'revision': revision,
    'working_tree_diff_sha256': diffHash,
    'dart_sdk': Platform.version,
    'entries': entries,
  };
  await File(
    '${outDir.path}/manifest.json',
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(manifest));
}

({
  String name,
  int colors,
  int lossy,
  int frameDrop,
  bool localPalettes,
  int? loopCount,
})
_parseControl(String value) {
  final fields = value.split(':');
  if (fields.length != 6 || !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(fields[0])) {
    throw ArgumentError(
      'Control must be name:colors:lossy:frameDrop:localPalettes:loop',
    );
  }
  final loop = fields[5] == 'keep' ? null : int.tryParse(fields[5]);
  if (fields[5] != 'keep' && loop == null) {
    throw ArgumentError('Control loop must be keep or an integer');
  }
  final local = switch (fields[4]) {
    'true' => true,
    'false' => false,
    _ => throw ArgumentError('Control localPalettes must be true or false'),
  };
  return (
    name: fields[0],
    colors: int.parse(fields[1]),
    lossy: int.parse(fields[2]),
    frameDrop: int.parse(fields[3]),
    localPalettes: local,
    loopCount: loop,
  );
}

Future<String> _git(List<String> args) async {
  final result = await Process.run('git', args);
  if (result.exitCode != 0) throw StateError('git ${args.join(' ')} failed');
  return (result.stdout as String).trim();
}

/// Smooth animated sinusoid gradients — photographic-ish, many colors.
Uint8List _plasma() {
  final enc = img.GifEncoder(repeat: 0);
  for (var t = 0; t < 12; t++) {
    final f = img.Image(width: 200, height: 200, numChannels: 3);
    for (var y = 0; y < 200; y++) {
      for (var x = 0; x < 200; x++) {
        final r = 127 + 127 * sin(x / 17 + t * 0.5);
        final g = 127 + 127 * sin(y / 13 + t * 0.65);
        final b = 127 + 127 * sin((x + y) / 23 + t * 0.35);
        f.setPixelRgb(x, y, r.round(), g.round(), b.round());
      }
    }
    enc.addFrame(f, duration: 8);
  }
  return enc.finish()!;
}

/// Flat colors, moving shapes, static border — classic sticker/cartoon GIF.
Uint8List _cartoon() {
  final enc = img.GifEncoder(repeat: 0);
  for (var t = 0; t < 16; t++) {
    final f = img.Image(width: 240, height: 240, numChannels: 3);
    img.fill(f, color: img.ColorRgb8(245, 240, 230));
    img.drawRect(
      f,
      x1: 4,
      y1: 4,
      x2: 235,
      y2: 235,
      color: img.ColorRgb8(40, 40, 60),
      thickness: 4,
    );
    img.fillCircle(
      f,
      x: 40 + t * 10,
      y: 60,
      radius: 22,
      color: img.ColorRgb8(220, 60, 50),
    );
    img.fillCircle(
      f,
      x: 200 - t * 9,
      y: 140,
      radius: 16,
      color: img.ColorRgb8(60, 160, 220),
    );
    img.fillRect(
      f,
      x1: 30 + t * 6,
      y1: 190,
      x2: 60 + t * 6,
      y2: 214,
      color: img.ColorRgb8(90, 190, 90),
    );
    enc.addFrame(f, duration: 6);
  }
  return enc.finish()!;
}

/// Static per-pixel noise background + moving sprite — worst case for LZW,
/// best case for inter-frame diffing.
Uint8List _noisy() {
  final rnd = Random(42);
  final w = 160, h = 160;
  final bg = Uint8List(w * h * 3);
  for (var i = 0; i < bg.length; i++) {
    bg[i] = 100 + rnd.nextInt(80);
  }
  final enc = img.GifEncoder(repeat: 0);
  for (var t = 0; t < 10; t++) {
    final f = img.Image(width: w, height: h, numChannels: 3);
    final px = f.toUint8List()..setAll(0, bg);
    // ignore: unused_local_variable
    final _ = px;
    img.fillCircle(
      f,
      x: 30 + t * 11,
      y: 80,
      radius: 14,
      color: img.ColorRgb8(255, 220, 40),
    );
    enc.addFrame(f, duration: 8);
  }
  return enc.finish()!;
}

/// Single-frame gradient — exercises the static path (no diffing possible).
Uint8List _static() {
  final f = img.Image(width: 256, height: 256, numChannels: 3);
  for (var y = 0; y < 256; y++) {
    for (var x = 0; x < 256; x++) {
      f.setPixelRgb(x, y, x, y, (x + y) ~/ 2);
    }
  }
  final enc = img.GifEncoder()..addFrame(f, duration: 10);
  return enc.finish()!;
}

/// Only every 3rd frame changes — exercises no-change frame handling.
Uint8List _dupFrames() {
  final enc = img.GifEncoder(repeat: 0);
  for (var t = 0; t < 9; t++) {
    final f = img.Image(width: 120, height: 120, numChannels: 3);
    img.fill(f, color: img.ColorRgb8(30, 120, 180));
    final step = t ~/ 3; // frame content only changes every 3rd frame
    img.fillRect(
      f,
      x1: 20 + step * 25,
      y1: 40,
      x2: 50 + step * 25,
      y2: 80,
      color: img.ColorRgb8(250, 200, 40),
    );
    enc.addFrame(f, duration: 5);
  }
  return enc.finish()!;
}
