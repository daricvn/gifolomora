import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../../../features/upscale_image/model/upscale_models.dart';

/// Offline 4x model adapter.
///
/// Model inference is advertised only by builds that bundle a platform native
/// adapter and matching ONNX Runtime. Classic methods remain usable without it.
final class ModelRunner {
  ModelRunner({this._forceCpu});

  final Future<bool> Function()? _forceCpu;
  Directory? _sessionDirectory;
  final Set<String> _modelPaths = <String>{};

  /// Build systems may disable model inference for classic packages that omit
  /// the model weights and ONNX Runtime native adapter.
  static const bool enabled = bool.fromEnvironment(
    'UPSCALE_MODEL_RUNTIME',
    defaultValue: true,
  );

  Future<void> enhance(
    String inputRgba,
    String outputRgba,
    ImageSize source,
    UpscaleModel model,
    bool Function() cancelled,
  ) async {
    if (!enabled || !Platform.isWindows && !Platform.isAndroid) {
      throw UpscaleProblem.modelUnavailable;
    }
    if (cancelled()) throw UpscaleProblem.cancelled;
    final modelAsset = switch (model) {
      UpscaleModel.photoM => 'assets/models/4xLocalSRPhoto_PULSE-96x12.onnx',
      UpscaleModel.illustration =>
        'assets/models/4xLocalSRIllustration_PULSE-64x8.onnx',
    };
    final expectedHash = switch (model) {
      UpscaleModel.photoM =>
        'a92c365274bd92456ec9a133933727806ce5fabf5d0066948f4bcb2b5be3e82c',
      UpscaleModel.illustration =>
        '58c6ba9d0e2cacd75b32061f1ef7be59d885a68f683a1d0a650bc1414f90d036',
    };
    final sessionDirectory = _sessionDirectory ??= await Directory.systemTemp
        .createTemp('gifolomora-upscale-');
    final modelFile = File(
      '${sessionDirectory.path}${Platform.pathSeparator}${modelAsset.split('/').last}',
    );
    final cancelFile = File('$outputRgba.cancel');
    await cancelFile.delete().catchError((_) => cancelFile);
    if (!await modelFile.exists()) {
      final ByteData bytes;
      try {
        bytes = await rootBundle.load(modelAsset);
      } on Object {
        throw UpscaleProblem.modelUnavailable;
      }
      final modelBytes = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
      if (!await _matchesHash(modelBytes, expectedHash)) {
        throw UpscaleProblem.modelUnavailable;
      }
      await modelFile.writeAsBytes(modelBytes, flush: true);
    }
    final forceCpu = Platform.isWindows && (await _forceCpu?.call() ?? false);
    if (cancelled()) throw UpscaleProblem.cancelled;
    // Signal cancellation between native tiles. Always await the call before
    // closing the session or letting the controller delete its scratch file.
    final timer = Timer.periodic(const Duration(milliseconds: 40), (timer) {
      if (!cancelled()) return;
      try {
        cancelFile.createSync();
        timer.cancel();
      } on FileSystemException {
        // Retry until the in-flight call completes. The result is discarded.
      }
    });
    try {
      final status = await _infer(
        inputRgba,
        outputRgba,
        source,
        modelFile.path,
        cancelFile.path,
        forceCpu,
      );
      if (status != 7) _modelPaths.add(modelFile.path);
      if (status == 2 || cancelled()) throw UpscaleProblem.cancelled;
      if (status == 7 || status == 6) throw UpscaleProblem.modelUnavailable;
      if (status == 3) throw UpscaleProblem.access;
      if (status != 0) throw UpscaleProblem.processing;
    } on UpscaleProblem {
      rethrow;
    } on Object {
      throw UpscaleProblem.modelUnavailable;
    } finally {
      timer.cancel();
      await cancelFile.delete().catchError((_) => cancelFile);
    }
  }

