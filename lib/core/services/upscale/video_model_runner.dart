import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../ffmpeg/gm_worker.dart';
import 'video_enhancement_eligibility.dart';

enum VideoModelDevice { cpu, gpu }

typedef VideoGpuMemory = ({int usage, int budget});

abstract interface class PackedVideoModelRunner implements VideoModelRunner {
  VideoGpuMemory? get gpuMemory;
  int? get peakCommitBytes;

  Future<List<Uint8List>> enhancePackedWindow({
    required int width,
    required int height,
    required int coreX,
    required int coreY,
    required int coreWidth,
    required int coreHeight,
    required List<Uint8List> frames,
    required bool Function() cancelled,
  });
}

/// One session processes one bounded window at a time in a child process.
/// Caller starts a new window at each retained interval boundary and transports
/// timestamps separately. No frames are retained between calls.
abstract class VideoModelRunner {
  int get windowSize;
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  });
  Future<void> close();

  static bool hasVerifiedGpu() {
    if (!Platform.isWindows) return false;
    try {
      return _openLibrary()
              .lookupFunction<ffi.Int32 Function(), int Function()>(
                'upscale_video_gpu_verified',
              )() ==
          1;
    } on ArgumentError {
      return false;
    }
  }

  static int? verifiedGpuDriver() {
    if (!Platform.isWindows) return null;
    try {
      final driver = _openLibrary()
          .lookupFunction<ffi.Uint64 Function(), int Function()>(
            'upscale_video_gpu_driver_identity',
          )();
      return driver == 0 ? null : driver;
    } on ArgumentError {
      return null;
    }
  }

  static Future<VideoModelRunner> open(
    String modelPath, {
    VideoModelDevice device = VideoModelDevice.cpu,
    VideoEnhancementTier tier = VideoEnhancementTier.cpu,
    bool Function()? cancelled,
    int intraOpThreads = 0,
    int? processMemoryLimit,
    bool usePacked = false,
    void Function(int? peakCommitBytes)? onPeakCommit,
  }) async {
    if (device == VideoModelDevice.gpu && !hasVerifiedGpu()) {
      throw const VideoGpuUnavailable();
    }
    if (cancelled?.call() ?? false) throw const VideoInferenceCancelled();
    // Dart's native test executable has no worker launcher. Keep its direct
    // model conformance tests separate from the Windows transport smoke test.
    final testExecutable = File(
      Platform.resolvedExecutable,
    ).uri.pathSegments.last.toLowerCase();
    if (Platform.environment['FLUTTER_TEST'] == 'true' &&
        (testExecutable == 'flutter_tester.exe' ||
            testExecutable == 'flutter_tester')) {
      return _IsolateVideoModelRunner.open(
        modelPath,
        device: device,
        tier: tier,
      );
    }
    try {
      final runner = await _ProcessVideoModelRunner.open(
        modelPath,
        device: device,
        tier: tier,
        cancelled: cancelled,
        intraOpThreads: intraOpThreads,
        processMemoryLimit: processMemoryLimit,
        usePacked: usePacked,
        onPeakCommit: onPeakCommit,
      );
      return usePacked ? runner : _ReferenceVideoModelRunner(runner);
    } on GmPullMemoryFailure {
      throw const VideoInferenceMemoryFailure();
    }
  }
}

final class _ReferenceVideoModelRunner implements VideoModelRunner {
  _ReferenceVideoModelRunner(this._runner);

  final _ProcessVideoModelRunner _runner;

  @override
  int get windowSize => _runner.windowSize;

  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) => _runner.enhanceWindow(
    width: width,
    height: height,
    frames: frames,
    cancelled: cancelled,
  );

  @override
  Future<void> close() => _runner.close();
}

final class _ProcessVideoModelRunner implements PackedVideoModelRunner {
  _ProcessVideoModelRunner(
    this._worker,
    this.windowSize,
    this._tier,
    this._onPeakCommit,
  );

