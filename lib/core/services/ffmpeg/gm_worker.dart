import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../utils/logger.dart';
import 'ffmpeg_backend.dart';
import 'ffmpeg_progress.dart' show MediaInfo;
import 'gm_shim_ffi.dart';

typedef _StartNative =
    Pointer<Void> Function(Pointer<Uint8>, Uint32, Pointer<Uint32>);
typedef _StartDart =
    Pointer<Void> Function(Pointer<Uint8>, int, Pointer<Uint32>);
typedef _PollNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Uint32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );
typedef _PollDart =
    int Function(
      Pointer<Void>,
      Pointer<Uint32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );
typedef _SignalNative = Uint32 Function(Pointer<Void>);
typedef _SignalDart = int Function(Pointer<Void>);
typedef _CloseNative = Void Function(Pointer<Void>);
typedef _CloseDart = void Function(Pointer<Void>);
typedef _WriteFrameNative =
    Uint32 Function(Pointer<Void>, Pointer<Uint8>, Uint32);
typedef _WriteFrameDart = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _PollFrameNative = Int32 Function(Pointer<Void>, Pointer<Uint32>);
typedef _PollFrameDart = int Function(Pointer<Void>, Pointer<Uint32>);
typedef _StartPullNative =
    Pointer<Void> Function(
      Pointer<Uint8>,
      Uint32,
      Pointer<Utf16>,
      Uint32,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
    );
typedef _StartPullDart =
    Pointer<Void> Function(
      Pointer<Uint8>,
      int,
      Pointer<Utf16>,
      int,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
    );
typedef _SubmitPullNative =
    Uint32 Function(Pointer<Void>, Uint32, Int64, Int64);
typedef _SubmitPullDart = int Function(Pointer<Void>, int, int, int);
typedef _PollPullNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );
typedef _PollPullDart =
    int Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );

class _FramePipeFailure implements Exception {
  const _FramePipeFailure(this.message);

  final String message;
}

