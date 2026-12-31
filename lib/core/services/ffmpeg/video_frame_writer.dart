import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _ResampleN =
    Int32 Function(
      Pointer<Uint8>,
      Int32,
      Int32,
      Pointer<Uint8>,
      Int32,
      Int32,
      Int32,
    );
typedef _ResampleD =
    int Function(Pointer<Uint8>, int, int, Pointer<Uint8>, int, int, int);

Future<Uint8List> resampleVideoFrame(
  String library,
  Uint8List rgb, {
  required int inputWidth,
  required int inputHeight,
  required int width,
  required int height,
  required bool spline,
}) async {
  if (inputWidth == width && inputHeight == height) return rgb;
  final data = TransferableTypedData.fromList([rgb]);
  final result = await Isolate.run(() {
    return _resample(
      data,
      library,
      inputWidth,
      inputHeight,
      width,
      height,
      spline,
    );
  });
  return result.materialize().asUint8List();
}

String? _cachedResampleLibrary;
_ResampleD? _cachedResampleFunction;

TransferableTypedData _resample(
  TransferableTypedData data,
  String library,
  int inputWidth,
  int inputHeight,
  int width,
  int height,
  bool spline,
) {
  final source = data.materialize().asUint8List();
  return using((arena) {
    final input = arena<Uint8>(source.length + 64);
    final size = width * height * 3;
    final output = arena<Uint8>(size);
    input.asTypedList(source.length).setAll(0, source);
    if (_cachedResampleLibrary != library || _cachedResampleFunction == null) {
      _cachedResampleFunction = DynamicLibrary.open(
        library,
      ).lookupFunction<_ResampleN, _ResampleD>('gm_frame_resample');
      _cachedResampleLibrary = library;
    }
    final scale = _cachedResampleFunction!;
    final status = scale(
      input,
      inputWidth,
      inputHeight,
      output,
      width,
      height,
      spline ? 1 : 0,
    );
    if (status != 0) throw StateError('RGB resample failed: $status');
    return TransferableTypedData.fromList([output.asTypedList(size)]);
  });
}

/// Reusable single-request resize worker. Callers own ordering and draining.
final class VideoFrameResampler {
  VideoFrameResampler._(this._isolate, this._commands, this._exit);
  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _exit;
  Completer<Object?>? _pending;
  bool _dead = false;

  static Future<VideoFrameResampler> open() async {
    final startup = ReceivePort(), exit = ReceivePort();
    final first = Completer<SendPort>();
    VideoFrameResampler? worker;
    var exited = false;
    startup.listen((message) {
      if (!first.isCompleted && message is SendPort) first.complete(message);
    });
    exit.listen((_) {
      exited = true;
      worker?._dead = true;
      final pending = worker?._pending;
      if (pending != null && !pending.isCompleted) {
        pending.completeError(StateError('Resize worker exited'));
      } else if (!first.isCompleted) {
        first.completeError(StateError('Resize worker exited during startup'));
      }
    });
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _resampleWorker,
        startup.sendPort,
        onExit: exit.sendPort,
      );
      final commands = await first.future;
      if (exited) throw StateError('Resize worker exited during startup');
      worker = VideoFrameResampler._(isolate, commands, exit);
      startup.close();
      return worker;
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      startup.close();
      exit.close();
      rethrow;
    }
  }

  Future<Uint8List> resample(
    String library,
    Uint8List rgb, {
    required int inputWidth,
    required int inputHeight,
    required int width,
    required int height,
    required bool spline,
  }) async {
    if (inputWidth == width && inputHeight == height) return rgb;
    if (_dead || _pending != null) {
      throw StateError('Resize worker closed or busy');
    }
    final reply = ReceivePort();
    final done = Completer<Object?>();
    _pending = done;
    reply.listen((message) {
      if (!done.isCompleted) done.complete(message);
    });
    try {
      _commands.send([
        reply.sendPort,
        TransferableTypedData.fromList([rgb]),
        library,
        inputWidth,
        inputHeight,
        width,
        height,
        spline,
      ]);
      final result = await done.future;
      if (result is! TransferableTypedData) {
        throw StateError('Resize failed: $result');
      }
      return result.materialize().asUint8List();
    } finally {
      _pending = null;
      reply.close();
    }
  }

  void close() {
    _dead = true;
    _isolate.kill(priority: Isolate.immediate);
    _exit.close();
  }
}

