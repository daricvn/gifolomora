import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../features/upscale_image/model/upscale_models.dart';
import '../ffmpeg/ffmpeg_command.dart';
import '../ffmpeg/ffmpeg_progress.dart' show FfmpegError;
import '../ffmpeg/ffmpeg_service.dart';
import 'model_runner.dart';
import 'upscale_inspector.dart';
import 'upscale_pixel_mixer.dart';

/// Caller-owned still-image renderer. Preparation retains only oriented source
/// and native raw model layers in its job directory. Native 4x output never
/// enters a Dart image buffer.
final class StillImageEngine implements UpscaleEngine, UpscalePreviewEngine {
  StillImageEngine(this.ffmpeg, {this.runner});

  final FfmpegService ffmpeg;
  final ModelRunner? runner;
  PreparedUpscaleImage? _sourceLayerOwner;
  (PreparedUpscaleImage, String, String)? _finishedPixels;

  @override
  Future<UpscaleOutput> process(
    String input,
    String jobDir,
    UpscaleOptions options,
    bool Function() cancelled,
  ) async {
    options.validate();
    if (cancelled()) throw UpscaleProblem.cancelled;
    try {
      final prepared = await _prepare(
        input,
        jobDir,
        options,
        cancelled,
        preview: false,
      );
      if (prepared.skipped) return UpscaleOutput(prepared.plan);
      final candidate = await finish(
        prepared,
        options,
        p.join(jobDir, 'result'),
        const PreviewRevision(0),
        cancelled,
      );
      return UpscaleOutput(
        prepared.plan,
        path: candidate.path,
        extension: candidate.extension,
        actual: candidate.dimensions,
        fallback: candidate.fallback,
        fallbackReason: candidate.fallbackReason,
        outputBytes: candidate.outputBytes,
        effectiveSettings: candidate.effectiveSettings,
        reducedDepth: prepared.reducedDepth,
      );
    } on UpscaleProblem {
      rethrow;
    } on UpscaleInspectionFailure catch (e) {
      throw _inspectionProblem(e);
    } on FileSystemException {
      throw UpscaleProblem.access;
    } catch (_) {
      throw UpscaleProblem.processing;
    }
  }

  @override
  Future<PreparedUpscaleImage> prepare(
    String input,
    String ownerPath,
    UpscaleOptions options,
    bool Function() cancelled,
  ) async {
    options.validate();
    if (cancelled()) throw UpscaleProblem.cancelled;
    try {
      return await _prepare(
        input,
        ownerPath,
        options,
        cancelled,
        preview: true,
      );
    } on UpscaleProblem {
      rethrow;
    } on UpscaleInspectionFailure catch (e) {
      throw _inspectionProblem(e);
    } on FileSystemException {
      throw UpscaleProblem.access;
    } catch (_) {
      throw UpscaleProblem.processing;
    }
  }

  Future<PreparedUpscaleImage> _prepare(
    String input,
    String ownerPath,
    UpscaleOptions options,
    bool Function() cancelled, {
    required bool preview,
  }) async {
    final inspection = await UpscaleInspector.inspect(
      input,
      model: options.usesModel && options.modelStrength > 0,
      size: options.size,
      preview: preview,
    );
    final plan = resolveUpscale(inspection.size, options.size);
    final estimate = UpscaleInspector.estimatePreviewBytes(
      source: inspection.size,
      target: plan.target,
      model: options.usesModel && options.modelStrength > 0,
    );
    if (plan.skipped) {
      return PreparedUpscaleImage(
        ownerPath: ownerPath,
        sourcePath: input,
        plan: plan,
        sourceSize: inspection.size,
        targetSize: plan.target,
        extension: inspection.extension,
        hasAlpha: inspection.hasAlpha,
        reducedDepth: false,
        preparationKey: options.preparationKey,
        method: options.method,
        model: options.model,
        estimatedPreviewBytes: estimate,
        skipped: true,
      );
    }
    if (cancelled()) throw UpscaleProblem.cancelled;

    final normalized = p.join(ownerPath, 'oriented.png');
    final normalizedBytes = await Isolate.run(
      () => img.encodePng(inspection.image),
    );
    if (cancelled()) throw UpscaleProblem.cancelled;
    await File(normalized).writeAsBytes(normalizedBytes, flush: true);
    if (cancelled()) throw UpscaleProblem.cancelled;

    String? modelLayer;
    if (options.usesModel && options.modelStrength > 0) {
      modelLayer = await _prepareModel(
        inspection,
        normalized,
        ownerPath,
        plan,
        options.model,
        cancelled,
      );
    }
    return PreparedUpscaleImage(
      ownerPath: ownerPath,
      sourcePath: normalized,
      plan: plan,
      sourceSize: inspection.size,
      targetSize: plan.target,
      extension: inspection.extension,
      hasAlpha: inspection.hasAlpha,
      reducedDepth: inspection.reducedDepth,
      preparationKey: options.preparationKey,
      model: options.model,
      method: options.method,
      modelLayerPath: modelLayer,
      estimatedPreviewBytes: estimate,
    );
  }

