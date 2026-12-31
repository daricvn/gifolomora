import 'video_model_runner.dart';

/// Immutable preferences captured when a processing job starts.
final class VideoDevicePreference {
  const VideoDevicePreference({
    required this.softwareRendering,
    required this.useCpu,
  });

  final bool softwareRendering;
  final bool useCpu;

  bool get forceCpu => softwareRendering || useCpu;
}

final class VideoCpuUnavailable implements Exception {
  const VideoCpuUnavailable();
}

/// Runs a complete enhancement attempt on one device. Each attempt must own and
/// clean its partial output before returning or throwing; a retry starts fresh.
/// Only explicitly recoverable GPU errors trigger a CPU retry.
Future<T> runVideoWithDevicePreference<T>({
  required VideoDevicePreference preference,
  required bool Function() cancelled,
  required Future<bool> Function() cpuPreflight,
  required Future<T> Function() runCpu,
  required Future<T> Function() runGpu,
  required bool Function(Object) isRecoverableGpuError,
}) async {
  void checkCancellation() {
    if (cancelled()) throw const VideoInferenceCancelled();
  }

  Future<T> cpuAttempt() async {
    checkCancellation();
    final allowed = await cpuPreflight();
    checkCancellation();
    if (!allowed) throw const VideoCpuUnavailable();
    final result = await runCpu();
    checkCancellation();
    return result;
  }

  checkCancellation();
  if (preference.forceCpu) return cpuAttempt();
  try {
    final result = await runGpu();
    checkCancellation();
    return result;
  } on Object catch (error) {
    checkCancellation();
    if (!isRecoverableGpuError(error)) rethrow;
    return cpuAttempt();
  }
}