void _resampleWorker(SendPort parent) {
  final commands = ReceivePort();
  parent.send(commands.sendPort);
  commands.listen((message) {
    final args = message as List;
    final reply = args[0] as SendPort;
    try {
      reply.send(
        _resample(
          args[1] as TransferableTypedData,
          args[2] as String,
          args[3] as int,
          args[4] as int,
          args[5] as int,
          args[6] as int,
          args[7] as bool,
        ),
      );
    } catch (error) {
      reply.send(error.toString());
    }
  });
}

/// Experimental RGB24 PNG/MOV writer. Timestamps must be contiguous from zero.
final class VideoFrameWriter {
  VideoFrameWriter._(this._isolate, this._commands, this._exit, this.frameSize);
  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _exit;
  final int frameSize;
  Completer<Object?>? _pending;
  Future<void>? _inFlight, _closing;
  bool _dead = false;

  static Future<VideoFrameWriter> open(
    String library,
    String output,
    int width,
    int height,
    int timeBaseNumerator,
    int timeBaseDenominator, {
    int? outputWidth,
    int? outputHeight,
  }) async {
    if (width <= 0 ||
        height <= 0 ||
        (outputWidth ?? width) <= 0 ||
        (outputHeight ?? height) <= 0 ||
        width * height * 3 > 0x7fffffff ||
        timeBaseNumerator <= 0 ||
        timeBaseNumerator > 0x7fffffff ||
        timeBaseDenominator <= 0 ||
        timeBaseDenominator > 0x7fffffff) {
      throw ArgumentError('Invalid frame dimensions or time base');
    }
    final startup = Completer<Object?>();
    final events = ReceivePort(), exit = ReceivePort();
    VideoFrameWriter? session;
    var exited = false;
    events.listen((message) {
      if (!startup.isCompleted) startup.complete(message);
    });
    exit.listen((_) {
      exited = true;
      session?._dead = true;
      final pending = session?._pending;
      if (pending != null && !pending.isCompleted) {
        pending.completeError(StateError('Frame writer worker exited'));
      } else if (!startup.isCompleted) {
        startup.completeError(
          StateError('Frame writer worker exited during startup'),
        );
      }
    });
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_writerWorker, [
        events.sendPort,
        library,
        output,
        width,
        height,
        timeBaseNumerator,
        timeBaseDenominator,
        outputWidth ?? width,
        outputHeight ?? height,
      ], onExit: exit.sendPort);
      final result = await startup.future;
      if (result is! SendPort || exited) {
        throw StateError('Frame writer startup failed: $result');
      }
      session = VideoFrameWriter._(isolate, result, exit, width * height * 3);
      events.close();
      return session;
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      events.close();
      exit.close();
      rethrow;
    }
  }

  Future<Object?> _request(Object message) async {
    if (_dead) throw StateError('Frame writer worker exited');
    final port = ReceivePort();
    final result = Completer<Object?>();
    _pending = result;
    final sub = port.listen((message) {
      if (!result.isCompleted) result.complete(message);
    });
    _commands.send([port.sendPort, message]);
    try {
      return await result.future;
    } finally {
      _pending = null;
      await sub.cancel();
      port.close();
    }
  }

  Future<void> write(Uint8List rgb, int pts, int duration) async {
    if (_closing != null || _inFlight != null) {
      throw StateError('Frame writer closed or busy');
    }
    if (rgb.length != frameSize) throw ArgumentError('Invalid RGB frame size');
    final done = Completer<void>();
    _inFlight = done.future;
    try {
      final result = await _request([
        TransferableTypedData.fromList([rgb]),
        pts,
        duration,
      ]);
      if (result != 0) throw StateError('Frame write failed: $result');
    } finally {
      _inFlight = null;
      done.complete();
    }
  }

  /// Finishes output and consumes the native writer. Partial files remain on failure.
  Future<void> finish() => _closing ??= _close('finish');

  /// Releases the writer without finalizing output. Caller removes partial files.
  Future<void> abort() => _closing ??= _close('abort');

  Future<void> _close(String command) async {
    await _inFlight;
    try {
      final result = await _request(command);
      if (result != 0) {
        throw StateError('Frame writer $command failed: $result');
      }
    } finally {
      _exit.close();
      _isolate.kill(priority: Isolate.immediate);
    }
  }
}