  Future<String> _prepareModel(
    UpscaleInspection inspection,
    String normalized,
    String ownerPath,
    UpscalePlan plan,
    UpscaleModel model,
    bool Function() cancelled,
  ) async {
    final activeRunner = runner;
    if (activeRunner == null) throw UpscaleProblem.modelUnavailable;
    final rgbaInput = await Isolate.run(
      () => inspection.image
          .convert(numChannels: 4)
          .getBytes(order: img.ChannelOrder.rgba),
    );
    final inputRaw = p.join(ownerPath, 'model-input.rgba');
    final outputRaw = p.join(ownerPath, 'model-output.rgba');
    final modelLayer = p.join(ownerPath, 'model-layer.png');
    try {
      if (cancelled()) throw UpscaleProblem.cancelled;
      await File(inputRaw).writeAsBytes(rgbaInput, flush: true);
      if (cancelled()) throw UpscaleProblem.cancelled;
      await activeRunner.enhance(
        inputRaw,
        outputRaw,
        inspection.size,
        model,
        cancelled,
      );
      if (cancelled()) throw UpscaleProblem.cancelled;
      final expected =
          inspection.size.width * 4 * inspection.size.height * 4 * 4;
      if (await File(outputRaw).length() != expected) {
        throw UpscaleProblem.verification;
      }
      final resampled = await ffmpeg.runStillImageRawRgba(
        rawPath: outputRaw,
        alphaPath: normalized,
        outputPath: modelLayer,
        rawWidth: inspection.size.width * 4,
        rawHeight: inspection.size.height * 4,
        outputWidth: plan.target.width,
        outputHeight: plan.target.height,
        encoding: StillImageEncoding.png,
        exactSourceAlpha: plan.target == plan.source,
      );
      if (resampled.isErr) throw _mapFfmpegError(resampled.error, cancelled());
      await _verify(modelLayer, plan.target);
      if (cancelled()) throw UpscaleProblem.cancelled;
      return modelLayer;
    } finally {
      for (final path in [inputRaw, outputRaw]) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    }
  }

  @override
  Future<VerifiedUpscaleCandidate> finish(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String outputPath,
    PreviewRevision revision,
    bool Function() cancelled,
  ) async {
    options.validate();
    if (cancelled()) throw UpscaleProblem.cancelled;
    if (prepared.skipped) throw UpscaleProblem.invalid;
    if (prepared.preparationKey != options.preparationKey ||
        prepared.method != options.method ||
        prepared.model != options.model) {
      throw UpscaleProblem.invalid;
    }
    try {
      final selected = await _resolveEncoding(prepared, options);
      final target = _withExtension(outputPath, selected.encoding.extension);
      final parents = File(target).parent;
      if (!await parents.exists()) await parents.create(recursive: true);
      if (cancelled()) throw UpscaleProblem.cancelled;

      if (options.outputFormat == UpscaleOutputFormat.original) {
        await _render(prepared, options, target, selected, cancelled);
      } else {
        final pixelKey = options
            .copyWith(outputFormat: UpscaleOutputFormat.original)
            .finishingKey;
        final pixels = p.join(prepared.ownerPath, 'finished-pixels.png');
        if (_finishedPixels != (prepared, pixelKey, pixels)) {
          _finishedPixels = null;
          await _render(
            prepared,
            options,
            pixels,
            _ResolvedEncoding(StillImageEncoding.png, null, null),
            cancelled,
          );
          if (cancelled()) throw UpscaleProblem.cancelled;
          _finishedPixels = (prepared, pixelKey, pixels);
        }
        await _encodeStill(
          pixels,
          target,
          'null',
          selected.encoding,
          cancelled,
        );
      }
      if (cancelled()) throw UpscaleProblem.cancelled;
      final verified = await _verify(target, prepared.targetSize);
      final effective =
          selected.fallbackReason == UpscaleFallbackReason.transparency &&
              options.outputFormat == UpscaleOutputFormat.jpeg
          ? options.copyWith(outputFormat: UpscaleOutputFormat.png)
          : options;
      return VerifiedUpscaleCandidate(
        path: target,
        revision: revision,
        dimensions: verified.dimensions,
        effectiveSettings: effective,
        extension: selected.encoding.extension,
        outputBytes: verified.bytes,
        fallback: selected.fallback,
        fallbackReason: selected.fallbackReason,
      );
    } on UpscaleProblem {
      rethrow;
    } on FileSystemException {
      throw UpscaleProblem.access;
    } catch (_) {
      throw UpscaleProblem.processing;
    }
  }

