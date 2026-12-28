import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../ffmpeg/ffmpeg_command.dart';
import '../ffmpeg/ffmpeg_dll_backend.dart';
import '../ffmpeg/gm_shim_ffi.dart';
import '../ffmpeg/gm_worker.dart';
import '../files/temp_file_service.dart';
import '../../utils/logger.dart';
import 'record_settings_service.dart' show RecordOutputResolution;
import 'record_target.dart';

enum RecordStatus { idle, recording, paused, finalizing }

/// Audio capture selection for one recording session.
class RecordAudioOptions {
  const RecordAudioOptions({
    this.captureMic = false,
    this.captureSystemAudio = false,
    this.micDeviceName,
  });

  final bool captureMic;
  final bool captureSystemAudio;

  /// dshow device name (e.g. `Microphone (Realtek(R) Audio)`); required when
  /// [captureMic] is true.
  final String? micDeviceName;
}

/// Narrow interface the recorder talks to for system-audio capture —
/// implemented by [NativeWindowChannel] on Windows; fakeable in tests.
abstract interface class LoopbackController {
  Future<void> start(String wavPath);
  Future<int> stop();
}

/// Narrow interface the recorder talks to for running ffmpeg -- gm_execute/
/// gm_cancel stand in for the old Process.start/stdin "q" pair. Fakeable in
/// tests; the real implementation is [GmShimRecorderEngine].
abstract interface class RecorderEngine {
  Future<GmExecResult> execute(int sessionId, List<String> argv);
  void cancel(int sessionId);
}

class GmShimRecorderEngine implements RecorderEngine {
  /// Direct DLL binding for native integration tests.
  GmShimRecorderEngine(String dllPath) : this._direct(GmShim(dllPath));

  GmShimRecorderEngine._direct(GmShim shim) : this._(shim.execute, shim.cancel);

  GmShimRecorderEngine._worker(GmWorker worker)
      : this._(worker.execute, worker.cancel);

  GmShimRecorderEngine._(this._execute, this._cancel);

  final Future<GmExecResult> Function(int, List<String>) _execute;
  final void Function(int) _cancel;

  @override
  Future<GmExecResult> execute(int sessionId, List<String> argv) =>
      _execute(sessionId, argv);

  @override
  void cancel(int sessionId) => _cancel(sessionId);

  /// Checks for the DLL file. The worker validates it when opening it.
  static RecorderEngine? tryCreate() {
    if (!Platform.isWindows) return null;
    final path = FfmpegDllBackend.tryResolvePath();
    return path == null ? null : GmShimRecorderEngine._worker(GmWorker(path));
  }
}

const int kMaxRecordSeconds = 600;

/// Seconds left before the 10-minute cap, given [finishedElapsed] already
/// banked from prior segments. Belt-and-braces alongside the controller's
/// 500ms tick — even a hung Dart timer can't push a single segment's `-t`
/// past the remaining budget.
int remainingCaptureSeconds(Duration finishedElapsed) =>
    kMaxRecordSeconds - finishedElapsed.inSeconds;

/// Parses `ffmpeg -list_devices true -f dshow -i dummy` log text for the
/// first DirectShow **audio** device name (ffmpeg lists audio after video;
/// the "DirectShow audio devices" header marks the start of the section).
String? parseDshowDefaultMicName(String stderrText) {
  bool inAudioSection = false;
  for (final line in stderrText.split('\n')) {
    if (line.contains('DirectShow audio devices')) {
      inAudioSection = true;
      continue;
    }
    if (line.contains('DirectShow video devices')) {
      inAudioSection = false;
      continue;
    }
    if (!inAudioSection) continue;
    final match = RegExp(r'"([^"]+)"').firstMatch(line);
    if (match != null) return match.group(1);
  }
  return null;
}

/// Owns ffmpeg sessions directly via [RecorderEngine] (not
/// `FfmpegBackend.run()` — that API is job-shaped; recording is open-ended
/// and cancel-controlled). Segment-per-resume: ffmpeg has no pause, so
/// pause/resume stops one segment and starts the next; stop() concatenates
/// all segments (+ muxes system audio) into one output file.
class ScreenRecorderService {
  // `loopback` is the public param name; `this._loopback` would leak the
  // private field name into the constructor's named-arg API.
  ScreenRecorderService({
    LoopbackController? loopback,
    TempFileService? temp,
    RecorderEngine? engine,
  })  : _loopback = loopback, // ignore: prefer_initializing_formals
        _temp = temp ?? TempFileService(),
        _engine = engine ?? GmShimRecorderEngine.tryCreate();

