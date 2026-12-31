import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

import 'gm_worker.dart';

class VideoFrameProbeError extends StateError {
  VideoFrameProbeError(this.code, [String? diagnostic])
    : super(
        diagnostic == null || diagnostic.isEmpty
            ? 'Native video probe failed ($code)'
            : diagnostic,
      );

  final int code;
}

/// Sequential frame bridge. Explicit bounds select the strict decoder.
final class VideoFrameProbe {
  static const _recordSize = 32;

  VideoFrameProbe._(
    this._isolate,
    this._commands,
    this._exit,
    this.width,
    this.height,
    this.timeBaseNumerator,
    this.timeBaseDenominator,
    this.videoStreamIndex,
    this.audioStreamIndex,
    this.audioChannels,
  ) : _pull = null,
      _metadata = null;

  VideoFrameProbe._normalized(this._pull, ByteData metadata)
    : _isolate = null,
      _commands = null,
      _exit = null,
      _metadata = metadata,
      width = metadata.getInt32(0, Endian.little),
      height = metadata.getInt32(4, Endian.little),
      timeBaseNumerator = metadata.getInt32(8, Endian.little),
      timeBaseDenominator = metadata.getInt32(12, Endian.little),
      videoStreamIndex = metadata.getInt32(16, Endian.little),
      audioStreamIndex = metadata.getInt32(20, Endian.little),
      audioChannels = metadata.getInt32(24, Endian.little);

  final Isolate? _isolate;
  final SendPort? _commands;
  final ReceivePort? _exit;
  final GmPullWorker? _pull;
  final ByteData? _metadata;
  final int width, height, timeBaseNumerator, timeBaseDenominator;
  final int videoStreamIndex, audioStreamIndex, audioChannels;

  int _metadataInt(int field, [int fallback = 0]) =>
      _metadata?.getInt32(field * 4, Endian.little) ?? fallback;

  int get fpsNumerator => _metadataInt(7);
  int get fpsDenominator => _metadataInt(8, 1);
  int get sarNumerator => _metadataInt(9, 1);
  int get sarDenominator => _metadataInt(10, 1);
  int get sourceTurns => _metadataInt(11);
  bool get mirrorX => _metadataInt(12) != 0;
  int get colorPrimaries => _metadataInt(13);
  int get colorTransfer => _metadataInt(14);
  int get colorMatrix => _metadataInt(15);
  int get colorRange => _metadataInt(16);
  int get fieldOrder => _metadataInt(17);
  int get bitDepth => _metadataInt(18);
  int get outputWidth => _metadataInt(19, width);
  int get outputHeight => _metadataInt(20, height);
  int get videoStreamId => _metadataInt(21, -1);
  int get audioStreamId => _metadataInt(22, -1);
  int get audioCount => _metadataInt(23, audioStreamIndex < 0 ? 0 : 1);
  int get reducedDecode => _metadataInt(24);
  int get playbackZeroUs => _metadata?.getInt64(120, Endian.little) ?? 0;
  int get streamStartPts =>
      _metadata?.getInt64(128, Endian.little) ?? -0x8000000000000000;

  Completer<Object?>? _pending;
  Future<void>? _inFlight, _closing;
  Uint8List? _timingBatch;
  int _timingOffset = 0;
  bool _dead = false;

