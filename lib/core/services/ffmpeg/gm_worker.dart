import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../utils/logger.dart';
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

class _WorkerProcess {
  _WorkerProcess(this.handle);

  final Pointer<Void> handle;
  Timer? cancelTimer;
  bool forced = false;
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
    for (final worker in _active) {
      for (final id in worker._processes.keys) {
        worker.cancel(id);
      }
    }
    final budget = Stopwatch()..start();
    while (_active.isNotEmpty) {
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

  Future<GmExecResult> execute(int sessionId, List<String> argv) async {
    final reply = await _run(1, sessionId, argv, sessionId: sessionId);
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

  Future<_Reply> _run(
    int operation,
    int id,
    List<String> args, {
    int sessionId = 0,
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
          if (!retried && !_shuttingDown && !_cancelledIds.contains(id) &&
              _isTransientLaunchError(error)) {
            Log.e(_tag, 'Transient worker launch failure (Win32 $error); retrying once.');
            retried = true;
            await Future<void>.delayed(const Duration(milliseconds: 60));
            continue;
          }
          return _Reply.failure(
            gmWorkerErrorExitCode,
            'Could not start FFmpeg worker (Win32 $error).',
          );
        }
        final reply = await _wait(id, _WorkerProcess(handle));
        if (reply.retryableStartupCrash && !retried && !_shuttingDown &&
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

  Future<_Reply> _wait(int id, _WorkerProcess process) async {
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
      _processes.remove(id);
      if (_processes.isEmpty) _active.remove(this);
      _close(process.handle);
      calloc.free(code);
      calloc.free(ready);
      calloc.free(response);
      calloc.free(length);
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