  // The coordinator uses a maximum of 57,600 untiled pixels or 192²
  // pixels per overlapping tile. The same mapping holds input and 4× output.
  static const _maxModelPixels = 57600;
  static const _referenceMappingBytes = _maxModelPixels * 15 * 3 * (1 + 16) * 4;
  static const _packedMappingBytes = _maxModelPixels * 15 * 3 * 16;
  final GmPullWorker _worker;
  final VideoEnhancementTier _tier;
  final void Function(int?)? _onPeakCommit;
  @override
  final int windowSize;
  @override
  VideoGpuMemory? gpuMemory;
  @override
  int? get peakCommitBytes => _worker.peakCommitBytes;
  bool _busy = false;
  Future<void>? _closing;

  static Future<_ProcessVideoModelRunner> open(
    String modelPath, {
    required VideoModelDevice device,
    required VideoEnhancementTier tier,
    bool Function()? cancelled,
    required int intraOpThreads,
    required int? processMemoryLimit,
    required bool usePacked,
    required void Function(int?)? onPeakCommit,
  }) async {
    if (intraOpThreads < 0 ||
        (device == VideoModelDevice.gpu && intraOpThreads != 0) ||
        (processMemoryLimit != null && processMemoryLimit <= 0)) {
      throw ArgumentError('Invalid video session options');
    }
    final options = ByteData(20)
      ..setUint32(0, 1, Endian.little)
      ..setUint32(4, device.index, Endian.little)
      ..setUint32(8, intraOpThreads, Endian.little)
      ..setUint64(12, processMemoryLimit ?? 0, Endian.little);
    try {
      final worker = await GmPullWorker.open(
        operation: 6,
        dllPath: _modelLibraryPath(),
        inputPath: File(modelPath).absolute.path,
        arguments: options.buffer.asUint8List(),
        dataCapacity: usePacked ? _packedMappingBytes : _referenceMappingBytes,
        cancelled: cancelled,
        timeout: const Duration(minutes: 2),
      );
      final reply = worker.startup;
      if (reply.code == 0 && reply.payload.length == 20 && reply.data.isEmpty) {
        final window = ByteData.sublistView(
          reply.payload,
        ).getInt32(0, Endian.little);
        if (window == 9 || window == 15) {
          return _ProcessVideoModelRunner(worker, window, tier, onPeakCommit)
            ..gpuMemory = _readGpuMemory(reply.payload, 4);
        }
      }
      await worker.close();
      onPeakCommit?.call(worker.peakCommitBytes);
      _checkStatus(reply.code);
      throw StateError('Video model unavailable: ${reply.diagnostic}');
    } on GmPullCancelled {
      throw const VideoInferenceCancelled();
    }
  }

  static VideoGpuMemory? _readGpuMemory(Uint8List payload, int offset) {
    final bytes = ByteData.sublistView(payload);
    final usage = bytes.getUint64(offset, Endian.little);
    final budget = bytes.getUint64(offset + 8, Endian.little);
    return budget > 0 && usage >= 0 ? (usage: usage, budget: budget) : null;
  }

  static void _checkStatus(int status) {
    if (status == 3) throw const VideoGpuUnavailable();
    if (status == 4) throw const VideoInferenceMemoryFailure();
  }

  Future<GmPullReply> _request(
    int command,
    int width,
    int height,
    bool Function() cancelled, {
    int dataLength = 0,
  }) async {
    try {
      final reply = await _worker.request(
        command,
        first: width,
        second: height,
        dataLength: dataLength,
        cancelled: cancelled,
      );
      _checkStatus(reply.code);
      return reply;
    } on GmPullCancelled {
      throw const VideoInferenceCancelled();
    } on GmPullMemoryFailure {
      throw const VideoInferenceMemoryFailure();
    }
  }