  static const _tag = 'ScreenRecorderService';

  final LoopbackController? _loopback;
  final TempFileService _temp;
  final RecorderEngine? _engine;

  final _statusController = StreamController<RecordStatus>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  Stream<RecordStatus> get status$ => _statusController.stream;
  Stream<String> get errors$ => _errorController.stream;

  RecordStatus _status = RecordStatus.idle;
  RecordStatus get status => _status;

  String? _jobDir;
  RecordTarget? _monitor;
  RecordAudioOptions _audio = const RecordAudioOptions();
  RecordOutputResolution _resolution = RecordOutputResolution.original;

  int _segmentIndex = 0;
  int? _currentSessionId;
  Future<GmExecResult>? _segmentFuture;
  bool _expectingExit = false;
  final _videoSegments = <String>[];
  final _wavSegments = <String>[];

  Duration _finishedElapsed = Duration.zero;
  final _segmentStopwatch = Stopwatch();

  double? _syncOffsetSeconds;
  String? _cachedMicDeviceName;
  String? _stopNotice;

  /// Friendly note for UI after an ordinary Stop. Detailed worker output
  /// stays in logs; callers consume this once after stop() completes.
  String? takeStopNotice() {
    final notice = _stopNotice;
    _stopNotice = null;
    return notice;
  }

  Duration get elapsed =>
      _finishedElapsed +
      (_status == RecordStatus.recording
          ? _segmentStopwatch.elapsed
          : Duration.zero);

  void _setStatus(RecordStatus s) {
    _status = s;
    _statusController.add(s);
  }

  /// Parses `ffmpeg -list_devices true -f dshow -i dummy` log output for the
  /// first listed DirectShow audio device name. Cached per session.
  Future<String?> discoverDefaultMicDeviceName() async {
    if (_cachedMicDeviceName != null) return _cachedMicDeviceName;
    final engine = _engine;
    if (engine == null) return null;
    try {
      final result = await engine.execute(
        GmSessionIds.allocate(),
        ['ffmpeg', ...FfmpegCommand.listDshowDevicesArgs()],
      );
      _cachedMicDeviceName = parseDshowDefaultMicName(result.logs);
      return _cachedMicDeviceName;
    } catch (e) {
      Log.e(_tag, 'mic device discovery failed', e);
    }
    return null;
  }

  Future<void> start(
    RecordTarget monitor,
    RecordAudioOptions audio, {
    RecordOutputResolution resolution = RecordOutputResolution.original,
    String? saveDirectory,
  }) async {
    if (_status != RecordStatus.idle) return;
    _stopNotice = null;
    if (_engine == null) {
      _errorController.add(
          'Screen recording is unavailable. Restart the app and try again.');
      return;
    }
    _monitor = monitor;
    _audio = audio;
    _resolution = resolution;
    _jobDir = await _temp.createJobDir(baseDirOverride: saveDirectory);
    _segmentIndex = 0;
    _videoSegments.clear();
    _wavSegments.clear();
    _finishedElapsed = Duration.zero;
    _syncOffsetSeconds = null;
    await _startSegment();
  }

  Future<void> resume() async {
    if (_status != RecordStatus.paused) return;
    await _startSegment();
  }

