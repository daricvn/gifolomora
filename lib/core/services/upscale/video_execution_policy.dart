import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'video_model_runner.dart';

typedef VideoExecutionHardware = ({
  String cpuClass,
  int physicalCores,
  int logicalCores,
});

typedef VideoExecutionHeadroom = ({
  int availableRam,
  int remainingCommit,
  bool batterySaver,
});

// With the fixed production grid, raster width and height determine the
// complete set of interior and clipped edge shapes.
typedef VideoExecutionProfileKey = ({
  String modelHash,
  String runtimeHash,
  VideoModelDevice device,
  String gpuDriver,
  int width,
  int height,
  VideoExecutionHardware hardware,
  int intraOpThreads,
  int sessions,
  bool lookahead,
});

final class VideoExecutionProfile {
  const VideoExecutionProfile({
    required this.key,
    required this.peakCommitBytes,
    required this.remainingDemandBytes,
    required this.gpuDemandBytes,
    required this.timeRatioToBestSerial,
  });

  final VideoExecutionProfileKey key;
  final int peakCommitBytes;

  /// Measured codec and app demand plus mappings, replay and result queues.
  final int remainingDemandBytes;
  final int gpuDemandBytes;
  final double timeRatioToBestSerial;
}

final class VideoExecutionPolicy {
  const VideoExecutionPolicy.serial()
    : sessions = 1,
      lookahead = false,
      intraOpThreads = 0,
      processMemoryLimit = null,
      _profile = null,
      _headroom = null;

  VideoExecutionPolicy._(VideoExecutionProfile profile, this._headroom)
    : sessions = profile.key.sessions,
      lookahead = profile.key.lookahead,
      intraOpThreads = profile.key.intraOpThreads,
      processMemoryLimit = (profile.peakCommitBytes * 5 + 3) ~/ 4,
      _profile = profile;

  // Promote a profile only after packaged RGB, memory and release timings pass.
  static const shippedProfiles = <VideoExecutionProfile>[];

  final int sessions;
  final bool lookahead;
  final int intraOpThreads;
  final int? processMemoryLimit;
  final VideoExecutionProfile? _profile;
  final VideoExecutionHeadroom? Function()? _headroom;

  static Future<VideoExecutionPolicy> forWindowsJob({
    required List<VideoExecutionProfile> profiles,
    required String modelHash,
    required VideoModelDevice device,
    required int width,
    required int height,
  }) async {
    final candidates = profiles.where((profile) {
      final key = profile.key;
      return key.modelHash == modelHash &&
          key.device == device &&
          key.width == width &&
          key.height == height;
    }).toList();
    if (candidates.isEmpty) return const VideoExecutionPolicy.serial();
    final hardware = windowsHardware();
    if (hardware == null) return const VideoExecutionPolicy.serial();
    final gpu = device == VideoModelDevice.gpu;
    final driver = gpu ? VideoModelRunner.verifiedGpuDriver() : 0;
    if (driver == null) return const VideoExecutionPolicy.serial();
    final runtime = <String>[];
    try {
      final directory = p.dirname(Platform.resolvedExecutable);
      for (final dll in ['onnxruntime.dll', if (gpu) 'DirectML.dll']) {
        final digest = await sha256
            .bind(File(p.join(directory, dll)).openRead())
            .first;
        runtime.add(digest.toString());
      }
    } on FileSystemException {
      return const VideoExecutionPolicy.serial();
    }
    candidates.sort(
      (a, b) => a.timeRatioToBestSerial.compareTo(b.timeRatioToBestSerial),
    );
    for (final profile in candidates) {
      final key = profile.key;
      if (key.hardware != hardware ||
          key.runtimeHash != runtime.join('/') ||
          key.gpuDriver != (gpu ? driver.toRadixString(16) : '')) {
        continue;
      }
      final policy = qualify(
        key: key,
        profiles: [profile],
        headroom: windowsHeadroom,
      );
      if (policy._profile != null) return policy;
    }
    return const VideoExecutionPolicy.serial();
  }

  static VideoExecutionPolicy qualify({
    required VideoExecutionProfileKey key,
    required Iterable<VideoExecutionProfile> profiles,
    required VideoExecutionHeadroom? Function() headroom,
  }) {
    if (key.sessions < 1 ||
        key.sessions > 2 ||
        (key.sessions == 1 && !key.lookahead) ||
        (key.device == VideoModelDevice.gpu &&
            (key.sessions != 1 || key.intraOpThreads != 0)) ||
        (key.sessions == 2 &&
            (key.hardware.physicalCores < 8 ||
                key.intraOpThreads != (key.hardware.physicalCores - 2) ~/ 2))) {
      return const VideoExecutionPolicy.serial();
    }
    for (final profile in profiles) {
      if (profile.key != key ||
          profile.peakCommitBytes <= 0 ||
          profile.remainingDemandBytes <= 0 ||
          (key.device == VideoModelDevice.gpu && profile.gpuDemandBytes <= 0) ||
          !(profile.timeRatioToBestSerial > 0 &&
              profile.timeRatioToBestSerial < 1)) {
        continue;
      }
      final policy = VideoExecutionPolicy._(profile, headroom);
      if (policy._hasHostHeadroom(policy.sessions)) return policy;
    }
    return const VideoExecutionPolicy.serial();
  }