  Future<void> _render(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String output,
    _ResolvedEncoding selected,
    bool Function() cancelled,
  ) async {
    if (prepared.method == UpscaleMethod.model && options.modelStrength > 0) {
      if (!prepared.hasModelLayer) throw UpscaleProblem.modelUnavailable;
      await _renderModel(prepared, options, output, selected, cancelled);
    } else {
      await _renderClassic(
        prepared,
        options,
        output,
        selected.encoding,
        cancelled,
      );
    }
  }

  Future<void> _renderModel(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String output,
    _ResolvedEncoding selected,
    bool Function() cancelled,
  ) async {
    final strength = options.modelStrength;
    if (strength == 100 && !options.finishingSharpenIsAdditional) {
      await _encodeStill(
        prepared.modelLayerPath!,
        output,
        'null',
        selected.encoding,
        cancelled,
      );
      return;
    }

    final work = p.join(
      prepared.ownerPath,
      'preview-${_safeRevisionSuffix(output)}.png',
    );
    if (strength == 100) {
      // The full-strength target layer was built during preparation.
      await _encodeStill(
        prepared.modelLayerPath!,
        work,
        'null',
        StillImageEncoding.png,
        cancelled,
      );
    } else {
      final sourceTarget = p.join(prepared.ownerPath, 'source-target.png');
      if (!identical(_sourceLayerOwner, prepared)) {
        _sourceLayerOwner = null;
        await _renderSourceLayer(prepared, sourceTarget, cancelled);
        _sourceLayerOwner = prepared;
      }
      if (cancelled()) throw UpscaleProblem.cancelled;
      final sourceBytes = await File(sourceTarget).readAsBytes();
      final modelBytes = await File(prepared.modelLayerPath!).readAsBytes();
      final mixed = await Isolate.run(
        () => UpscalePixelMixer.mixPng(sourceBytes, modelBytes, strength),
      );
      if (cancelled()) throw UpscaleProblem.cancelled;
      await File(work).writeAsBytes(mixed, flush: true);
    }
    try {
      if (cancelled()) throw UpscaleProblem.cancelled;
      if (options.finishingSharpenIsAdditional) {
        await _encodeWithSharpen(
          work,
          output,
          selected.encoding,
          prepared.targetSize,
          options.sharpenAmount,
          cancelled,
        );
      } else {
        await _encodeStill(work, output, 'null', selected.encoding, cancelled);
      }
    } finally {
      final file = File(work);
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _renderSourceLayer(
    PreparedUpscaleImage prepared,
    String output,
    bool Function() cancelled,
  ) async {
    final scale = prepared.targetSize == prepared.sourceSize
        ? 'null'
        : 'format=rgba,premultiply=inplace=1,'
              'scale=${prepared.targetSize.width}:${prepared.targetSize.height}:flags=lanczos,'
              'unpremultiply=inplace=1';
    await _encodeStill(
      prepared.sourcePath,
      output,
      scale,
      StillImageEncoding.png,
      cancelled,
    );
  }

  Future<void> _renderClassic(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String output,
    StillImageEncoding encoding,
    bool Function() cancelled,
  ) async {
    final method = options.method == UpscaleMethod.model
        ? UpscaleMethod.lanczos
        : options.method;
    final resize = prepared.targetSize == prepared.sourceSize
        ? null
        : 'scale=${prepared.targetSize.width}:${prepared.targetSize.height}:'
              'flags=${_scaleFlag(method)}';
    if (options.usesFinishingSharpen) {
      await _encodeWithSharpen(
        prepared.sourcePath,
        output,
        encoding,
        prepared.targetSize,
        options.sharpenAmount,
        cancelled,
        scaleFilter: resize,
      );
    } else {
      final filter = resize == null
          ? 'null'
          : 'format=rgba,premultiply=inplace=1,$resize,unpremultiply=inplace=1';
      await _encodeStill(
        prepared.sourcePath,
        output,
        filter,
        encoding,
        cancelled,
      );
    }
  }

  Future<void> _encodeWithSharpen(
    String input,
    String output,
    StillImageEncoding encoding,
    ImageSize target,
    double amount,
    bool Function() cancelled, {
    String? scaleFilter,
  }) async {
    final alphaScale = scaleFilter == null
        ? ''
        : ',scale=${target.width}:${target.height}:flags='
              '${RegExp(r'flags=([^,]+)').firstMatch(scaleFilter)?.group(1) ?? 'lanczos'}';
    final scale = scaleFilter == null ? '' : '$scaleFilter,';
    final filter =
        '[0:v]format=rgba,split=2[base][alphaSource];'
        '[base]format=yuva444p,premultiply=inplace=1,$scale'
        'unsharp=5:5:${amount.toStringAsFixed(1)}:5:5:0,'
        'unpremultiply=inplace=1[detail];'
        '[alphaSource]format=rgba,alphaextract$alphaScale[alpha];'
        '[detail][alpha]alphamerge,setsar=1[out]';
    await _encodeStill(input, output, filter, encoding, cancelled);
  }

  Future<void> _encodeStill(
    String input,
    String output,
    String filter,
    StillImageEncoding encoding,
    bool Function() cancelled,
  ) async {
    if (cancelled()) throw UpscaleProblem.cancelled;
    final result = await ffmpeg.runStillImage(
      inputPath: input,
      outputPath: output,
      filter: filter,
      encoding: encoding,
    );
    if (result.isErr) throw _mapFfmpegError(result.error, cancelled());
  }

  Future<_ResolvedEncoding> _resolveEncoding(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
  ) async {
    late StillImageEncoding encoding;
    UpscaleFallback? fallback;
    UpscaleFallbackReason? reason;
    switch (options.outputFormat) {
      case UpscaleOutputFormat.png:
        encoding = StillImageEncoding.png;
        break;
      case UpscaleOutputFormat.jpeg:
        if (prepared.hasAlpha) {
          encoding = StillImageEncoding.png;
          fallback = UpscaleFallback.alpha;
          reason = UpscaleFallbackReason.transparency;
        } else {
          encoding = StillImageEncoding.jpeg(options.jpegQuality);
        }
        break;
      case UpscaleOutputFormat.webp:
        encoding = StillImageEncoding.webp(
          lossless: options.webpLossless,
          quality: options.webpQuality,
        );
        break;
      case UpscaleOutputFormat.original:
        if (prepared.hasAlpha &&
            (prepared.extension == 'jpg' || prepared.extension == 'bmp')) {
          encoding = StillImageEncoding.png;
          fallback = UpscaleFallback.alpha;
          reason = UpscaleFallbackReason.transparency;
        } else {
          encoding = _originalEncoding(prepared.extension);
        }
        break;
    }

    if (await _encoderAvailable(encoding.encoder)) {
      return _ResolvedEncoding(encoding, fallback, reason);
    }
    if (options.outputFormat != UpscaleOutputFormat.original) {
      throw UpscaleProblem.encoderUnavailable;
    }
    if (!await _encoderAvailable(StillImageEncoding.png.encoder)) {
      throw UpscaleProblem.encoderUnavailable;
    }
    return _ResolvedEncoding(
      StillImageEncoding.png,
      UpscaleFallback.encoder,
      UpscaleFallbackReason.unavailableEncoder,
    );
  }

  StillImageEncoding _originalEncoding(String extension) => switch (extension) {
    'jpg' || 'jpeg' => StillImageEncoding.originalJpeg,
    'png' => StillImageEncoding.png,
    'webp' => StillImageEncoding.webp(lossless: true),
    'bmp' => StillImageEncoding.bmp,
    _ => throw UpscaleProblem.unsupported,
  };

  Future<bool> _encoderAvailable(String encoder) async {
    try {
      return await ffmpeg.supportsStillEncoder(encoder);
    } on Object {
      throw UpscaleProblem.probe;
    }
  }

  String _scaleFlag(UpscaleMethod method) => switch (method) {
    UpscaleMethod.bicubic => 'bicubic',
    UpscaleMethod.lanczos || UpscaleMethod.model => 'lanczos',
    UpscaleMethod.spline => 'spline',
    UpscaleMethod.sharpen => 'lanczos',
  };

  String _withExtension(String path, String extension) {
    final current = p.extension(path).replaceFirst('.', '').toLowerCase();
    if (current == extension || (current == 'jpeg' && extension == 'jpg')) {
      return path;
    }
    return '${p.withoutExtension(path)}.$extension';
  }

  String _safeRevisionSuffix(String output) {
    final name = p
        .basenameWithoutExtension(output)
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return name.isEmpty ? 'candidate' : name;
  }

  Future<({ImageSize dimensions, int bytes})> _verify(
    String path,
    ImageSize expected,
  ) async {
    final file = File(path);
    if (!await file.exists()) throw UpscaleProblem.verification;
    final length = await file.length();
    if (length == 0) throw UpscaleProblem.verification;
    final bytes = await file.readAsBytes();
    final extension = p.extension(path).toLowerCase();
    if (!_hasExpectedSignature(bytes, extension)) {
      throw UpscaleProblem.verification;
    }
    final img.Image? decoded = await Isolate.run(
      () => switch (extension) {
        '.png' => img.decodePng(bytes),
        '.jpg' || '.jpeg' => img.decodeJpg(bytes),
        '.bmp' => img.decodeBmp(bytes),
        '.webp' => img.decodeWebP(bytes),
        _ => null,
      },
    );
    if (decoded == null ||
        decoded.width != expected.width ||
        decoded.height != expected.height) {
      throw UpscaleProblem.verification;
    }
    return (
      dimensions: ImageSize(decoded.width, decoded.height),
      bytes: length,
    );
  }

  bool _hasExpectedSignature(List<int> b, String extension) =>
      switch (extension) {
        '.png' =>
          b.length >= 8 &&
              b[0] == 0x89 &&
              b[1] == 0x50 &&
              b[2] == 0x4e &&
              b[3] == 0x47,
        '.jpg' || '.jpeg' =>
          b.length >= 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff,
        '.bmp' => b.length >= 2 && b[0] == 0x42 && b[1] == 0x4d,
        '.webp' =>
          b.length >= 12 && String.fromCharCodes(b.skip(8).take(4)) == 'WEBP',
        _ => false,
      };

  UpscaleProblem _inspectionProblem(UpscaleInspectionFailure failure) =>
      switch (failure) {
        UpscaleInspectionFailure.animated => UpscaleProblem.animated,
        UpscaleInspectionFailure.unsupported => UpscaleProblem.unsupported,
        UpscaleInspectionFailure.tooLarge => UpscaleProblem.tooLarge,
        UpscaleInspectionFailure.previewTooLarge =>
          UpscaleProblem.previewTooLarge,
        UpscaleInspectionFailure.invalid => UpscaleProblem.invalid,
      };

  UpscaleProblem _mapFfmpegError(FfmpegError error, bool cancelled) {
    if (error.cancelled || cancelled) return UpscaleProblem.cancelled;
    final details = '${error.message} ${error.stderr ?? ''}'.toLowerCase();
    if (details.contains('unknown encoder') ||
        details.contains('encoder not found') ||
        details.contains('requested output format')) {
      return UpscaleProblem.encoderUnavailable;
    }
    if (details.contains('no space left') || details.contains('disk full')) {
      return UpscaleProblem.space;
    }
    if (details.contains('permission denied') ||
        details.contains('access is denied') ||
        details.contains('read-only file system')) {
      return UpscaleProblem.access;
    }
    return UpscaleProblem.processing;
  }

  @override
  Future<void> close() async => runner?.close();
}

final class _ResolvedEncoding {
  const _ResolvedEncoding(this.encoding, this.fallback, this.fallbackReason);
  final StillImageEncoding encoding;
  final UpscaleFallback? fallback;
  final UpscaleFallbackReason? fallbackReason;
}
