// Windows backend for gm_shim.dll. App requests run in a managed worker.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../utils/logger.dart';
import '../../utils/result.dart';
import 'ffmpeg_backend.dart';
import 'ffmpeg_job_pool.dart';
import 'ffmpeg_progress.dart';
import 'gm_shim_ffi.dart';
import 'gm_worker.dart';

class FfmpegDllBackend implements FfmpegBackend, FfmpegStreamingBackend {
  /// Direct in-process binding retained for legacy tests and diagnostics.
  FfmpegDllBackend({required this.dllPath, FfmpegJobPool? pool})
    : _pool = pool ?? FfmpegJobPool(),
      _shim = GmShim(dllPath),
      _worker = null;

  /// Production Windows backend. Native FFmpeg work runs in disposable host
  /// processes so an engine fault cannot poison the Flutter process heap.
  FfmpegDllBackend.worker({required this.dllPath, FfmpegJobPool? pool})
    : _pool = pool ?? FfmpegJobPool(),
      _shim = null,
      _worker = GmWorker(dllPath);

  final String dllPath;
  final FfmpegJobPool _pool;
  final GmShim? _shim;
  final GmWorker? _worker;

  static const _tag = 'FfmpegDllBackend';

  /// FallbackFfmpegBackend checks FfmpegError.exitCode against this to
  /// trigger the poison switch (§3).
  static const int crashExitCode = gmCrashExitCode;

  final Set<int> _activeSessions = {};
  // Mark queued jobs before they acquire a worker and active jobs before they
  // can report success after the user cancels.
  final Set<int> _cancelRequested = {};
  final Map<int, Completer<void>> _settled = {};
  Future<void>? _cancelInFlight;
  bool _disposed = false;

  /// Returns expected gm_shim.dll path next to executable. This check is
  /// file-only: only the worker process may load FFmpeg's native libraries.
  static String? tryResolvePath() {
    final path = expectedPath();
    if (!File(path).existsSync()) return null;
    return path;
  }

  static String expectedPath() =>
      p.join(File(Platform.resolvedExecutable).parent.path, 'gm_shim.dll');

  @override
  Future<Result<File, FfmpegError>> run(
    List<String> args,
    String outputPath, {
    void Function(FfmpegProgress)? onProgress,
    int? totalFrames,
    int? totalMs,
  }) => _run(
    args,
    outputPath,
    onProgress: onProgress,
    totalFrames: totalFrames,
    totalMs: totalMs,
  );

  @override
  Future<Result<File, FfmpegError>> runStreaming(
    List<String> args,
    String outputPath, {
    required int frameBytes,
    required int frameCount,
    required FfmpegFrameProducer produce,
    void Function()? onWorkerExit,
    void Function(FfmpegProgress)? onProgress,
    int? totalMs,
  }) async {
    final worker = _worker;
    if (worker == null) {
      return const Err(
        FfmpegError(message: 'Raw frame streaming requires a Windows worker.'),
      );
    }
    return _run(
      args,
      outputPath,
      onProgress: onProgress,
      totalFrames: frameCount,
      totalMs: totalMs,
      execute: (sessionId, argv) => worker.executeStreaming(
        sessionId,
        argv,
        frameBytes: frameBytes,
        frameCount: frameCount,
        produce: produce,
        onWorkerExit: onWorkerExit,
      ),
    );
  }