  void _validateDimensions(int width, int height) {
    if (_busy) throw StateError('Video session busy');
    if (!_tier.acceptsDimensions(width, height) ||
        width * height > _maxModelPixels) {
      throw ArgumentError('Invalid inference dimensions');
    }
  }

  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    _validateDimensions(width, height);
    final frameSize = width * height * 3;
    _validateVideoWindow(frames, frameSize, windowSize);
    if (cancelled()) throw const VideoInferenceCancelled();
    _busy = true;
    try {
      final inputSize = frameSize * windowSize;
      final input = Float32List.sublistView(_worker.buffer, 0, inputSize * 4);
      _writeVideoWindow(input, frames, frameSize, windowSize);
      final reply = await _request(1, width, height, cancelled);
      final outputFrameSize = frameSize * 16;
      if (reply.code != 0 ||
          reply.payload.isNotEmpty ||
          reply.data.length != inputSize * 17 * 4) {
        throw StateError(
          'Video inference failed: ${reply.code} ${reply.diagnostic}',
        );
      }
      final output = Float32List.sublistView(reply.data, inputSize * 4);
      return [
        for (var i = 0; i < frames.length; i++)
          Float32List.fromList(
            Float32List.sublistView(
              output,
              i * outputFrameSize,
              (i + 1) * outputFrameSize,
            ),
          ),
      ];
    } finally {
      _busy = false;
    }
  }

  @override
  Future<List<Uint8List>> enhancePackedWindow({
    required int width,
    required int height,
    required int coreX,
    required int coreY,
    required int coreWidth,
    required int coreHeight,
    required List<Uint8List> frames,
    required bool Function() cancelled,
  }) async {
    _validateDimensions(width, height);
    if (coreX < 0 ||
        coreY < 0 ||
        coreWidth <= 0 ||
        coreHeight <= 0 ||
        coreWidth > width - coreX ||
        coreHeight > height - coreY) {
      throw ArgumentError('Invalid inference core');
    }
    final frameBytes = width * height * 3;
    _validateVideoWindow(frames, frameBytes, windowSize);
    if (cancelled()) throw const VideoInferenceCancelled();
    _busy = true;
    try {
      final buffer = _worker.buffer;
      ByteData.sublistView(buffer, 0, 20)
        ..setUint32(0, coreX, Endian.little)
        ..setUint32(4, coreY, Endian.little)
        ..setUint32(8, coreWidth, Endian.little)
        ..setUint32(12, coreHeight, Endian.little)
        ..setUint32(16, frames.length, Endian.little);
      for (var i = 0; i < frames.length; i++) {
        buffer.setAll(20 + i * frameBytes, frames[i]);
      }
      final reply = await _request(
        2,
        width,
        height,
        cancelled,
        dataLength: 20 + frames.length * frameBytes,
      );
      final coreBytes = coreWidth * coreHeight * 16 * 3;
      if (reply.code != 0 ||
          reply.payload.length != 16 ||
          reply.data.length != coreBytes * frames.length) {
        throw StateError(
          'Packed video inference failed: ${reply.code} ${reply.diagnostic}',
        );
      }
      gpuMemory = _readGpuMemory(reply.payload, 0);
      return [
        for (var i = 0; i < frames.length; i++)
          Uint8List.fromList(
            Uint8List.sublistView(
              reply.data,
              i * coreBytes,
              (i + 1) * coreBytes,
            ),
          ),
      ];
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _worker.close();
    _onPeakCommit?.call(_worker.peakCommitBytes);
  }
}

final class _IsolateVideoModelRunner implements VideoModelRunner {
  _IsolateVideoModelRunner(
    this._isolate,
    this._commands,
    this._events,
    this._exit,
    this._tier,
    this.windowSize,
  );

  @override
  final int windowSize;
  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _events;
  final ReceivePort _exit;
  final VideoEnhancementTier _tier;
  Completer<Object?>? _pending;
  Future<void>? _inFlight;
  Future<void>? _closing;
  bool _closed = false;
  bool _dead = false;

  static Future<VideoModelRunner> open(
    String modelPath, {
    required VideoModelDevice device,
    required VideoEnhancementTier tier,
  }) async {
    final events = ReceivePort();
    final exit = ReceivePort();
    final startup = Completer<Object?>();

    events.listen((message) {
      if (!startup.isCompleted) startup.complete(message);
    });
    _IsolateVideoModelRunner? runner;
    var exited = false;
    exit.listen((_) {
      exited = true;
      if (runner != null) runner._dead = true;
      final pending = runner?._pending;
      if (pending != null && !pending.isCompleted) {
        pending.completeError(StateError('Video worker exited unexpectedly'));
      } else if (!startup.isCompleted) {
        startup.completeError(StateError('Video worker exited during startup'));
      }
    });
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_worker, [
        events.sendPort,
        modelPath,
        device,
      ], onExit: exit.sendPort);
      final result = await startup.future;
      if (result is VideoGpuUnavailable) throw result;
      if (result is VideoInferenceMemoryFailure) throw result;
      if (result is! (SendPort, int)) {
        throw StateError('Video model unavailable: $result');
      }
      if (exited) throw StateError('Video worker exited during startup');
      events.close();

