import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_device_preference.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

void main() {
  for (final software in [false, true]) {
    for (final override in [false, true]) {
      test(
        'software=$software override=$override selects one device',
        () async {
          final calls = <String>[];
          final result = await runVideoWithDevicePreference(
            preference: VideoDevicePreference(
              softwareRendering: software,
              useCpu: override,
            ),
            cancelled: () => false,
            cpuPreflight: () async {
              calls.add('preflight');
              return true;
            },
            runCpu: () async {
              calls.add('cpu');
              return 'cpu';
            },
            runGpu: () async {
              calls.add('gpu');
              return 'gpu';
            },
            isRecoverableGpuError: (_) => true,
          );
          final forced = software || override;
          expect(result, forced ? 'cpu' : 'gpu');
          expect(calls, forced ? ['preflight', 'cpu'] : ['gpu']);
        },
      );
    }
  }

  test('recoverable GPU failure checks CPU limits before retry', () async {
    final calls = <String>[];
    final result = await runVideoWithDevicePreference(
      preference: const VideoDevicePreference(
        softwareRendering: false,
        useCpu: false,
      ),
      cancelled: () => false,
      cpuPreflight: () async {
        calls.add('preflight');
        return true;
      },
      runCpu: () async {
        calls.add('cpu');
        return 1;
      },
      runGpu: () async {
        calls.add('gpu');
        throw const VideoGpuUnavailable();
      },
      isRecoverableGpuError: (error) => error is VideoGpuUnavailable,
    );
    expect(result, 1);
    expect(calls, ['gpu', 'preflight', 'cpu']);
  });

  test('failed CPU preflight prevents retry', () async {
    var cpuStarted = false;
    await expectLater(
      runVideoWithDevicePreference(
        preference: const VideoDevicePreference(
          softwareRendering: false,
          useCpu: false,
        ),
        cancelled: () => false,
        cpuPreflight: () async => false,
        runCpu: () async {
          cpuStarted = true;
        },
        runGpu: () async => throw const VideoGpuUnavailable(),
        isRecoverableGpuError: (error) => error is VideoGpuUnavailable,
      ),
      throwsA(isA<VideoCpuUnavailable>()),
    );
    expect(cpuStarted, isFalse);
  });

  test('cancellation during preflight prevents CPU attempt', () async {
    var cancelled = false;
    var cpuStarted = false;
    await expectLater(
      runVideoWithDevicePreference(
        preference: const VideoDevicePreference(
          softwareRendering: true,
          useCpu: false,
        ),
        cancelled: () => cancelled,
        cpuPreflight: () async {
          cancelled = true;
          return true;
        },
        runCpu: () async {
          cpuStarted = true;
        },
        runGpu: () async {},
        isRecoverableGpuError: (_) => true,
      ),
      throwsA(isA<VideoInferenceCancelled>()),
    );
    expect(cpuStarted, isFalse);
  });

  test('unrecoverable GPU errors do not retry', () async {
    var preflight = false;
    await expectLater(
      runVideoWithDevicePreference(
        preference: const VideoDevicePreference(
          softwareRendering: false,
          useCpu: false,
        ),
        cancelled: () => false,
        cpuPreflight: () async {
          preflight = true;
          return true;
        },
        runCpu: () async {},
        runGpu: () async => throw StateError('failure'),
        isRecoverableGpuError: (_) => false,
      ),
      throwsStateError,
    );
    expect(preflight, isFalse);
  });
}