  /// Opens a worker against a read-only handle to staged source bytes. Zero
  /// output dimensions request a timing scan without a pixel filter graph.
  static Future<VideoFrameProbe> openNormalized(
    String library,
    String input, {
    int videoStreamIndex = -1,
    int audioStreamIndex = -1,
    int cropX = 0,
    int cropY = 0,
    int cropWidth = 0,
    int cropHeight = 0,
    int outputWidth = 0,
    int outputHeight = 0,
    int manualTurns = 0,
    bool spline = false,
    bool forceFullDecode = false,
    bool Function()? cancelled,
  }) async {
    final dimensionsValid =
        (outputWidth <= 1280 && outputHeight <= 720) ||
        (outputWidth <= 720 && outputHeight <= 1280);
    if (!dimensionsValid ||
        outputWidth < 0 ||
        outputHeight < 0 ||
        (outputWidth == 0) != (outputHeight == 0) ||
        cropX < 0 ||
        cropY < 0 ||
        cropWidth < 0 ||
        cropHeight < 0 ||
        (cropWidth == 0) != (cropHeight == 0) ||
        videoStreamIndex < -1 ||
        audioStreamIndex < -2 ||
        manualTurns < 0 ||
        manualTurns > 3) {
      throw ArgumentError('Invalid video normalization options');
    }
    final values = [
      1,
      videoStreamIndex,
      audioStreamIndex,
      cropX,
      cropY,
      cropWidth,
      cropHeight,
      outputWidth,
      outputHeight,
      manualTurns,
      spline ? 1 : 0,
      forceFullDecode ? 1 : 0,
    ];
    final options = ByteData(values.length * 4);
    for (var i = 0; i < values.length; i++) {
      if (values[i] > 0x7fffffff) {
        throw ArgumentError(
          'Video normalization option exceeds protocol bounds',
        );
      }
      options.setInt32(i * 4, values[i], Endian.little);
    }
    final worker =
        await GmPullWorker.open(
          operation: 5,
          dllPath: File(library).absolute.path,
          inputPath: File(input).absolute.path,
          arguments: options.buffer.asUint8List(),
          dataCapacity: outputWidth == 0 ? 1 : outputWidth * outputHeight * 3,
          cancelled: cancelled,
        ).onError<GmPullCancelled>(
          (_, _) => throw StateError('Frame request cancelled'),
        );
    try {
      final reply = worker.startup;
      if (reply.code != 0) {
        throw VideoFrameProbeError(reply.code, reply.diagnostic);
      }
      if (reply.payload.length != 136 || reply.data.isNotEmpty) {
        throw StateError('Invalid video normalization metadata');
      }
      final probe = VideoFrameProbe._normalized(
        worker,
        ByteData.sublistView(reply.payload),
      );
      if (probe.width <= 0 ||
          probe.height <= 0 ||
          probe.timeBaseNumerator <= 0 ||
          probe.timeBaseDenominator <= 0 ||
          probe.videoStreamIndex < 0 ||
          probe.audioStreamIndex < -1 ||
          probe.audioChannels < 0 ||
          probe.sarNumerator <= 0 ||
          probe.sarDenominator <= 0 ||
          probe.sourceTurns < 0 ||
          probe.sourceTurns > 3 ||
          probe.outputWidth != outputWidth ||
          probe.outputHeight != outputHeight) {
        throw StateError(
          'Invalid video normalization dimensions or stream metadata',
        );
      }
      return probe;
    } catch (_) {
      await worker.close();
      rethrow;
    }
  }

