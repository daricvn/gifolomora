// Opt-in probe of the shipped Windows FFmpeg encoder and decoder. This tests
// RGB pixels only; rawvideo has no per-frame timestamps or durations.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/core/utils/result.dart';
import 'package:path/path.dart' as p;

void main() {
  final dll = Platform.environment['GM_SHIM_DLL_PATH'];
  final available = Platform.isWindows && dll != null && File(dll).existsSync();

  test(
    'FFV1 Matroska preserves odd-sized RGB frames',
    () async {
      final dir = await Directory.systemTemp.createTemp('ffv1_probe_');
      addTearDown(() => dir.delete(recursive: true));
      final backend = FfmpegDllBackend(dllPath: dll!);
      addTearDown(backend.dispose);
      final source = p.join(dir.path, 'source.rgb');
      final encoded = p.join(dir.path, 'frames.mkv');
      final decoded = p.join(dir.path, 'decoded.rgb');
      final pixels = Uint8List.fromList(
        List.generate(17 * 13 * 3 * 4, (i) => (i * 73 + i ~/ 11) % 256),
      );
      await File(source).writeAsBytes(pixels);
      final encode = await backend.run([
        '-y',
        '-f',
        'rawvideo',
        '-pixel_format',
        'rgb24',
        '-video_size',
        '17x13',
        '-framerate',
        '10',
        '-i',
        source,
        '-c:v',
        'ffv1',
        '-pix_fmt',
        'gbrp',
        '-f',
        'matroska',
        encoded,
      ], encoded);
      expect(encode, isA<Ok<File, FfmpegError>>());
      final decode = await backend.run([
        '-y',
        '-i',
        encoded,
        '-vsync',
        '0',
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgb24',
        decoded,
      ], decoded);
      expect(decode, isA<Ok<File, FfmpegError>>());
      expect(await File(decoded).readAsBytes(), orderedEquals(pixels));
    },
    skip: available ? false : 'GM_SHIM_DLL_PATH not set to a built gm_shim.dll',
  );
}