typedef _OpenN =
    Int32 Function(
      Pointer<Utf8>,
      Int32,
      Int32,
      Int32,
      Int32,
      Pointer<Pointer<Void>>,
    );
typedef _OpenD =
    int Function(Pointer<Utf8>, int, int, int, int, Pointer<Pointer<Void>>);
typedef _OpenScaledN =
    Int32 Function(
      Pointer<Utf8>,
      Int32,
      Int32,
      Int32,
      Int32,
      Int32,
      Int32,
      Pointer<Pointer<Void>>,
    );
typedef _OpenScaledD =
    int Function(
      Pointer<Utf8>,
      int,
      int,
      int,
      int,
      int,
      int,
      Pointer<Pointer<Void>>,
    );
typedef _WriteN =
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32, Int64, Int64);
typedef _WriteD = int Function(Pointer<Void>, Pointer<Uint8>, int, int, int);

void _writerWorker(List<Object> args) {
  final parent = args[0] as SendPort;
  final commands = ReceivePort();
  final arena = Arena();
  Pointer<Void> handle = nullptr;
  void Function(Pointer<Void>)? abort;
  try {
    final dll = DynamicLibrary.open(args[1] as String);
    final write = dll.lookupFunction<_WriteN, _WriteD>('gm_frame_writer_write');
    final finish = dll
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('gm_frame_writer_finish');
    abort = dll
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('gm_frame_writer_abort');
    final out = arena<Pointer<Void>>();
    final path = (args[2] as String).toNativeUtf8(allocator: arena);
    final width = args[3] as int, height = args[4] as int;
    final num = args[5] as int, den = args[6] as int;
    final outputWidth = args[7] as int, outputHeight = args[8] as int;
    final rc = width == outputWidth && height == outputHeight
        ? dll.lookupFunction<_OpenN, _OpenD>('gm_frame_writer_open')(
            path,
            width,
            height,
            num,
            den,
            out,
          )
        : dll.lookupFunction<_OpenScaledN, _OpenScaledD>(
            'gm_frame_writer_open_scaled',
          )(path, width, height, outputWidth, outputHeight, num, den, out);
    if (rc != 0) throw StateError('open: $rc');
    handle = out.value;
    final size = width * height * 3;
    // libswscale may read up to 64 bytes past the last packed row.
    final buffer = arena<Uint8>(size + 64);
    parent.send(commands.sendPort);
    commands.listen((message) {
      final reply = message[0] as SendPort;
      final request = message[1];
      try {
        if (request == 'finish' || request == 'abort') {
          var rc = 0;
          if (request == 'finish') {
            rc = finish(handle);
          } else {
            abort!(handle);
          }
          handle = nullptr;
          arena.releaseAll();
          // Wait for parent to receive acknowledgement before isolate termination.
          reply.send(rc);
        } else {
          final data = request as List;
          buffer
              .asTypedList(size)
              .setAll(
                0,
                (data[0] as TransferableTypedData).materialize().asUint8List(),
              );
          reply.send(
            write(handle, buffer, size, data[1] as int, data[2] as int),
          );
        }
      } catch (error) {
        reply.send(error.toString());
      }
    });
  } catch (error) {
    if (handle != nullptr) abort?.call(handle);
    arena.releaseAll();
    commands.close();
    parent.send(error.toString());
  }
}