  bool _hasHostHeadroom(int workers) {
    final snapshot = _headroom?.call();
    final profile = _profile;
    if (snapshot == null || profile == null || snapshot.batterySaver) {
      return false;
    }
    final demand = workers * processMemoryLimit! + profile.remainingDemandBytes;
    return demand <=
        math.min(snapshot.availableRam, snapshot.remainingCommit) ~/ 2;
  }

  bool canContinue({
    required int workers,
    required bool lookahead,
    VideoGpuMemory? gpuMemory,
  }) {
    if (workers == 1 && !lookahead) return true;
    if (workers < 1 ||
        workers > sessions ||
        (lookahead && !this.lookahead) ||
        !_hasHostHeadroom(workers)) {
      return false;
    }
    final profile = _profile!;
    return profile.key.device == VideoModelDevice.cpu ||
        (gpuMemory != null &&
            gpuMemory.budget - gpuMemory.usage >= profile.gpuDemandBytes);
  }

  static VideoExecutionHeadroom? windowsHeadroom() {
    if (!Platform.isWindows) return null;
    try {
      final kernel = ffi.DynamicLibrary.open('kernel32.dll');
      final performance = kernel
          .lookupFunction<
            ffi.Int32 Function(
              ffi.Pointer<_PerformanceInformation>,
              ffi.Uint32,
            ),
            int Function(ffi.Pointer<_PerformanceInformation>, int)
          >('K32GetPerformanceInfo');
      final power = kernel
          .lookupFunction<
            ffi.Int32 Function(ffi.Pointer<ffi.Uint8>),
            int Function(ffi.Pointer<ffi.Uint8>)
          >('GetSystemPowerStatus');
      return using((arena) {
        final info = arena<_PerformanceInformation>();
        final status = arena<ffi.Uint8>(12);
        final size = ffi.sizeOf<_PerformanceInformation>();
        info.ref.size = size;
        if (performance(info, size) == 0 ||
            power(status) == 0 ||
            status[3] > 1 ||
            info.ref.pageSize <= 0 ||
            info.ref.commitLimit < info.ref.commitTotal) {
          return null;
        }
        return (
          availableRam: info.ref.physicalAvailable * info.ref.pageSize,
          remainingCommit:
              (info.ref.commitLimit - info.ref.commitTotal) * info.ref.pageSize,
          batterySaver: status[3] == 1,
        );
      });
    } on ArgumentError {
      return null;
    }
  }

  static VideoExecutionHardware? windowsHardware() {
    final cpuClass = Platform.environment['PROCESSOR_IDENTIFIER'];
    if (!Platform.isWindows || cpuClass == null || cpuClass.isEmpty) {
      return null;
    }
    try {
      final topology = ffi.DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
            ffi.Int32 Function(
              ffi.Int32,
              ffi.Pointer<ffi.Uint8>,
              ffi.Pointer<ffi.Uint32>,
            ),
            int Function(int, ffi.Pointer<ffi.Uint8>, ffi.Pointer<ffi.Uint32>)
          >('GetLogicalProcessorInformationEx');
      return using((arena) {
        final length = arena<ffi.Uint32>();
        const relationProcessorCore = 0;
        topology(relationProcessorCore, ffi.nullptr, length);
        final capacity = length.value;
        if (capacity == 0 || capacity > 1024 * 1024) return null;
        final records = arena<ffi.Uint8>(capacity);
        if (topology(relationProcessorCore, records, length) == 0 ||
            length.value > capacity) {
          return null;
        }
        final buffer = records.cast<ffi.Uint32>();
        var physicalCores = 0;
        for (var offset = 0; offset < length.value;) {
          if (length.value - offset < 8) return null;
          final size = buffer[offset ~/ 4 + 1];
          if (size < 8 ||
              size % 4 != 0 ||
              size > length.value - offset ||
              buffer[offset ~/ 4] != relationProcessorCore) {
            return null;
          }
          physicalCores++;
          offset += size;
        }
        return physicalCores > 0
            ? (
                cpuClass: cpuClass,
                physicalCores: physicalCores,
                logicalCores: Platform.numberOfProcessors,
              )
            : null;
      });
    } on ArgumentError {
      return null;
    }
  }
}

final class _PerformanceInformation extends ffi.Struct {
  @ffi.Uint32()
  external int size;
  @ffi.Size()
  external int commitTotal;
  @ffi.Size()
  external int commitLimit;
  @ffi.Size()
  external int commitPeak;
  @ffi.Size()
  external int physicalTotal;
  @ffi.Size()
  external int physicalAvailable;
  @ffi.Size()
  external int systemCache;
  @ffi.Size()
  external int kernelTotal;
  @ffi.Size()
  external int kernelPaged;
  @ffi.Size()
  external int kernelNonpaged;
  @ffi.Size()
  external int pageSize;
  @ffi.Uint32()
  external int handleCount;
  @ffi.Uint32()
  external int processCount;
  @ffi.Uint32()
  external int threadCount;
}