  Future<Result<File, FfmpegError>> _run(
    List<String> args,
    String outputPath, {
    void Function(FfmpegProgress)? onProgress,
    int? totalFrames,
    int? totalMs,
    Future<GmExecResult> Function(int, List<String>)? execute,
  }) async {
    if (_disposed || _cancelInFlight != null) {
      return const Err(FfmpegError.cancelled());
    }
    final sessionId = GmSessionIds.allocate();
    final outputFile = File(outputPath);

    final progressFile = File(
      p.join(
        outputFile.parent.path,
        '.gifolomora_progress_${pid}_$sessionId.txt',
      ),
    );
    final rewrittenArgs = _rewriteProgressArg(args, progressFile.path);
    final argv = ['ffmpeg', ..._cpuFlagsOverride, ...rewrittenArgs];

    Log.d(_tag, 'run(session=$sessionId): ${rewrittenArgs.join(' ')}');

    Timer? tailTimer;
    var lastOffset = 0;
    var pendingLine = '';
    Future<void>? tailInFlight;
    // ponytail: async File I/O instead of the previous *Sync calls — this
    // timer runs on the caller's (UI) isolate, and sync disk reads block it
    // every 150ms for the whole export. Async reads hand the work to the OS
    // thread pool instead.
    Future<void> tailOnce() async {
      try {
        if (!await progressFile.exists()) return;
        final raf = await progressFile.open();
        try {
          final length = await raf.length();
          if (length <= lastOffset) return;
          await raf.setPosition(lastOffset);
          final chunk = String.fromCharCodes(
            await raf.read(length - lastOffset),
          );
          lastOffset = length;
          pendingLine += chunk;
          final lines = pendingLine.split('\n');
          pendingLine = lines.removeLast(); // may be incomplete
          for (final line in lines) {
            FfmpegProgress.parseProgressLine(
              line.trim(),
              totalFrames,
              totalMs,
              onProgress,
            );
          }
        } finally {
          await raf.close();
        }
      } catch (_) {
        // Best-effort: a transient FS error (e.g. AV scan on the temp file)
        // must not surface as run()'s result via the awaits below.
      } finally {
        tailInFlight = null;
      }
    }

    if (onProgress != null) {
      tailTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
        // previous tick still in flight — skip, don't queue
        tailInFlight ??= tailOnce();
      });
    }

    _settled[sessionId] = Completer<void>();
    var canDeleteOutput = false;
    try {
      canDeleteOutput = _worker != null && !await outputFile.exists();
      final result = await _pool.run(() {
        if (_cancelRequested.contains(sessionId)) {
          return Future.value(const GmExecResult(gmCancelledExitCode, ''));
        }
        _activeSessions.add(sessionId);
        return execute?.call(sessionId, argv) ??
            _worker?.execute(sessionId, argv) ??
            _shim!.execute(sessionId, argv);
      });

      tailTimer?.cancel();
      await tailInFlight; // let any in-flight tick finish first
      await tailOnce(); // final catch-up pass, guaranteed to run

      final cancelRequested = _cancelRequested.contains(sessionId);
      if (result.rc == 0 && !cancelRequested) {
        return Ok(outputFile);
      }

      if (result.rc == crashExitCode && !result.isolated) {
        // "Recovered" only in the sense that this call returned. See
        // GmNativeFault: the longjmp left the process heap suspect, and the
        // bill can be presented much later as an uncatchable
        // STATUS_HEAP_CORRUPTION abort in an unrelated job.
        GmNativeFault.mark();
        Log.e(
          _tag,
          'session $sessionId: NATIVE FAULT, engine faulted. Heap state is '
          'now suspect for the rest of this process — a later job may die '
          'with STATUS_HEAP_CORRUPTION. Restart recommended.\n${result.logs}',
        );
        return Err(
          FfmpegError(
            message: 'FFmpeg engine fault (recovered)',
            exitCode: result.rc,
            stderr: result.logs,
          ),
        );
      }

      if ((result.rc == crashExitCode ||
              result.rc == gmWorkerStartupCrashExitCode) &&
          result.isolated) {
        Log.e(
          _tag,
          'session $sessionId: isolated FFmpeg worker failed\n${result.logs}',
        );
      }

      if (result.rc == gmCancelledExitCode ||
          result.rc == gmForcedCancelExitCode ||
          cancelRequested) {
        if (canDeleteOutput && _activeSessions.contains(sessionId)) {
          await _deletePartialOutput(outputFile);
        }
        return const Err(FfmpegError.cancelled());
      }
      if ((result.rc == crashExitCode ||
              result.rc == gmWorkerStartupCrashExitCode) &&
          result.isolated) {
        if (canDeleteOutput) await _deletePartialOutput(outputFile);
        return Err(
          FfmpegError(
            message: gmWorkerFailureMessage(result.rc)!,
            exitCode: result.rc,
            stderr: result.logs,
          ),
        );
      }

      if (result.rc == gmWorkerErrorExitCode && result.isolated) {
        if (canDeleteOutput) await _deletePartialOutput(outputFile);
        Log.e(_tag, 'session $sessionId: ${result.logs}');
        return Err(
          FfmpegError(
            message: gmWorkerFailureMessage(result.rc)!,
            exitCode: result.rc,
            stderr: result.logs,
          ),
        );
      }

      Log.e(
        _tag,
        'session $sessionId failed (rc=${result.rc})\n${result.logs}',
      );
      if (execute != null && canDeleteOutput) {
        await _deletePartialOutput(outputFile);
      }
      return Err(
        FfmpegError(
          message: 'FFmpeg exited with code ${result.rc}',
          exitCode: result.rc,
          stderr: result.logs,
        ),
      );
    } on GmFrameProducerFailure catch (failure) {
      if (canDeleteOutput) await _deletePartialOutput(outputFile);
      if (_cancelRequested.contains(sessionId)) {
        return const Err(FfmpegError.cancelled());
      }
      Error.throwWithStackTrace(failure.error, failure.stackTrace);
    } catch (e, st) {
      Log.e(_tag, 'session $sessionId: backend transport failed', e, st);
      if (canDeleteOutput) await _deletePartialOutput(outputFile);
      if (_cancelRequested.contains(sessionId)) {
        return const Err(FfmpegError.cancelled());
      }
      return Err(
        FfmpegError(
          message: gmWorkerFailureMessage(gmWorkerErrorExitCode)!,
          exitCode: gmWorkerErrorExitCode,
        ),
      );
    } finally {
      tailTimer?.cancel();
      await tailInFlight; // don't delete under an open handle (Windows)
      _activeSessions.remove(sessionId);
      _cancelRequested.remove(sessionId);
      await _deletePartialOutput(progressFile);
      _settled.remove(sessionId)?.complete();
    }
  }

  Future<void> _deletePartialOutput(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      Log.e(_tag, 'Could not remove temporary FFmpeg file', e);
    }
  }

  /// `-cpuflags <value>` prepended to every job when the `GIFOLOMORA_CPUFLAGS`
  /// environment variable is set; empty otherwise, so normal runs are
  /// untouched.
  ///
  /// FFmpeg picks its SIMD kernels at runtime from the host's CPU feature
  /// bits, so a bad asm path is invisible on one machine and fatal on
  /// another — which is the shape of a crash that reproduces on one PC and
  /// not another with the identical binary. `-cpuflags` forces that
  /// selection, turning "works on my machine" into something bisectable in a
  /// single build:
  ///
  ///   set GIFOLOMORA_CPUFLAGS=0          -- pure C, no SIMD at all (slow)
  ///   set GIFOLOMORA_CPUFLAGS=sse4.2     -- cap at SSE4.2
  ///   set GIFOLOMORA_CPUFLAGS=-avx512    -- everything except AVX-512
  ///
  /// Diagnostic knob, not a feature: there is no UI for it on purpose.
  static final List<String> _cpuFlagsOverride = () {
    final v = Platform.environment['GIFOLOMORA_CPUFLAGS'];
    if (v == null || v.trim().isEmpty) return const <String>[];
    Log.e(_tag, 'GIFOLOMORA_CPUFLAGS override active: -cpuflags ${v.trim()}');
    return List<String>.unmodifiable(['-cpuflags', v.trim()]);
  }();

  /// Rewrites the trailing `-progress pipe:1` pair (appended by every
  /// FfmpegCommand builder) to `-progress <path>` -- stdout isn't ours to
  /// pipe through in-process, so we tail a file instead (§4).
  List<String> _rewriteProgressArg(List<String> args, String progressPath) {
    final out = List<String>.of(args);
    for (var i = 0; i < out.length - 1; i++) {
      if (out[i] == '-progress' && out[i + 1] == 'pipe:1') {
        out[i + 1] = progressPath;
      }
    }
    return out;
  }

  @override
  Future<MediaInfo?> probe(String inputPath) async {
    try {
      return await (_worker?.probe(inputPath) ?? _shim!.probe(inputPath));
    } catch (e, st) {
      Log.e(_tag, 'probe failed for $inputPath', e, st);
      return null;
    }
  }

  @override
  Future<bool> supportsEncoder(String encoderName) async {
    try {
      return await (_worker?.supportsEncoder(encoderName) ??
          _shim!.supportsEncoder(encoderName));
    } catch (e) {
      Log.e(_tag, 'supportsEncoder($encoderName) failed', e);
      rethrow;
    }
  }

  @override
  Future<void> cancel() => _cancelInFlight ??= _cancelJobs().whenComplete(
    () => _cancelInFlight = null,
  );

  Future<void> _cancelJobs() async {
    final pending = _settled.values.map((c) => c.future).toList();
    _cancelRequested.addAll(_settled.keys);
    for (final id in _activeSessions) {
      if (_worker case final worker?) {
        worker.cancel(id);
      } else {
        _shim?.cancel(id);
      }
    }
    await Future.wait(pending);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(cancel());
  }
}