  Future<void> _startSegment() async {
    final monitor = _monitor!;
    final jobDir = _jobDir!;
    final remaining = remainingCaptureSeconds(_finishedElapsed);
    if (remaining <= 0) {
      await stop();
      return;
    }
    final videoPath =
        p.join(jobDir, 'seg_${_segmentIndex.toString().padLeft(3, '0')}.mkv');
    final args = FfmpegCommand.screenCapture(
      outputPath: videoPath,
      offsetX: monitor.physicalX,
      offsetY: monitor.physicalY,
      width: monitor.physicalW,
      height: monitor.physicalH,
      durationSeconds: remaining,
      micDeviceName: _audio.captureMic ? _audio.micDeviceName : null,
      targetHeight: _resolution.targetHeight,
    );

    final tProcessStart = DateTime.now();
    final sessionId = GmSessionIds.allocate();
    _currentSessionId = sessionId;
    _expectingExit = false;
    final future = _engine!.execute(sessionId, ['ffmpeg', ...args]);
    _segmentFuture = future;
    future.then(
      (result) => _onSegmentExit(sessionId, result, videoPath),
      onError: (Object e, StackTrace st) =>
          _onSegmentError(sessionId, videoPath, e, st),
    );

    if (_audio.captureSystemAudio && _loopback != null) {
      final wavPath = p.join(
          jobDir, 'seg_${_segmentIndex.toString().padLeft(3, '0')}.wav');
      try {
        await _loopback.start(wavPath);
      } catch (e) {
        // WASAPI start failed after the video segment already launched —
        // cancel it, or it records headless for up to 10 minutes with
        // status still idle/paused and no way to stop it from the UI.
        _expectingExit = true;
        _engine.cancel(sessionId);
        _currentSessionId = null;
        _segmentFuture = null;
        rethrow;
      }
      if (_currentSessionId != sessionId) {
        // The worker may have failed while WASAPI was starting.
        await _loopback.stop();
        return;
      }
      _wavSegments.add(wavPath);
      _syncOffsetSeconds ??=
          DateTime.now().difference(tProcessStart).inMilliseconds / 1000.0;
    }

    _segmentStopwatch
      ..reset()
      ..start();
    _segmentIndex++;
    _setStatus(RecordStatus.recording);
  }

  void _onSegmentExit(int sessionId, GmExecResult result, String videoPath) {
    _reportIfNativeFault(sessionId, result);
    if (_expectingExit) return; // pause()/stop() already handled bookkeeping
    if (_currentSessionId != sessionId) return; // a stale future, already superseded
    Log.e(_tag,
        'ffmpeg segment exited unexpectedly (rc=${result.rc})\n${result.logs}');
    final reason = switch (result.rc) {
      gmWorkerErrorExitCode => 'Screen recording could not launch.',
      gmWorkerStartupCrashExitCode =>
        'Screen recording worker crashed during startup.',
      gmCrashExitCode => 'Screen recording engine crashed.',
      _ => gmWorkerFailureMessage(result.rc) ??
          'The video capture process stopped unexpectedly.',
    };
    _handleSegmentDeath(videoPath, reason, requireFile: result.isolated);
  }

  // Both _onSegmentExit (via future.then) and _stopCurrentSegment (via await)
  // see the same result; report each session once.
  int? _faultReportedFor;

  /// Logs native faults even when an ordinary Stop expected the worker to exit.
  void _reportIfNativeFault(int sessionId, GmExecResult result) {
    if (result.rc != gmCrashExitCode) return;
    if (_faultReportedFor == sessionId) return;
    _faultReportedFor = sessionId;
    if (result.isolated) {
      Log.e(_tag, 'FFmpeg recording worker $sessionId crashed.\n${result.logs}');
      return;
    }
    GmNativeFault.mark();
    Log.e(
        _tag,
        'session $sessionId: NATIVE FAULT during capture (rc=${result.rc}). '
        'Heap state is now suspect for the rest of this process — a later '
        'export may die with STATUS_HEAP_CORRUPTION. Restart recommended.\n'
        '${result.logs}');
  }

  /// Same bookkeeping as [_onSegmentExit] for a segment future that *throws*
  /// — without this, a throw leaves status stuck at `recording` plus an
  /// unhandled async exception.
  void _onSegmentError(
      int sessionId, String videoPath, Object e, StackTrace st) {
    if (_expectingExit) return;
    if (_currentSessionId != sessionId) return;
    Log.e(_tag, 'ffmpeg segment future threw', e, st);
    _handleSegmentDeath(videoPath,
        'Screen recording stopped unexpectedly. Try recording again.',
        requireFile: true);
  }

  void _rememberSegment(String videoPath, {required bool requireFile}) {
    // MKV has no moov atom to lose — a killed/crashed segment is still
    // recoverable if it wrote video. A failed worker launch writes nothing.
    if (!requireFile || File(videoPath).existsSync()) {
      _videoSegments.add(videoPath);
      _finishedElapsed += _segmentStopwatch.elapsed;
    } else {
      _wavSegments.remove(p.setExtension(videoPath, '.wav'));
    }
    _segmentStopwatch.stop();
  }

