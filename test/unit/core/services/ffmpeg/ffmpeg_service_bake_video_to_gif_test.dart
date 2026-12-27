// Integration test against a real gm_shim.dll, exercising the actual
// FfmpegService.bakeVideoToGif pipeline (palette pass -> palette.png ->
// render pass) instead of FakeFfmpegBackend. Regression guard for the
// build-config-gaps class of bug (docs/architecture/ffmpeg.md's Windows worker
// section): a missing codec/filter in the FFmpeg build makes gm_execute
// return rc=1 with no exception, which FakeFfmpegBackend-based controller
// tests can never observe since they never call the real DLL.
//
// Not run by default -- point GM_SHIM_DLL_PATH at a built gm_shim.dll (see
// ffmpeg_dll_backend_test.dart) to exercise this locally/CI.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:gifolomora/core/services/gif/gif_lzw.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_job_pool.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:path/path.dart' as p;

/// TempFileService backed by Directory.systemTemp instead of path_provider's
/// getTemporaryDirectory() -- that needs a platform channel flutter_test
/// doesn't provide, but real directories/files are still what
/// FfmpegService.bakeVideoToGif needs to actually write palette.png + the
/// rendered GIF to disk.
class _RealTempDirService extends TempFileService {
  final _jobDirs = <String>[];

  @override
  Future<String> createJobDir({String? baseDirOverride}) async {
    final dir = await Directory.systemTemp.createTemp('gifolomora_bake_test_');
    _jobDirs.add(dir.path);
    return dir.path;
  }

  @override
  Future<String> tempOutputPath(String jobDir, String ext) async =>
      p.join(jobDir, 'output.$ext');