      runner = _IsolateVideoModelRunner(
        isolate,
        result.$1,
        events,
        exit,
        tier,
        result.$2,
      );
      return runner;
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      events.close();
      exit.close();
      rethrow;
    }
  }

  /// Input frames use planar RGB float32, normalized to [0, 1]. Short windows
  /// repeat their final frame; returned frames exclude padded results.
  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    if (_closed || _closing != null) throw StateError('Video session closed');
    if (_inFlight != null) throw StateError('Video session busy');
    if (!_tier.acceptsDimensions(width, height)) {
      throw ArgumentError('Invalid inference dimensions');
    }
    final input = padVideoWindow(
      frames,
      width * height * 3,
      windowSize: windowSize,
    );
    if (cancelled()) throw const VideoInferenceCancelled();
    final done = Completer<void>();
    _inFlight = done.future;
    try {
      final result = await _request([input, width, height, frames.length]);
      if (cancelled()) throw const VideoInferenceCancelled();
      if (result is VideoGpuUnavailable) throw result;
      if (result is VideoInferenceMemoryFailure) throw result;
      if (result is String) throw StateError(result);
      return (result as List).cast<Float32List>();
    } finally {
      _inFlight = null;
      done.complete();
    }
  }

  Future<Object?> _request(Object message) async {
    if (_dead) throw StateError('Video worker exited unexpectedly');
    final response = ReceivePort();
    final completer = Completer<Object?>();
    _pending = completer;
    final subscription = response.listen((value) {
      if (!completer.isCompleted) completer.complete(value);
    });
    _commands.send([response.sendPort, message]);
    try {
      return await completer.future;
    } finally {
      _pending = null;
      await subscription.cancel();
      response.close();
    }
  }

  /// Waits for native inference to return before destroying its session.
  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _inFlight;
    try {
      await _request('close');
    } finally {
      _closed = true;
      _events.close();
      _exit.close();
      _isolate.kill(priority: Isolate.immediate);
    }
  }
}

/// A verified GPU is unavailable or was removed during the attempt.
final class VideoGpuUnavailable implements Exception {
  const VideoGpuUnavailable();
}

final class VideoInferenceCancelled implements Exception {
  const VideoInferenceCancelled();
}

final class VideoInferenceMemoryFailure implements Exception {
  const VideoInferenceMemoryFailure();
}

Float32List padVideoWindow(
  List<Float32List> frames,
  int frameSize, {
  required int windowSize,
}) {
  _validateVideoWindow(frames, frameSize, windowSize);
  final input = Float32List(frameSize * windowSize);
  _writeVideoWindow(input, frames, frameSize, windowSize);
  return input;
}

void _validateVideoWindow(
  List<List<num>> frames,
  int frameSize,
  int windowSize,
) {
  if (frames.isEmpty ||
      (windowSize != 9 && windowSize != 15) ||
      frames.length > windowSize ||
      frameSize <= 0 ||
      frames.any((frame) => frame.length != frameSize)) {
    throw ArgumentError('Invalid video window');
  }
}

void _writeVideoWindow(
  Float32List input,
  List<Float32List> frames,
  int frameSize,
  int windowSize,
) {
  for (var i = 0; i < windowSize; i++) {
    input.setRange(
      i * frameSize,
      (i + 1) * frameSize,
      frames[i < frames.length ? i : frames.length - 1],
    );
  }
}

String _modelLibraryPath() =>
    '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}gm_upscale.dll';

ffi.DynamicLibrary _openLibrary() {
  final executableDir = File(Platform.resolvedExecutable).parent.path;
  final test = Platform.environment['FLUTTER_TEST'] == 'true';
  if (Platform.isWindows) {
    final runtimeOverride = test
        ? Platform.environment['UPSCALE_ORT_DLL_PATH']
        : null;
    ffi.DynamicLibrary.open(
      runtimeOverride ??
          '$executableDir${Platform.pathSeparator}onnxruntime.dll',
    );
  }
  final override = test
      ? Platform.environment['UPSCALE_NATIVE_DLL_PATH']
      : null;
  return ffi.DynamicLibrary.open(
    override ?? (Platform.isWindows ? _modelLibraryPath() : 'libgm_upscale.so'),
  );
}

