import 'dart:io';
import 'dart:typed_data';
import 'ffmpeg_progress.dart';
import '../../utils/result.dart';

abstract interface class FfmpegBackend {
  Future<Result<File, FfmpegError>> run(
    List<String> args,
    String outputPath, {
    void Function(FfmpegProgress)? onProgress,
    int? totalFrames,
    int? totalMs,
  });

  Future<MediaInfo?> probe(String inputPath);

  /// One-shot check: does this ffmpeg build list [encoderName] under
  /// `-encoders`? Used to gate the AV1 codec chip (libaom-av1 is absent from
  /// upstream ffmpeg-kit Android builds).
  Future<bool> supportsEncoder(String encoderName);

  Future<void> cancel();
  void dispose();
}

typedef FfmpegFrameWriter = Future<void> Function(Uint8List frame);
typedef FfmpegFrameProducer = Future<void> Function(FfmpegFrameWriter write);

/// Worker-only operation.
abstract interface class FfmpegStreamingBackend {
  /// The producer awaits each write and sends exactly [frameCount] RGB frames
  /// of [frameBytes] bytes before returning.
  Future<Result<File, FfmpegError>> runStreaming(
    List<String> args,
    String outputPath, {
    required int frameBytes,
    required int frameCount,
    required FfmpegFrameProducer produce,
    void Function()? onWorkerExit,
    void Function(FfmpegProgress)? onProgress,
    int? totalMs,
  });
}