  @override
  Future<void> cleanJob(String jobDir) async {
    final dir = Directory(jobDir);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> cleanupAll() async {
    for (final dir in _jobDirs) {
      final d = Directory(dir);
      if (await d.exists()) await d.delete(recursive: true);
    }
  }
}

/// Odd-sized, three-frame transparent input with an opaque marker moving
/// between positions. Loop extension requests infinite playback.
Uint8List _transparentAnimatedGif(int width, int height) {
  final out = BytesBuilder();
  void u16(int v) => out
    ..addByte(v & 0xff)
    ..addByte((v >> 8) & 0xff);

  out.add('GIF89a'.codeUnits);
  u16(width);
  u16(height);
  out
    ..addByte(0x81) // global color table, 4 entries
    ..addByte(0)
    ..addByte(0)
    ..add(const [220, 35, 35, 20, 180, 50, 40, 70, 220, 0, 0, 0]);
  out
    ..addByte(0x21)
    ..addByte(0xff)
    ..addByte(11)
    ..add('NETSCAPE2.0'.codeUnits)
    ..add(const [3, 1, 0, 0, 0]);

  for (var frame = 0; frame < 3; frame++) {
    final pixels = Uint8List(width * height)..fillRange(0, width * height, 3);
    final left = 4 + frame * 15;
    for (var y = 5; y < 13; y++) {
      for (var x = left; x < left + 8; x++) {
        pixels[y * width + x] = frame;
      }
    }
    out.add(const [0x21, 0xf9, 4, 0x09]); // disposal=2, transparency enabled
    u16([7, 11, 15][frame]);
    out.add(const [3, 0, 0x2c]); // transparent index 3
    u16(0);
    u16(0);
    u16(width);
    u16(height);
    out
      ..addByte(0)
      ..add(GifLzw.encode(pixels, 2));
  }
  out.addByte(0x3b);
  return out.toBytes();
}

int? _gifLoopCount(Uint8List bytes) {
  const marker = 'NETSCAPE2.0';
  for (var i = 0; i + marker.length + 4 < bytes.length; i++) {
    if (String.fromCharCodes(bytes.sublist(i, i + marker.length)) == marker &&
        bytes[i + marker.length] == 3 &&
        bytes[i + marker.length + 1] == 1) {
      return bytes[i + marker.length + 2] | (bytes[i + marker.length + 3] << 8);
    }
  }
  return null;
}

void main() {
  final dllPath = Platform.environment['GM_SHIM_DLL_PATH'];
  final shouldRun =
      Platform.isWindows && dllPath != null && File(dllPath).existsSync();

  test(
    'bakeVideoToGif() encodes a real source through the palette pipeline',
    () async {
      final backend = FfmpegDllBackend(
        dllPath: dllPath!,
        pool: FfmpegJobPool(),
      );
      final temp = _RealTempDirService();
      final service = FfmpegService(backend, temp);

      final inputPath = p.join(
        Directory.systemTemp.path,
        'gm_bake_test_input.mp4',
      );
      addTearDown(() async {
        final f = File(inputPath);
        if (f.existsSync()) f.deleteSync();
        await temp.cleanupAll();
      });

      // Real source clip via the same DLL -- not a checked-in fixture, so
      // the test needs nothing beyond gm_shim.dll to run anywhere.
      final source = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=duration=1:size=64x64:rate=10',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        inputPath,
      ], inputPath);
      expect(
        source,
        isA<Ok<File, FfmpegError>>(),
        reason: 'setup: failed to generate real input clip',
      );

      final result = await service.bakeVideoToGif(
        input: File(inputPath),
        scaleW: 32,
        fps: 5,
        durationMs: 500,
      );

      if (result.isErr) {
        fail(
          'bakeVideoToGif failed: ${result.error.message}\n'
          'exitCode=${result.error.exitCode}\n${result.error.stderr}',
        );
      }
      expect(File(result.value.path).existsSync(), isTrue);
      expect(File(result.value.path).lengthSync(), greaterThan(0));
    },
    skip: shouldRun ? false : 'GM_SHIM_DLL_PATH not set to a built gm_shim.dll',
  );

  test(
    'bakeVideoToGif applies clockwise rotation to encoded output dimensions',
    () async {
      final backend = FfmpegDllBackend(
        dllPath: dllPath!,
        pool: FfmpegJobPool(),
      );
      final temp = _RealTempDirService();
      final service = FfmpegService(backend, temp);
      final inputPath = p.join(
        Directory.systemTemp.path,
        'gm_bake_rotate_test_input.mp4',
      );
      addTearDown(() async {
        final f = File(inputPath);
        if (f.existsSync()) f.deleteSync();
        await temp.cleanupAll();
      });

      final source = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=c=black:s=96x64:r=10:d=1',
        '-vf',
        'drawbox=x=0:y=0:w=16:h=12:color=red:t=fill,'
            'drawbox=x=80:y=0:w=16:h=12:color=lime:t=fill,'
            'drawbox=x=0:y=52:w=16:h=12:color=blue:t=fill,'
            'drawbox=x=80:y=52:w=16:h=12:color=yellow:t=fill',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        inputPath,
      ], inputPath);
      expect(
        source,
        isA<Ok<File, FfmpegError>>(),
        reason: 'setup: failed to generate asymmetric input clip',
      );

      final result = await service.bakeVideoToGif(
        input: File(inputPath),
        fps: 5,
        durationMs: 500,
        rotationQuarterTurns: 1,
      );
      if (result.isErr) {
        fail(
          'rotated bakeVideoToGif failed: ${result.error.message}\n'
          'exitCode=${result.error.exitCode}\n${result.error.stderr}',
        );
      }
      final info = await backend.probe(result.value.path);
      expect(info, isNotNull);
      expect(info!.width, 64);
      expect(info.height, 96);
      final gif = img.decodeGif(await File(result.value.path).readAsBytes());
      expect(gif, isNotNull);
      final frame = gif!.frames.first;
      void expectColor(int x, int y, int r, int g, int b) {
        final pixel = frame.getPixel(x, y);
        expect(pixel.r.toInt(), closeTo(r, 45), reason: 'pixel ($x,$y) red');
        expect(pixel.g.toInt(), closeTo(g, 45), reason: 'pixel ($x,$y) green');
        expect(pixel.b.toInt(), closeTo(b, 45), reason: 'pixel ($x,$y) blue');
      }

      // Clockwise transform maps source BL→output TL, TL→TR, BR→BL, TR→BR.
      expectColor(4, 4, 0, 0, 255);
      expectColor(58, 4, 255, 0, 0);
      expectColor(4, 91, 255, 255, 0);
      expectColor(58, 91, 0, 255, 0);
    },
    skip: shouldRun ? false : 'GM_SHIM_DLL_PATH not set to a built gm_shim.dll',
  );

  test(
    'rotated GIF edit keeps odd canvas, alpha, animation timing, and loop metadata',
    () async {
      final backend = FfmpegDllBackend(
        dllPath: dllPath!,
        pool: FfmpegJobPool(),
      );
      final temp = _RealTempDirService();
      final service = FfmpegService(backend, temp);
      final inputPath = p.join(
        Directory.systemTemp.path,
        'gm_bake_transparent_rotate_test.gif',
      );
      final sourceBytes = _transparentAnimatedGif(65, 49);
      final input = File(inputPath)..writeAsBytesSync(sourceBytes);
      addTearDown(() async {
        if (input.existsSync()) input.deleteSync();
        await temp.cleanupAll();
      });

      final source = img.decodeGif(sourceBytes);
      expect(source, isNotNull);
      expect(source!.numFrames, 3);
      expect(source.width, 65);
      expect(source.height, 49);
      expect(_gifLoopCount(sourceBytes), 0);
      expect(source.frames.first.getPixel(0, 0).a.toInt(), 0);

      final result = await service.editGif(
        input: input,
        rotationQuarterTurns: 1,
        loopCount: 3,
      );
      if (result.isErr) {
        fail(
          'rotated editGif failed: ${result.error.message}\n'
          'exitCode=${result.error.exitCode}\n${result.error.stderr}',
        );
      }
      final bytes = await File(result.value.path).readAsBytes();
      final decoded = img.GifDecoder().startDecode(bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 49);
      expect(decoded.height, 65);
      expect(decoded.numFrames, 3);
      expect(decoded.frames.map((frame) => frame.duration), [7, 11, 15]);
      expect(decoded.frames.every((frame) => frame.transparent >= 0), isTrue);
      expect(_gifLoopCount(bytes), 3);
      final rgbaPath = p.join(result.value.parent.path, 'frames.rgba');
      final pixelResult = await backend.run([
        '-y',
        '-i',
        result.value.path,
        '-fps_mode',
        'passthrough',
        '-threads',
        '1',
        '-pix_fmt',
        'rgba',
        '-f',
        'rawvideo',
        rgbaPath,
      ], rgbaPath);
      expect(pixelResult, isA<Ok<File, FfmpegError>>());
      final rgba = await File(rgbaPath).readAsBytes();
      List<int> pixel(int frame, int x, int y) {
        final offset = ((frame * 65 + y) * 49 + x) * 4;
        return rgba.sublist(offset, offset + 4);
      }

      const colors = [
        [220, 35, 35, 255],
        [20, 180, 50, 255],
        [40, 70, 220, 255],
      ];
      for (var i = 0; i < colors.length; i++) {
        expect(pixel(i, 40, 8 + 15 * i), colors[i]);
        expect(pixel(i, 2, 2).last, 0);
      }
    },
    skip: shouldRun ? false : 'GM_SHIM_DLL_PATH not set to a built gm_shim.dll',
  );

  test(
    'inverse turn cancels MP4 display rotation and preserves audio and duration',
    () async {
      final backend = FfmpegDllBackend(
        dllPath: dllPath!,
        pool: FfmpegJobPool(),
      );
      final temp = _RealTempDirService();
      final service = FfmpegService(backend, temp);
      final sourcePath = p.join(
        Directory.systemTemp.path,
        'gm_display_rotate_source.mp4',
      );
      final taggedPath = p.join(
        Directory.systemTemp.path,
        'gm_display_rotate_tagged.mp4',
      );
      addTearDown(() async {
        for (final path in [sourcePath, taggedPath]) {
          final file = File(path);
          if (file.existsSync()) file.deleteSync();
        }
        await temp.cleanupAll();
      });

      final source = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=duration=1.2:size=96x64:rate=10',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440:duration=1.2',
        '-map',
        '0:v:0',
        '-map',
        '1:a:0',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-shortest',
        sourcePath,
      ], sourcePath);
      expect(
        source,
        isA<Ok<File, FfmpegError>>(),
        reason: 'setup: failed to generate audio MP4',
      );

      final tagged = await backend.run([
        '-y',
        '-i',
        sourcePath,
        '-map',
        '0',
        '-c',
        'copy',
        '-metadata:s:v:0',
        'rotate=90',
        taggedPath,
      ], taggedPath);
      expect(
        tagged,
        isA<Ok<File, FfmpegError>>(),
        reason: 'setup: failed to tag display rotation',
      );
      final taggedInfo = await backend.probe(taggedPath);
      expect(taggedInfo, isNotNull);
      expect(
        taggedInfo!.rotationQuarterTurns,
        isNot(0),
        reason: 'fixture must carry a right-angle display matrix',
      );
      expect(taggedInfo.hasAudio, isTrue);

      // FFmpeg autorotates to upright first. Apply inverse correction to
      // restore coded orientation, with output metadata normalized to zero.
      final cancelTurns = (4 - taggedInfo.rotationQuarterTurns) % 4;
      final result = await service.editVideo(
        input: File(taggedPath),
        hasAudio: true,
        mediaInfo: taggedInfo,
        rotationQuarterTurns: cancelTurns,
        encoderCandidates: const ['libx264'],
      );
      if (result.isErr) {
        fail(
          'rotation-cancel encode failed: ${result.error.message}\n'
          'exitCode=${result.error.exitCode}\n${result.error.stderr}',
        );
      }
      final outputInfo = await backend.probe(result.value.path);
      expect(outputInfo, isNotNull);
      expect(outputInfo!.rotationQuarterTurns, 0);
      expect(outputInfo.width, taggedInfo.width);
      expect(outputInfo.height, taggedInfo.height);
      expect(outputInfo.hasAudio, isTrue);
      expect(outputInfo.durationMs, closeTo(taggedInfo.durationMs, 180));
    },
    skip: shouldRun ? false : 'GM_SHIM_DLL_PATH not set to a built gm_shim.dll',
  );
}