  static Future<VideoFrameProbe> open(
    String library,
    String input, {
    int? longEdge,
    int? shortEdge,
    bool spline = false,
    bool timingOnly = false,
  }) async {
    if ((longEdge == null) != (shortEdge == null)) {
      throw ArgumentError('Both strict dimension bounds are required');
    }
    final startup = Completer<Object?>();
    final events = ReceivePort(), exit = ReceivePort();
    VideoFrameProbe? session;
    var exited = false;
    events.listen((m) {
      if (!startup.isCompleted) startup.complete(m);
    });
    exit.listen((_) {
      exited = true;
      if (session != null) session._dead = true;
      final pending = session?._pending;
      if (pending != null && !pending.isCompleted) {
        pending.completeError(StateError('Frame worker exited'));
      } else if (!startup.isCompleted) {
        startup.completeError(StateError('Frame worker exited during startup'));
      }
    });
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_frameWorker, [
        events.sendPort,
        library,
        input,
        longEdge,
        shortEdge,
        spline,
        timingOnly,
      ], onExit: exit.sendPort);
      final result = await startup.future;
      if (result is VideoFrameProbeError) throw result;
      if (result is! List || result.first is! SendPort || exited) {
        throw StateError('Frame worker startup failed: $result');
      }
      session = VideoFrameProbe._(
        isolate,
        result[0] as SendPort,
        exit,
        result[1] as int,
        result[2] as int,
        result[3] as int,
        result[4] as int,
        result[5] as int,
        result[6] as int,
        result[7] as int,
      );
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
    if (_dead) throw StateError('Frame worker exited');
    final port = ReceivePort();
    final result = Completer<Object?>();
    _pending = result;
    final sub = port.listen((m) {
      if (!result.isCompleted) result.complete(m);
    });
    _commands!.send([port.sendPort, message]);
    try {
      return await result.future;
    } finally {
      _pending = null;
      await sub.cancel();
      port.close();
    }
  }

  Future<VideoProbeFrame?> next({
    bool Function()? cancelled,
    bool skipPixels = false,
  }) async {
    if (_closing != null || _inFlight != null) {
      throw StateError('Frame decoder closed or busy');
    }
    if (cancelled?.call() == true) throw StateError('Frame request cancelled');
    final done = Completer<void>();
    _inFlight = done.future;
    try {
      final pull = _pull;
      if (pull != null) {
        if (outputWidth == 0) {
          return await _nextTiming(pull, cancelled);
        }
        final pixels = !skipPixels;
        final result = await _requestPull(pull, pixels ? 1 : 2, cancelled);
        if (result.code == 0) {
          if (result.payload.isNotEmpty || result.data.isNotEmpty) {
            throw StateError('Invalid end-of-stream frame record');
          }
          return null;
        }
        if (result.code != 1 ||
            result.payload.length != _recordSize ||
            result.data.length !=
                (pixels ? outputWidth * outputHeight * 3 : 0)) {
          throw StateError('Invalid normalized frame record');
        }
        return _frameRecord(ByteData.sublistView(result.payload), result.data);
      }
      final result = await _request(skipPixels ? 'skip' : 'next');
      if (cancelled?.call() == true) {
        throw StateError('Frame request cancelled');
      }
      if (result == null) return null;
      if (result is VideoFrameProbeError) throw result;
      if (result is! List || result.length != 3) {
        throw StateError('Frame decode failed: $result');
      }
      return VideoProbeFrame(
        switch (result[0]) {
          final TransferableTypedData data => data.materialize().asUint8List(),
          final Uint8List data => data,
          _ => throw StateError('Invalid frame buffer'),
        },
        result[1] as int,
        result[2] as int,
      );
    } finally {
      _inFlight = null;
      done.complete();
    }
  }

  Future<VideoProbeFrame?> _nextTiming(
    GmPullWorker worker,
    bool Function()? cancelled,
  ) async {
    const batchSize = 128;
    var payload = _timingBatch;
    if (payload == null || _timingOffset == payload.length) {
      final reply = await _requestPull(worker, 4, cancelled, first: batchSize);
      if (reply.data.isNotEmpty) {
        throw StateError('Invalid timing batch data');
      }
      if (reply.code == 0 && reply.payload.isEmpty) return null;
      if (reply.code != 1 ||
          reply.payload.isEmpty ||
          reply.payload.length % _recordSize != 0 ||
          reply.payload.length > batchSize * _recordSize) {
        throw StateError('Invalid timing batch header');
      }
      payload = _timingBatch = reply.payload;
      _timingOffset = 0;
    }
    final offset = _timingOffset;
    _timingOffset += _recordSize;
    return _frameRecord(
      ByteData.sublistView(payload, offset, offset + _recordSize),
      Uint8List(0),
    );
  }

  VideoProbeFrame _frameRecord(ByteData record, Uint8List rgb) {
    if (record.getUint32(16, Endian.little) != 2 ||
        record.getInt32(20, Endian.little) != videoStreamIndex ||
        record.getUint32(28, Endian.little) != rgb.length) {
      throw StateError('Invalid normalized frame header or stream identity');
    }
    final format = record.getUint32(24, Endian.little);
    return VideoProbeFrame(
      rgb.isEmpty ? rgb : Uint8List.fromList(rgb),
      record.getInt64(0, Endian.little),
      record.getInt64(8, Endian.little),
      formatGeneration: format & 0x3fffffff,
      hdr: format & 0x80000000 != 0,
      interlaced: format & 0x40000000 != 0,
    );
  }

  Future<GmPullReply> _requestPull(
    GmPullWorker worker,
    int command,
    bool Function()? cancelled, {
    int first = 0,
  }) async {
    final GmPullReply reply;
    try {
      reply = await worker.request(command, first: first, cancelled: cancelled);
    } on GmPullCancelled {
      throw StateError('Frame request cancelled');
    } on TimeoutException catch (error) {
      throw StateError(error.message ?? 'Frame request timed out');
    }
    if (_closing != null || cancelled?.call() == true) {
      throw StateError('Frame request cancelled');
    }
    if (reply.code < 0) {
      throw VideoFrameProbeError(reply.code, reply.diagnostic);
    }
    return reply;
  }

  Future<void> seek(int pts, {bool Function()? cancelled}) async {
    final pull = _pull;
    if (pull == null || _closing != null || _inFlight != null) {
      throw StateError('Frame decoder closed, busy, or not seekable');
    }
    final done = Completer<void>();
    _inFlight = done.future;
    try {
      final result = await _requestPull(pull, 3, cancelled, first: pts);
      if (result.code != 0 ||
          result.payload.isNotEmpty ||
          result.data.isNotEmpty) {
        throw StateError('Invalid frame seek response');
      }
      _timingBatch = null;
      _timingOffset = 0;
    } finally {
      _inFlight = null;
      done.complete();
    }
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    final pull = _pull;
    if (pull != null) {
      await pull.close();
      await _inFlight;
      return;
    }
    await _inFlight;
    try {
      if (!_dead) await _request('close');
    } finally {
      _exit!.close();
      _isolate!.kill(priority: Isolate.immediate);
    }
  }
}