  Future<void> _handleSegmentDeath(String videoPath, String message,
      {required bool requireFile}) async {
    _rememberSegment(videoPath, requireFile: requireFile);
    _currentSessionId = null;
    _segmentFuture = null;
    // Stop loopback capture before announcing the error: the errors$
    // listener immediately runs recoverPartial(), which muxes the WAV —
    // a still-recording WAV has no finalized header (sizes are written at
    // stop) and the mux fails; a never-stopped capture also breaks the
    // next recording's loopback start.
    if (_audio.captureSystemAudio && _loopback != null) {
      try {
        await _loopback.stop();
      } catch (e) {
        Log.e(_tag, 'loopback stop after segment death failed', e);
      }
    }
    _setStatus(RecordStatus.idle);
    _errorController.add(message);
  }

  /// Requests a graceful stop. The worker transport terminates it if needed.
  Future<void> _stopCurrentSegment(String videoPath) async {
    _expectingExit = true;
    final sessionId = _currentSessionId;
    final future = _segmentFuture;
    GmExecResult? result;
    if (sessionId != null && future != null) {
      _engine!.cancel(sessionId);
      try {
        result = await future;
        _reportIfNativeFault(sessionId, result);
        if (result.rc == gmForcedCancelExitCode) {
          Log.e(_tag, 'FFmpeg recording worker $sessionId was forced to stop.');
          _stopNotice =
              'Recording stopped with some footage potentially incomplete.';
        } else if (result.rc != 0 && result.rc != gmCancelledExitCode) {
          _stopNotice = gmWorkerFailureMessage(result.rc) ??
              'The video capture stopped before finishing.';
        }
      } catch (e, st) {
        Log.e(_tag, 'FFmpeg recording worker failed while stopping', e, st);
        _stopNotice = 'The video capture stopped before finishing.';
      }
    }
    _currentSessionId = null;
    _segmentFuture = null;
    _rememberSegment(videoPath, requireFile: result?.isolated ?? true);
    if (_audio.captureSystemAudio && _loopback != null) {
      await _loopback.stop();
    }
  }

  String get _currentVideoPath => p.join(_jobDir!,
      'seg_${(_segmentIndex - 1).toString().padLeft(3, '0')}.mkv');

  Future<void>? _segmentStopInFlight;

  /// Single-flights [_stopCurrentSegment]. pause() and stop() both gate on
  /// `_status == recording`, but `_status` doesn't change until this
  /// resolves — an ordinary rapid Pause-then-Stop (both buttons are always
  /// enabled, no pending-guard) lets both see `recording` and both call
  /// _stopCurrentSegment, double-adding the segment to `_videoSegments` and
  /// double-counting `_finishedElapsed`. Whichever call arrives first runs
  /// it for real; the other just awaits the same future.
  Future<void> _stopSegmentOnce() {
    final inFlight = _segmentStopInFlight;
    if (inFlight != null) return inFlight;
    final op = _stopCurrentSegment(_currentVideoPath);
    _segmentStopInFlight = op;
    return op.whenComplete(() => _segmentStopInFlight = null);
  }

  Future<void> pause() async {
    if (_status != RecordStatus.recording) return;
    await _stopSegmentOnce();
    // A concurrent stop() may have already carried status past `recording`
    // (finalizing/idle) while this was awaiting the shared segment-stop —
    // don't stomp it back to `paused`.
    if (_status == RecordStatus.recording) _setStatus(RecordStatus.paused);
  }

  Future<File>? _stopFuture;

  /// Single-flight: a second stop() while one is already stopping/finalizing
  /// (hotkey mash, cap-tick + click race) awaits the first call's future
  /// instead of running _finalize() twice concurrently.
  Future<File> stop() =>
      _stopFuture ??= _stop().whenComplete(() => _stopFuture = null);

  Future<File> _stop() async {
    if (_status == RecordStatus.recording) {
      await _stopSegmentOnce();
    }
    _setStatus(RecordStatus.finalizing);
    try {
      final output = await _finalize();
      _setStatus(RecordStatus.idle);
      return output;
    } catch (e) {
      _setStatus(RecordStatus.idle);
      rethrow;
    }
  }

  /// Recovers a playable file from segments finished before an unexpected
  /// crash (see [errors$]). Returns null if nothing finished yet.
  Future<File?> recoverPartial() async {
    if (_videoSegments.isEmpty) return null;
    return _finalize();
  }

  Future<File>? _finalizeInFlight;