class GmFrameProducerFailure implements Exception {
  const GmFrameProducerFailure(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

class _FrameInput {
  const _FrameInput(this.bytes, this.count, this.produce, this.onWorkerExit);

  final int bytes;
  final int count;
  final FfmpegFrameProducer produce;
  final void Function()? onWorkerExit;
}

class _WorkerProcess {
  _WorkerProcess(this.handle);

  final Pointer<Void> handle;
  Timer? cancelTimer;
  bool forced = false;
  bool streaming = false;
  bool exited = false;
  bool inputFinished = false;
}

class _Reply {
  _Reply.fromBytes(Uint8List bytes)
    : rc = ByteData.sublistView(bytes).getInt32(0, Endian.little),
      payload = Uint8List.sublistView(bytes, 4),
      diagnostic = '',
      retryableStartupCrash = false;

  const _Reply.startupCrash(this.diagnostic)
    : rc = gmWorkerStartupCrashExitCode,
      payload = null,
      retryableStartupCrash = true;

  const _Reply.failure(this.rc, [this.diagnostic = ''])
    : payload = null,
      retryableStartupCrash = false;

  final int rc;
  final Uint8List? payload;
  final String diagnostic;
  final bool retryableStartupCrash;

  String get text {
    final bytes = payload;
    return bytes == null
        ? diagnostic
        : utf8.decode(bytes, allowMalformed: true);
  }
}

/// Calls the runner's worker launcher. FFmpeg loads in a fresh process for
/// each request. The UI polls for exit without blocking on a native wait.
class GmWorker {
  GmWorker(this.dllPath);

  final String dllPath;
  static const _tag = 'GmWorker';
  static bool _shuttingDown = false;
  static int _nextQueryId = -1;
  static final Set<GmWorker> _active = {};
  final Map<int, _WorkerProcess> _processes = {};
  final Set<int> _pendingIds = {};
  final Set<int> _cancelledIds = {};

  /// Returns false if Windows has not confirmed exit within the shutdown
  /// budget. App exit still closes job handles. Skip the temp wipe in that case.
  static Future<bool> shutdown() async {
    _shuttingDown = true;
    for (final worker in GmPullWorker._active.toList(growable: false)) {
      unawaited(worker.close());
    }
    for (final worker in _active) {
      for (final id in worker._processes.keys) {
        worker.cancel(id);
      }
    }
    final budget = Stopwatch()..start();
    while (_active.isNotEmpty || GmPullWorker._active.isNotEmpty) {
      if (budget.elapsed >= const Duration(seconds: 3)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return true;
  }

  static final _host = DynamicLibrary.executable();
  static final _start = _host.lookupFunction<_StartNative, _StartDart>(
    'gm_worker_start',
  );
  static final _poll = _host.lookupFunction<_PollNative, _PollDart>(
    'gm_worker_poll',
  );
  static final _cancel = _host.lookupFunction<_SignalNative, _SignalDart>(
    'gm_worker_cancel',
  );
  static final _terminate = _host.lookupFunction<_SignalNative, _SignalDart>(
    'gm_worker_terminate',
  );
  static final _close = _host.lookupFunction<_CloseNative, _CloseDart>(
    'gm_worker_close',
  );
  static final _writeFrame = _host
      .lookupFunction<_WriteFrameNative, _WriteFrameDart>(
        'gm_worker_write_frame',
      );
  static final _pollFrame = _host
      .lookupFunction<_PollFrameNative, _PollFrameDart>('gm_worker_poll_frame');
  static final _finishInput = _host.lookupFunction<_SignalNative, _SignalDart>(
    'gm_worker_finish_input',
  );

  Future<GmExecResult> execute(int sessionId, List<String> argv) async {
    final reply = await _run(1, sessionId, argv, sessionId: sessionId);
    return GmExecResult(reply.rc, reply.text, isolated: true);
  }

  Future<GmExecResult> executeStreaming(
    int sessionId,
    List<String> argv, {
    required int frameBytes,
    required int frameCount,
    required FfmpegFrameProducer produce,
    void Function()? onWorkerExit,
  }) async {
    RangeError.checkValueInInterval(frameBytes, 1, 0xffffffff, 'frameBytes');
    if (frameCount <= 0) throw ArgumentError.value(frameCount, 'frameCount');
    final reply = await _run(
      4,
      sessionId,
      argv,
      sessionId: sessionId,
      input: _FrameInput(frameBytes, frameCount, produce, onWorkerExit),
    );
    return GmExecResult(reply.rc, reply.text, isolated: true);
  }

  Future<MediaInfo?> probe(String input) async {
    final reply = await _run(2, _nextQueryId--, [input]);
    final bytes = reply.payload;
    if (reply.rc != 0 ||
        bytes == null ||
        (bytes.length != 28 && bytes.length != 32)) {
      _logQueryFailure('probe', reply);
      return null;
    }
    final data = ByteData.sublistView(bytes);
    final fps = data.getFloat64(16, Endian.little);
    return MediaInfo(
      durationMs: data.getInt64(0, Endian.little),
      width: data.getInt32(8, Endian.little),
      height: data.getInt32(12, Endian.little),
      fps: fps > 0 ? fps : null,
      hasAudio: data.getInt32(24, Endian.little) != 0,
      rotationQuarterTurns: bytes.length >= 32
          ? data.getInt32(28, Endian.little)
          : 0,
    );
  }

  Future<bool> supportsEncoder(String name) async {
    final reply = await _run(3, _nextQueryId--, [name]);
    final bytes = reply.payload;
    if (reply.rc != 0 || bytes == null || bytes.length != 4) {
      _logQueryFailure('supportsEncoder($name)', reply);
      final message = gmWorkerFailureMessage(reply.rc);
      if (message != null) throw StateError(message);
      if (reply.rc != 0) {
        throw StateError('FFmpeg worker encoder check failed.');
      }
      throw StateError('FFmpeg worker returned an invalid encoder response.');
    }
    return ByteData.sublistView(bytes).getInt32(0, Endian.little) != 0;
  }

  void _logQueryFailure(String query, _Reply reply) {
    if (gmWorkerFailureMessage(reply.rc) != null) {
      Log.e(_tag, '$query failed: ${reply.text}');
    }
  }

  void cancel(int id) {
    final process = _processes[id];
    if (process == null) {
      if (_pendingIds.contains(id)) _cancelledIds.add(id);
      return;
    }
    _cancelledIds.add(id);
    if (process.exited) return;
    if (process.streaming) {
      _abortStream(process);
      return;
    }
    if (process.cancelTimer != null) return;
    final error = _cancel(process.handle);
    if (error != 0) Log.e(_tag, 'Could not cancel worker $id (Win32 $error)');
    process.cancelTimer = Timer(const Duration(milliseconds: 900), () {
      final error = _terminate(process.handle);
      process.forced = error == 0;
      if (error != 0) {
        Log.e(_tag, 'Could not terminate worker $id (Win32 $error)');
      }
    });
  }

  void _abortStream(_WorkerProcess process) {
    if (process.exited || process.forced) return;
    final error = _terminate(process.handle);
    process.forced = error == 0;
    if (error != 0) Log.e(_tag, 'Could not abort frame stream (Win32 $error)');
  }

  Future<void> _sendFrame(_WorkerProcess process, Uint8List frame) async {
    final buffer = calloc<Uint8>(frame.length);
    final error = calloc<Uint32>();
    try {
      buffer.asTypedList(frame.length).setAll(0, frame);
      final submit = _writeFrame(process.handle, buffer, frame.length);
      if (submit != 0) {
        throw _FramePipeFailure('Could not submit raw frame (Win32 $submit).');
      }
      while (true) {
        final status = _pollFrame(process.handle, error);
        if (status > 0) return;
        if (status < 0) {
          throw _FramePipeFailure(
            'Could not write raw frame (Win32 ${error.value}).',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    } finally {
      calloc.free(buffer);
      calloc.free(error);
    }
  }

  Future<Object?> _produceFrames(
    _WorkerProcess process,
    _FrameInput input,
  ) async {
    var frames = 0;
    var acceptingFrames = true;
    Future<void>? writing;
    Future<void> write(Uint8List frame) async {
      if (process.exited || process.forced) {
        throw const _FramePipeFailure('FFmpeg frame stream ended early.');
      }
      if (!acceptingFrames ||
          writing != null ||
          frames >= input.count ||
          frame.length != input.bytes) {
        throw StateError(
          'Invalid frame count, size, or concurrent frame write.',
        );
      }
      writing = _sendFrame(process, frame);
      try {
        await writing;
        frames++;
      } finally {
        writing = null;
      }
    }

    try {
      if (process.exited || process.forced) {
        throw const _FramePipeFailure('FFmpeg frame stream ended at startup.');
      }
      await input.produce(write);
      if (writing != null || frames != input.count) {
        throw StateError(
          'Frame producer sent $frames of ${input.count} frames.',
        );
      }
      if (process.exited || process.forced) {
        throw const _FramePipeFailure('FFmpeg frame stream ended before EOF.');
      }
      final error = _finishInput(process.handle);
      if (error != 0) {
        throw _FramePipeFailure(
          'Could not finish raw frame input (Win32 $error).',
        );
      }
      process.inputFinished = true;
      return null;
    } on _FramePipeFailure catch (failure) {
      // The child may still be publishing an error after closing its input.
      // Bound the wait so a pipe failure cannot leave cleanup stalled.
      if (!process.exited && !process.forced) {
        process.cancelTimer = Timer(
          const Duration(milliseconds: 900),
          () => _abortStream(process),
        );
      }
      return failure;
    } catch (error, stack) {
      _abortStream(process);
      return GmFrameProducerFailure(error, stack);
    } finally {
      acceptingFrames = false;
      try {
        await writing;
      } on _FramePipeFailure {
        // The original producer or pipe failure is reported above.
      }
    }
  }

  Future<_Reply> _run(
    int operation,
    int id,
    List<String> args, {
    int sessionId = 0,
    _FrameInput? input,
  }) async {
    if (_shuttingDown) return const _Reply.failure(gmForcedCancelExitCode);
    _pendingIds.add(id);
    final bytes = _encodeRequest(operation, sessionId, [dllPath, ...args]);
    final request = calloc<Uint8>(bytes.length);
    final winError = calloc<Uint32>();
    try {
      request.asTypedList(bytes.length).setAll(0, bytes);
      var retried = false;
      while (true) {
        if (_shuttingDown || _cancelledIds.contains(id)) {
          return const _Reply.failure(gmForcedCancelExitCode);
        }
        winError.value = 0;
        final handle = _start(request, bytes.length, winError);
        if (handle == nullptr) {
          final error = winError.value;
          if (!retried &&
              !_shuttingDown &&
              !_cancelledIds.contains(id) &&
              _isTransientLaunchError(error)) {
            Log.e(
              _tag,
              'Transient worker launch failure (Win32 $error); retrying once.',
            );
            retried = true;
            await Future<void>.delayed(const Duration(milliseconds: 60));
            continue;
          }
          return _Reply.failure(
            gmWorkerErrorExitCode,
            'Could not start FFmpeg worker (Win32 $error).',
          );
        }
        final process = _WorkerProcess(handle)..streaming = input != null;
        final production = input == null
            ? null
            : Future<Object?>.microtask(() => _produceFrames(process, input));
        final reply = await _wait(
          id,
          process,
          beforeClose: production,
          onWorkerExit: input?.onWorkerExit,
        );
        final failure = await production;
        if (input != null) {
          if (_cancelledIds.contains(id)) {
            return const _Reply.failure(gmForcedCancelExitCode);
          }
          if (reply.rc == 0 && !process.inputFinished && !process.forced) {
            return const _Reply.failure(
              gmWorkerErrorExitCode,
              'FFmpeg worker exited before accepting all video frames.',
            );
          }
          if (failure is GmFrameProducerFailure &&
              (reply.rc == 0 || reply.rc == gmForcedCancelExitCode)) {
            throw failure;
          }
          if (failure is _FramePipeFailure &&
              (reply.rc == 0 || reply.rc == gmForcedCancelExitCode)) {
            return _Reply.failure(gmWorkerErrorExitCode, failure.message);
          }
          return reply;
        }
        if (reply.retryableStartupCrash &&
            !retried &&
            !_shuttingDown &&
            !_cancelledIds.contains(id)) {
          Log.e(_tag, 'Worker startup failed; retrying once: ${reply.text}');
          retried = true;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          continue;
        }
        return reply;
      }
    } finally {
      calloc.free(request);
      calloc.free(winError);
      _pendingIds.remove(id);
      _cancelledIds.remove(id);
    }
  }

  Future<_Reply> _wait(
    int id,
    _WorkerProcess process, {
    Future<Object?>? beforeClose,
    void Function()? onWorkerExit,
  }) async {
    _active.add(this);
    _processes[id] = process;
    final code = calloc<Uint32>();
    final ready = calloc<Uint32>();
    final response = calloc<Pointer<Uint8>>();
    final length = calloc<Uint32>();
    try {
      while (true) {
        final status = _poll(process.handle, code, response, length, ready);
        if (status == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          continue;
        }
        if (status < 0) {
          if (process.streaming) _abortStream(process);
          return _Reply.failure(
            gmWorkerErrorExitCode,
            'Could not read FFmpeg worker result (Win32 ${code.value}).',
          );
        }
        if (code.value != 0 || length.value < 4 || response.value == nullptr) {
          if (process.forced) {
            return const _Reply.failure(gmForcedCancelExitCode);
          }
          final hex = code.value.toRadixString(16).padLeft(8, '0');
          if (ready.value == 0) {
            return _Reply.startupCrash(
              'FFmpeg worker exited during startup (Windows exit code 0x$hex).',
            );
          }
          return _Reply.failure(
            gmCrashExitCode,
            'FFmpeg worker exited without a response (Windows exit code 0x$hex).',
          );
        }
        // The native view is valid only until _close runs.
        return _Reply.fromBytes(
          Uint8List.fromList(response.value.asTypedList(length.value)),
        );
      }
    } finally {
      process.cancelTimer?.cancel();
      process.exited = true;
      try {
        try {
          if (!process.inputFinished) onWorkerExit?.call();
        } finally {
          if (beforeClose != null) await beforeClose;
        }
      } finally {
        _processes.remove(id);
        if (_processes.isEmpty) _active.remove(this);
        _close(process.handle);
        calloc.free(code);
        calloc.free(ready);
        calloc.free(response);
        calloc.free(length);
      }
    }
  }

  // Windows resource contention can briefly prevent CreateProcess/job setup.
  // Keep this list narrow: path, image, and permission errors are permanent.
  static bool _isTransientLaunchError(int error) => const {
    8, // ERROR_NOT_ENOUGH_MEMORY
    14, // ERROR_OUTOFMEMORY
    170, // ERROR_BUSY
    1237, // ERROR_RETRY
    1455, // ERROR_COMMITMENT_LIMIT
  }.contains(error);

  // Binary request consumed by RunFfmpegWorker. Strings are length-prefixed
  // UTF-8 so filter arguments and paths never pass through a command shell.
  Uint8List _encodeRequest(int operation, int sessionId, List<String> strings) {
    final encoded = strings.map(utf8.encode).toList(growable: false);
    final size = 16 + encoded.fold<int>(0, (n, s) => n + 4 + s.length);
    final bytes = Uint8List(size);
    final data = ByteData.sublistView(bytes);
    data.setUint32(0, operation, Endian.little);
    data.setInt64(4, sessionId, Endian.little);
    data.setUint32(12, strings.length, Endian.little);
    var offset = 16;
    for (final string in encoded) {
      data.setUint32(offset, string.length, Endian.little);
      offset += 4;
      bytes.setRange(offset, offset + string.length, string);
      offset += string.length;
    }
    return bytes;
  }
}

final class GmPullCancelled implements Exception {
  const GmPullCancelled();
}

final class GmPullMemoryFailure implements Exception {
  const GmPullMemoryFailure();
}

final class GmPullReply {
  const GmPullReply(this.code, this.payload, this.data);

  final int code;
  final Uint8List payload;

  /// Borrowed bytes. Consume before submitting another credit or closing.
  final Uint8List data;

  String get diagnostic => utf8.decode(payload, allowMalformed: true);
}

/// One credit at a time with a reusable data mapping and a separate control
/// response. Native submits and polls only signal/query events on this isolate.
final class GmPullWorker {
  GmPullWorker._(
    this._handle,
    this._data,
    this.dataCapacity,
    this._timeout,
    this._modelWorker,
  );

  static final Set<GmPullWorker> _active = {};
  static final _start = GmWorker._host
      .lookupFunction<_StartPullNative, _StartPullDart>('gm_worker_start_pull');
  static final _submit = GmWorker._host
      .lookupFunction<_SubmitPullNative, _SubmitPullDart>(
        'gm_worker_submit_pull',
      );
  static final _submitWithLength = GmWorker._host
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Uint32, Int64, Int64, Uint32),
        int Function(Pointer<Void>, int, int, int, int)
      >('gm_worker_submit_pull_with_length');
  static final _poll = GmWorker._host
      .lookupFunction<_PollPullNative, _PollPullDart>('gm_worker_poll_pull');
  static final _queryPeak = GmWorker._host
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint64>),
        int Function(Pointer<Void>, Pointer<Uint64>)
      >('gm_worker_peak_process_memory');

  final Pointer<Void> _handle;
  final Pointer<Uint8> _data;
  final int dataCapacity;
  final Duration _timeout;
  final bool _modelWorker;
  Future<void>? _closing;
  bool _requesting = false;
  late final GmPullReply startup;
  int? _peakCommitBytes;
  int? get peakCommitBytes =>
      _closing == null ? _readPeakCommit() : _peakCommitBytes;

  int? _readPeakCommit() {
    if (!_modelWorker) return null;
    return using((arena) {
      final bytes = arena<Uint64>();
      try {
        return _queryPeak(_handle, bytes) == 0 && bytes.value > 0
            ? bytes.value
            : null;
      } on ArgumentError {
        return null;
      }
    });
  }

  /// View remains valid until close. Callers own reads/writes between credits.
  Uint8List get buffer {
    if (_closing != null || _requesting) {
      throw StateError('Worker buffer is unavailable');
    }
    return _data.asTypedList(dataCapacity);
  }

  static Future<GmPullWorker> open({
    required int operation,
    required String dllPath,
    required String inputPath,
    required Uint8List arguments,
    required int dataCapacity,
    bool Function()? cancelled,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (GmWorker._shuttingDown || (cancelled?.call() ?? false)) {
      throw const GmPullCancelled();
    }
    final path = utf8.encode(dllPath);
    final size = 16 + path.length + arguments.length;
    if ((operation != 5 && operation != 6) ||
        dataCapacity <= 0 ||
        dataCapacity > 256 * 1024 * 1024 ||
        size > 65536 ||
        inputPath.contains('\u0000')) {
      throw ArgumentError('Invalid worker startup request');
    }
    final worker = using((arena) {
      final request = arena<Uint8>(size);
      final bytes = request.asTypedList(size);
      ByteData.sublistView(bytes)
        ..setUint32(0, operation, Endian.little)
        ..setUint32(4, 1, Endian.little)
        ..setUint32(8, path.length, Endian.little)
        ..setUint32(12, arguments.length, Endian.little);
      bytes
        ..setAll(16, path)
        ..setAll(16 + path.length, arguments);
      final data = arena<Pointer<Uint8>>();
      final error = arena<Uint32>();
      final handle = _start(
        request,
        size,
        inputPath.toNativeUtf16(allocator: arena),
        dataCapacity,
        data,
        error,
      );
      if (handle == nullptr) {
        if (operation == 6 && _isMemoryError(error.value)) {
          throw const GmPullMemoryFailure();
        }
        throw StateError('Could not start video worker (Win32 ${error.value})');
      }
      return GmPullWorker._(
        handle,
        data.value,
        dataCapacity,
        timeout,
        operation == 6,
      );
    });
    _active.add(worker);
    try {
      worker.startup = await worker._wait(cancelled);
      return worker;
    } catch (_) {
      await worker.close();
      rethrow;
    }
  }

  Future<GmPullReply> request(
    int command, {
    int first = 0,
    int second = 0,
    int dataLength = 0,
    bool Function()? cancelled,
  }) async {
    if (_closing != null) throw const GmPullCancelled();
    if (_requesting) throw StateError('Concurrent worker credit');
    if (dataLength < 0 || dataLength > dataCapacity) {
      throw ArgumentError.value(dataLength, 'dataLength');
    }
    final error = dataLength == 0
        ? _submit(_handle, command, first, second)
        : _submitWithLength(_handle, command, first, second, dataLength);
    if (error != 0) {
      throw StateError('Could not submit video worker credit (Win32 $error)');
    }
    _requesting = true;
    try {
      return await _wait(cancelled);
    } finally {
      _requesting = false;
    }
  }

  Future<GmPullReply> _wait(bool Function()? cancelled) async {
    final response = calloc<Pointer<Uint8>>();
    final length = calloc<Uint32>();
    final dataLength = calloc<Uint32>();
    final error = calloc<Uint32>();
    final watch = Stopwatch()..start();
    try {
      while (true) {
        if (_closing != null || (cancelled?.call() ?? false)) {
          await close();
          throw const GmPullCancelled();
        }
        final result = _poll(_handle, response, length, dataLength, error);
        if (result == 1) {
          final control = response.value.asTypedList(length.value);
          return GmPullReply(
            ByteData.sublistView(control).getInt32(0, Endian.little),
            Uint8List.fromList(Uint8List.sublistView(control, 4)),
            _data.asTypedList(dataLength.value),
          );
        }
        if (result < 0) {
          if (_modelWorker && _isMemoryError(error.value)) {
            throw const GmPullMemoryFailure();
          }
          final code = error.value.toRadixString(16).padLeft(8, '0');
          throw StateError(
            result == -2
                ? 'Video worker exited without a response (Windows exit code 0x$code)'
                : 'Invalid video worker response (Win32 ${error.value})',
          );
        }
        if (watch.elapsed >= _timeout) {
          await close();
          throw TimeoutException('Video worker did not complete its credit');
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    } finally {
      calloc.free(response);
      calloc.free(length);
      calloc.free(dataLength);
      calloc.free(error);
    }
  }

  static bool _isMemoryError(int code) => switch (code) {
    8 || 14 || 1455 || 0xc0000017 || 0xc000012d => true,
    _ => false,
  };

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final code = calloc<Uint32>();
    final response = calloc<Pointer<Uint8>>();
    final length = calloc<Uint32>();
    final ready = calloc<Uint32>();
    try {
      GmWorker._cancel(_handle);
      final watch = Stopwatch()..start();
      var terminated = false;
      while (GmWorker._poll(_handle, code, response, length, ready) == 0) {
        if (!terminated && watch.elapsedMilliseconds >= 900) {
          terminated = true;
          final error = GmWorker._terminate(_handle);
          if (error != 0) {
            Log.e(
              GmWorker._tag,
              'Could not terminate video worker (Win32 $error)',
            );
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    } finally {
      try {
        _peakCommitBytes = _readPeakCommit();
      } finally {
        GmWorker._close(_handle);
        _active.remove(this);
        calloc.free(code);
        calloc.free(response);
        calloc.free(length);
        calloc.free(ready);
      }
    }
  }
}