final class VideoProbeFrame {
  const VideoProbeFrame(
    this.rgb,
    this.pts,
    this.duration, {
    this.formatGeneration = 0,
    this.hdr = false,
    this.interlaced = false,
  });
  final Uint8List rgb;

  /// AV_NOPTS_VALUE denotes missing PTS; duration zero denotes unknown.
  final int pts, duration;
  final int formatGeneration;
  final bool hdr, interlaced;
}

typedef _OpenN =
    Int32 Function(
      Pointer<Utf8>,
      Pointer<Pointer<Void>>,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Int32>,
    );
typedef _OpenD =
    int Function(
      Pointer<Utf8>,
      Pointer<Pointer<Void>>,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Int32>,
    );
typedef _NextN =
    Int32 Function(
      Pointer<Void>,
      Pointer<Uint8>,
      Int32,
      Pointer<Int64>,
      Pointer<Int64>,
    );
typedef _NextD =
    int Function(
      Pointer<Void>,
      Pointer<Uint8>,
      int,
      Pointer<Int64>,
      Pointer<Int64>,
    );
typedef _TimelineOpenN =
    Int32 Function(
      Pointer<Utf8>,
      Pointer<Pointer<Void>>,
      Int32,
      Int32,
      Int32,
      Pointer<Int32>,
    );
typedef _TimelineOpenD =
    int Function(
      Pointer<Utf8>,
      Pointer<Pointer<Void>>,
      int,
      int,
      int,
      Pointer<Int32>,
    );

void _frameWorker(List<Object?> args) {
  final parent = args[0] as SendPort;
  final commands = ReceivePort();
  final arena = Arena();
  Pointer<Void> handle = nullptr;
  void Function(Pointer<Void>)? close;
  try {
    final dll = DynamicLibrary.open(args[1] as String);
    final next = dll.lookupFunction<_NextN, _NextD>('gm_frame_probe_next');
    close = dll
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('gm_frame_probe_close');
    final out = arena<Pointer<Void>>();
    final metadata = arena<Int32>(7);
    metadata[5] = -1;
    final path = (args[2] as String).toNativeUtf8(allocator: arena);
    final int rc;
    if (args[3] case final int longEdge) {
      final open = dll.lookupFunction<_TimelineOpenN, _TimelineOpenD>(
        'gm_frame_probe_open_timeline',
      );
      rc = open(
        path,
        out,
        longEdge,
        args[4] as int,
        args[5] == true ? 1 : 0,
        metadata,
      );
    } else {
      final open = dll.lookupFunction<_OpenN, _OpenD>('gm_frame_probe_open');
      rc = open(path, out, metadata, metadata + 1, metadata + 2, metadata + 3);
    }
    if (rc != 0) throw VideoFrameProbeError(rc);
    handle = out.value;
    final size = metadata[0] * metadata[1] * 3;
    if (size <= 0 || size > 0x7fffffff) throw StateError('Invalid frame size');
    final buffer = args[6] == true ? nullptr : arena<Uint8>(size);
    final pts = arena<Int64>(), duration = arena<Int64>();
    parent.send([commands.sendPort, ...metadata.asTypedList(7)]);
    commands.listen((message) {
      final reply = message[0] as SendPort;
      if (message[1] == 'close') {
        close!(handle);
        handle = nullptr;
        arena.releaseAll();
        // Keep the isolate alive until the parent receives this acknowledgement.
        reply.send(null);
        return;
      }
      try {
        final pixels = message[1] == 'skip' ? nullptr.cast<Uint8>() : buffer;
        final rc = next(handle, pixels, size, pts, duration);
        reply.send(
          rc == 0
              ? null
              : rc == 1
              ? [
                  pixels == nullptr
                      ? Uint8List(0)
                      : TransferableTypedData.fromList([
                          pixels.asTypedList(size),
                        ]),
                  pts.value,
                  duration.value,
                ]
              : VideoFrameProbeError(rc),
        );
      } catch (error) {
        reply.send(error.toString());
      }
    });
  } catch (error) {
    if (handle != nullptr) close?.call(handle);
    arena.releaseAll();
    commands.close();
    parent.send(error is VideoFrameProbeError ? error : error.toString());
  }
}