  /// Single-flights the concat/mux: stop() and recoverPartial() can race at
  /// the 10-min cap (controller status lags the service — broadcast streams
  /// deliver async), and two concurrent finalizes write the same
  /// concat_video.mp4 and collide on the rename.
  Future<File> _finalize() => _finalizeInFlight ??=
      _doFinalize().whenComplete(() => _finalizeInFlight = null);

  Future<File> _doFinalize() async {
    if (_videoSegments.isEmpty) throw StateError('No video was recorded');
    final jobDir = _jobDir!;
    final videoOut = p.join(jobDir, 'concat_video.mp4');
    await _concat(_videoSegments, videoOut, jobDir, 'video_list.txt');

    if (_wavSegments.isEmpty) {
      final finalPath = p.join(jobDir, 'output.mp4');
      await File(videoOut).rename(finalPath);
      return File(finalPath);
    }

    final audioOut = p.join(jobDir, 'concat_audio.wav');
    await _concat(_wavSegments, audioOut, jobDir, 'audio_list.txt');

    final finalPath = p.join(jobDir, 'output.mp4');
    final muxArgs = FfmpegCommand.muxAudio(
      videoPath: videoOut,
      audioPath: audioOut,
      outputPath: finalPath,
      videoHasAudio: _audio.captureMic,
      itsOffsetSeconds: _syncOffsetSeconds ?? 0,
    );
    await _runFfmpeg(muxArgs);
    return File(finalPath);
  }

  // Single segment still routes through the concat demuxer (list of one) —
  // same code path as multi-segment, remux is a stream-copy either way.
  Future<void> _concat(List<String> segments, String outputPath,
      String jobDir, String listFileName) async {
    final listPath = await _writeConcatList(segments, jobDir, listFileName);
    final args = FfmpegCommand.concatSegments(
      listFilePath: listPath,
      outputPath: outputPath,
    );
    await _runFfmpeg(args);
  }

  Future<String> _writeConcatList(
      List<String> segments, String jobDir, String fileName) async {
    final listPath = p.join(jobDir, fileName);
    await File(listPath)
        .writeAsString(FfmpegCommand.buildSegmentConcatListContent(segments));
    return listPath;
  }

  Future<void> _runFfmpeg(List<String> args) async {
    final engine = _engine;
    if (engine == null) {
      throw StateError(
          'Screen recording is unavailable. Restart the app and try again.');
    }
    final sessionId = GmSessionIds.allocate();
    final result = await engine.execute(sessionId, ['ffmpeg', ...args]);
    _reportIfNativeFault(sessionId, result);
    if (result.rc != 0) {
      Log.e(_tag, 'ffmpeg finalize step failed (rc=${result.rc}): ${result.logs}');
      throw Exception(gmWorkerFailureMessage(result.rc) ??
          'Could not finish saving the recording. Try again.');
    }
  }

  Future<void> discard() async {
    _expectingExit = true;
    final sessionId = _currentSessionId;
    final future = _segmentFuture;
    if (sessionId != null) _engine?.cancel(sessionId);
    _currentSessionId = null;
    _segmentFuture = null;
    _segmentStopwatch.stop();
    if (_audio.captureSystemAudio && _loopback != null) {
      await _loopback.stop();
    }
    if (future != null) {
      try {
        await future;
      } catch (e, st) {
        Log.e(_tag, 'FFmpeg recording worker failed during discard', e, st);
      }
    }
    if (_jobDir != null) await _temp.cleanJob(_jobDir!);
    _jobDir = null;
    _videoSegments.clear();
    _wavSegments.clear();
    _finishedElapsed = Duration.zero;
    _setStatus(RecordStatus.idle);
  }

  /// Stops a live segment (if any) on app shutdown. Dir cleanup is handled
  /// by `TempFileService.wipeAll()` right after this call (see `app.dart`'s
  /// `onWindowClose`), which deletes the whole job base dir — no need to
  /// clean `_jobDir` individually here too.
  Future<void> cleanupOnShutdown() async {
    _expectingExit = true;
    final sessionId = _currentSessionId;
    final future = _segmentFuture;
    if (sessionId != null && future != null) {
      _engine?.cancel(sessionId);
      try {
        await future.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _currentSessionId = null;
    _segmentFuture = null;
    if (_audio.captureSystemAudio && _loopback != null) {
      await _loopback.stop();
    }
    _jobDir = null;
  }

  void dispose() {
    _statusController.close();
    _errorController.close();
  }
}
