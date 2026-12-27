class FfmpegProgress {
  const FfmpegProgress({
    required this.fraction,
    this.framesDone,
    this.timeMs,
  });

  final double fraction; // 0.0–1.0
  final int? framesDone;
  final int? timeMs;

  /// Parses one `-progress` key=value line (`frame=`, `out_time_ms=`, …) --
  /// same format whether it arrives over the process backend's stdout pipe
  /// or tailed from a file (the DLL backend, which has no stdout of its own
  /// to pipe progress through).
  static void parseProgressLine(
    String line,
    int? totalFrames,
    int? totalMs,
    void Function(FfmpegProgress)? onProgress,
  ) {
    if (onProgress == null) return;
    if (line.startsWith('frame=')) {
      final frames = int.tryParse(line.substring('frame='.length).trim()) ?? 0;
      if (totalFrames == null || totalFrames <= 0) return;
      final fraction = (frames / totalFrames).clamp(0.0, 1.0);
      onProgress(FfmpegProgress(fraction: fraction, framesDone: frames));
    } else if (line.startsWith('out_time_ms=')) {
      final timeMs = int.tryParse(line.substring('out_time_ms='.length).trim()) ?? 0;
      // out_time_ms is in microseconds in some ffmpeg versions — divide by 1000
      final timeMillis = timeMs ~/ 1000;
      if (totalMs == null || totalMs <= 0) return;
      final fraction = (timeMillis / totalMs).clamp(0.0, 1.0);
      onProgress(FfmpegProgress(fraction: fraction, timeMs: timeMillis));
    }
  }
}

class FfmpegError {
  const FfmpegError({required this.message, this.exitCode, this.stderr})
      : cancelled = false;

  const FfmpegError.cancelled()
      : message = 'Cancelled', exitCode = null, stderr = null, cancelled = true;

  final String message;
  final int? exitCode;
  final String? stderr;
  final bool cancelled;

  @override
  String toString() => 'FfmpegError(exit=$exitCode): $message';
}

class MediaInfo {
  const MediaInfo({
    required this.durationMs,
    required this.width,
    required this.height,
    this.fps,
    this.hasAudio = false,
    int rotationQuarterTurns = 0,
  }) : rotationQuarterTurns = rotationQuarterTurns % 4;

  final int durationMs;
  final int width;
  final int height;
  final double? fps;
  final bool hasAudio;

  /// Clockwise quarter turns needed to display the coded frame upright.
  final int rotationQuarterTurns;

  int get uprightWidth => rotationQuarterTurns.isOdd ? height : width;
  int get uprightHeight => rotationQuarterTurns.isOdd ? width : height;
}

/// Converts FFprobe display-matrix rotation (counter-clockwise degrees) to
/// clockwise correction turns, matching FFmpeg's autorotation filter choice.
/// Legacy `rotate` tags use the same sign once FFmpeg turns them into a matrix.
int parseRotationQuarterTurns(Object? sideDataList, Object? legacyRotate) {
  if (sideDataList is List) {
    for (final item in sideDataList) {
      if (item is Map && item['rotation'] != null) {
        return _rotationDegreesToTurns(item['rotation']);
      }
    }
  }
  return _rotationDegreesToTurns(legacyRotate);
}

int _rotationDegreesToTurns(Object? value) {
  final degrees = double.tryParse(value?.toString() ?? '');
  if (degrees == null || !degrees.isFinite) return 0;
  final turns = (-degrees / 90).round();
  if ((turns * 90 + degrees).abs() >= 1) return 0;
  return turns % 4;
}
