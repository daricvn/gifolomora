import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// App log. Debug builds still `debugPrint`; every build also appends to
/// `<app-support>/logs/gifolomora.log`.
///
/// Release-build file logging exists because the app can die *hard* on
/// Windows: `gm_shim.dll`'s crash guard is per-thread (`__thread jmp_buf`,
/// gm_shim.c:39) and only covers the thread that called `gm_execute`, so a
/// fault on an FFmpeg worker thread — decoder frame-threads, filter threads —
/// takes the whole process down with no Dart-visible error and no dialog. The
/// same failure mode is already documented (and worked around with
/// `-threads 1`) for libx264's encoder pool in `FfmpegCommand.screenCapture`.
/// When that happens the only surviving evidence is whatever already reached
/// disk, so the ffmpeg argv logged by `FfmpegDllBackend.run` must be written
/// out as it happens, not buffered until exit.
abstract final class Log {
  // ponytail: plain append, no rotation policy beyond a size cap and one
  // rollover file. Two files bounded at _maxBytes each is enough to carry a
  // crash report; a real rotating-logger package would be more machinery than
  // this earns.
  static const _maxBytes = 2 * 1024 * 1024;
  static const _fileName = 'gifolomora.log';

  static IOSink? _sink;
  static Future<void> _writeInFlight = Future<void>.value();
  static bool _initStarted = false;
  static final List<String> _pending = [];
  static String? _dir;

  /// Directory holding the log files, or null before [init] completes.
  /// Surfaced so the UI can tell a user where to find them.
  static String? get logDirectory => _dir;

  /// Current log file, or null when file logging is unavailable.
  static String? get logFilePath =>
      _sink == null || _dir == null ? null : p.join(_dir!, _fileName);

  /// Clears the current log while keeping subsequent writes in order.
  static Future<void> clear() {
    final path = logFilePath;
    if (path == null) return Future.error(StateError('Log file unavailable'));
    final operation = _writeInFlight.then((_) async {
      final sink = _sink!;
      try {
        await sink.close();
        final file = await File(path).open(mode: FileMode.write);
        await file.close();
      } finally {
        _sink = File(path).openWrite(mode: FileMode.append);
      }
    });
    // A failed clear must not poison the queue for later log writes.
    _writeInFlight = operation.catchError((Object _) {});
    return operation;
  }

  /// Opens the log file. Safe to call more than once. Failures are swallowed:
  /// logging must never be the thing that breaks a build.
  static Future<void> init() async {
    if (_initStarted) return;
    _initStarted = true;
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(p.join(support.path, 'logs'));
      await dir.create(recursive: true);
      _dir = dir.path;

      final file = File(p.join(dir.path, _fileName));
      if (await file.exists() && await file.length() > _maxBytes) {
        await file.rename(p.join(dir.path, '$_fileName.1'));
      }
      final sink = file.openWrite(mode: FileMode.append);
      sink.writeln(
        '\n=== session start ${DateTime.now().toIso8601String()} '
        '(${Platform.operatingSystemVersion}, '
        '${Platform.numberOfProcessors} cpus) ===',
      );
      _sink = sink;
      for (final line in _pending) {
        sink.writeln(line);
      }
      _pending.clear();
      await sink.flush();
    } catch (_) {
      // No log file this run — debugPrint still works.
    }
  }

  static void _write(String line) {
    final stamped = '${DateTime.now().toIso8601String()} $line';
    if (_sink == null) {
      // Keep only the tail: a crash before init is not the case this exists
      // for, and an unbounded buffer would be a leak if init never lands.
      if (_pending.length >= 200) _pending.removeAt(0);
      _pending.add(stamped);
      return;
    }
    // IOSink binds its stream while flush is in progress. Queue each write so
    // error details and stack traces are not rejected during an earlier flush.
    _writeInFlight = _writeInFlight.then((_) async {
      try {
        final sink = _sink!;
        sink.writeln(stamped);
        // Flush each line because native faults can end the process abruptly.
        await sink.flush();
      } catch (_) {}
    });
  }

  static void d(String tag, String msg) {
    if (kDebugMode) debugPrint('[$tag] $msg');
    _write('[$tag] $msg');
  }

  static void e(String tag, String msg, [Object? error, StackTrace? stack]) {
    if (kDebugMode) {
      debugPrint('[$tag] ERROR: $msg');
      if (error != null) debugPrint('  $error');
      if (stack != null) debugPrint('  $stack');
    }
    _write('[$tag] ERROR: $msg');
    if (error != null) _write('  $error');
    if (stack != null) _write('  $stack');
  }
}