  Future<void> close() async {
    final directory = _sessionDirectory;
    if (directory == null) return;
    try {
      for (final path in _modelPaths) {
        await Isolate.run(() => _closeNative(path));
      }
    } finally {
      await directory.delete(recursive: true).catchError((_) => directory);
      _sessionDirectory = null;
      _modelPaths.clear();
    }
  }
}

// Keep closures sent to worker isolates separate from the cancellation
// callback, which can capture Riverpod state and platform handles.
Future<bool> _matchesHash(Uint8List bytes, String expected) =>
    Isolate.run(() => sha256.convert(bytes).toString() == expected);

Future<int> _infer(
  String input,
  String output,
  ImageSize size,
  String model,
  String cancelPath,
  bool forceCpu,
) => Isolate.run(
  () => _runNative(
    input,
    output,
    size.width,
    size.height,
    model,
    cancelPath,
    forceCpu,
  ),
);

typedef _NativeRun =
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
    );
typedef _NativeRunDart =
    int Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      int,
      int,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
    );

ffi.DynamicLibrary _adapter() {
  if (Platform.isWindows) {
    final override = Platform.environment['UPSCALE_ORT_DLL_PATH'];
    final ortPath =
        Platform.environment['FLUTTER_TEST'] == 'true' && override != null
        ? override
        : '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}onnxruntime.dll';
    final ort = ffi.DynamicLibrary.open(ortPath);
    final getBase = ort
        .lookupFunction<_OrtGetApiBaseNative, _OrtGetApiBaseDart>(
          'OrtGetApiBase',
        );
    final base = getBase();
    if (base == ffi.nullptr ||
        base.ref.getApi.asFunction<_OrtGetApiDart>()(22) == ffi.nullptr) {
      throw UpscaleProblem.modelUnavailable;
    }
  }
  final nativeOverride = Platform.environment['FLUTTER_TEST'] == 'true'
      ? Platform.environment['UPSCALE_NATIVE_DLL_PATH']
      : null;
  final nativePath =
      nativeOverride ??
      (Platform.isWindows
          ? '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}gm_upscale.dll'
          : 'libgm_upscale.so');
  return ffi.DynamicLibrary.open(nativePath);
}

int _runNative(
  String input,
  String output,
  int width,
  int height,
  String model,
  String cancelPath,
  bool forceCpu,
) {
  final library = _adapter();
  final run = library.lookupFunction<_NativeRun, _NativeRunDart>(
    forceCpu ? 'upscale_model_enhance_cpu' : 'upscale_model_enhance',
  );
  final inPath = input.toNativeUtf8();
  final outPath = output.toNativeUtf8();
  final netPath = model.toNativeUtf8();
  final stopPath = cancelPath.toNativeUtf8();
  try {
    return run(inPath, outPath, width, height, netPath, stopPath);
  } finally {
    malloc.free(inPath);
    malloc.free(outPath);
    malloc.free(netPath);
    malloc.free(stopPath);
  }
}

final class _OrtApiBase extends ffi.Struct {
  external ffi.Pointer<ffi.NativeFunction<_OrtGetApiNative>> getApi;
  external ffi.Pointer<ffi.NativeFunction<_OrtGetVersionNative>>
  getVersionString;
}

typedef _OrtGetApiNative = ffi.Pointer<ffi.Void> Function(ffi.Uint32);
typedef _OrtGetApiDart = ffi.Pointer<ffi.Void> Function(int);
typedef _OrtGetVersionNative = ffi.Pointer<Utf8> Function();
typedef _OrtGetApiBaseNative = ffi.Pointer<_OrtApiBase> Function();
typedef _OrtGetApiBaseDart = ffi.Pointer<_OrtApiBase> Function();

void _closeNative(String modelPath) {
  final library = _adapter();
  final close = library
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<Utf8>),
        void Function(ffi.Pointer<Utf8>)
      >('upscale_model_close');
  final path = modelPath.toNativeUtf8();
  try {
    close(path);
  } finally {
    malloc.free(path);
  }
}
