import 'dart:io';
import 'ffmpeg_backend.dart';
import 'ffmpeg_dll_backend.dart';
import 'ffmpeg_kit_backend.dart';
import 'ffmpeg_process_backend.dart';

/// Windows FFmpeg runs in disposable worker processes. The expected shim path
/// is passed to the worker, which reports native load diagnostics.
abstract final class FfmpegFactory {
  static FfmpegBackend create() {
    if (Platform.isAndroid || Platform.isIOS) {
      return FfmpegKitBackend();
    }
    if (Platform.isWindows) {
      final dllPath = FfmpegDllBackend.expectedPath();
      return FfmpegDllBackend.worker(dllPath: dllPath);
    }
    return FfmpegProcessBackend(
      ffmpegPath: FfmpegProcessBackend.resolveBin('ffmpeg'),
      ffprobePath: FfmpegProcessBackend.resolveBin('ffprobe'),
    );
  }
}