void _worker(List<Object> args) {
  final parent = args[0] as SendPort;
  final commands = ReceivePort();
  ffi.Pointer<ffi.Void> session = ffi.nullptr;
  try {
    final library = _openLibrary();
    final run = library.lookupFunction<_RunNative, _Run>(
      'upscale_video_session_run',
    );
    final close = library.lookupFunction<_CloseNative, _Close>(
      'upscale_video_session_close',
    );
    final getWindowSize = library
        .lookupFunction<
          ffi.Int32 Function(ffi.Pointer<ffi.Void>),
          int Function(ffi.Pointer<ffi.Void>)
        >('upscale_video_session_window_size');
    session = using((arena) {
      final path = (args[1] as String).toNativeUtf8(allocator: arena);
      if (args[2] == VideoModelDevice.gpu) {
        final unavailable = arena<ffi.Int32>();
        final create = library.lookupFunction<_CreateGpuNative, _CreateGpu>(
          'upscale_video_session_create_gpu',
        );
        final handle = create(path, unavailable);
        if (unavailable.value == 4) throw const VideoInferenceMemoryFailure();
        if (unavailable.value != 0) throw const VideoGpuUnavailable();
        return handle;
      }
      return library.lookupFunction<_CreateNative, _Create>(
        'upscale_video_session_create',
      )(path);
    });
    if (session == ffi.nullptr) throw StateError('Session creation failed');
    final windowSize = getWindowSize(session);
    parent.send((commands.sendPort, windowSize));
    commands.listen((message) {
      final request = message as List;
      final reply = request[0] as SendPort;
      final payload = request[1];
      if (payload == 'close') {
        close(session);
        session = ffi.nullptr;
        reply.send(null);
        return;
      }
      try {
        final values = payload as List;
        final window = values[0] as Float32List;
        final width = values[1] as int;
        final height = values[2] as int;
        final count = values[3] as int;
        final outputFrameSize = width * height * 3 * 16;
        final input = calloc<ffi.Float>(window.length);
        final output = calloc<ffi.Float>(outputFrameSize * windowSize);
        try {
          input.asTypedList(window.length).setAll(0, window);
          final status = run(
            session,
            input,
            window.length,
            output,
            outputFrameSize * windowSize,
            width,
            height,
          );
          if (status == 3) throw const VideoGpuUnavailable();
          if (status == 4) throw const VideoInferenceMemoryFailure();
          if (status != 0) throw StateError('Video inference failed: $status');
          final pixels = output.asTypedList(outputFrameSize * windowSize);
          reply.send(
            List.generate(
              count,
              (i) => Float32List.fromList(
                Float32List.sublistView(
                  pixels,
                  i * outputFrameSize,
                  (i + 1) * outputFrameSize,
                ),
              ),
            ),
          );
        } finally {
          calloc.free(input);
          calloc.free(output);
        }
      } catch (error) {
        reply.send(_workerError(error));
      }
    });
  } catch (error) {
    parent.send(_workerError(error));
    commands.close();
  }
}

Object _workerError(Object error) => switch (error) {
  VideoGpuUnavailable() || VideoInferenceMemoryFailure() => error,
  _ => error.toString(),
};

typedef _CreateNative = ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>);
typedef _Create = ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>);
typedef _CreateGpuNative =
    ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>, ffi.Pointer<ffi.Int32>);
typedef _CreateGpu =
    ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>, ffi.Pointer<ffi.Int32>);
typedef _RunNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Float>,
      ffi.Size,
      ffi.Pointer<ffi.Float>,
      ffi.Size,
      ffi.Int32,
      ffi.Int32,
    );
typedef _Run =
    int Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Float>,
      int,
      ffi.Pointer<ffi.Float>,
      int,
      int,
      int,
    );
typedef _CloseNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _Close = void Function(ffi.Pointer<ffi.Void>);
