import '../../../core/services/upscale/upscale_sizing.dart';
import 'image_selection.dart';

export '../../../core/services/upscale/upscale_sizing.dart';
export 'image_selection.dart';

enum UpscaleMethod { sharpen, bicubic, lanczos, spline, model }

enum UpscaleModel { photoM, illustration }

enum UpscaleOutputFormat { original, png, jpeg, webp }

enum UpscaleStatus { saved, skipped, unsupported, failed, cancelled }

enum UpscaleFallback { encoder, alpha }

enum UpscaleFallbackReason { unavailableEncoder, transparency }

enum UpscaleProblem implements Exception {
  animated,
  unsupported,
  invalid,
  tooLarge,
  previewTooLarge,
  previewSkipped,
  access,
  processing,
  modelUnavailable,
  cancelled,
  probe,
  verification,
  space,
  encoderUnavailable,
  sourceChanged,
}

/// Immutable settings for one upscale render.
///
/// Inactive controls remain stored so switching modes restores the user's
/// previous choices. Validation and the render keys only include active
/// controls.
final class UpscaleOptions {
  const UpscaleOptions({
    this.size = const Multiply(2),
    this.method = UpscaleMethod.lanczos,
    this.model = UpscaleModel.photoM,
    this.modelStrength = 100,
    this.sharpen = false,
    this.sharpenAmount = 0.6,
    this.outputFormat = UpscaleOutputFormat.original,
    this.jpegQuality = 95,
    this.webpLossless = true,
    this.webpQuality = 90,
  });

  final UpscaleSize size;
  final UpscaleMethod method;
  final UpscaleModel model;
  final int modelStrength;
  final bool sharpen;
  final double sharpenAmount;
  final UpscaleOutputFormat outputFormat;
  final int jpegQuality;
  final bool webpLossless;
  final int webpQuality;

  bool get enhance => size is KeepOriginal;
  bool get usesModel => method == UpscaleMethod.model;
  bool get usesFinishingSharpen => method == UpscaleMethod.sharpen || sharpen;
  bool get finishingSharpenIsAdditional =>
      sharpen && method != UpscaleMethod.sharpen;

  bool get valid {
    if (!size.valid ||
        (method != UpscaleMethod.model &&
            enhance != (method == UpscaleMethod.sharpen)) ||
        (method == UpscaleMethod.model &&
            (modelStrength < 0 || modelStrength > 100))) {
      return false;
    }
    if (usesFinishingSharpen &&
        (!sharpenAmount.isFinite || sharpenAmount < 0 || sharpenAmount > 1)) {
      return false;
    }
    if (outputFormat == UpscaleOutputFormat.jpeg &&
        (jpegQuality < 70 || jpegQuality > 100 || jpegQuality % 5 != 0)) {
      return false;
    }
    if (outputFormat == UpscaleOutputFormat.webp &&
        !webpLossless &&
        (webpQuality < 0 || webpQuality > 100)) {
      return false;
    }
    return true;
  }

  void validate() {
    if (!valid) throw UpscaleProblem.invalid;
  }

  UpscaleOptions copyWith({
    UpscaleSize? size,
    UpscaleMethod? method,
    UpscaleModel? model,
    int? modelStrength,
    bool? sharpen,
    double? sharpenAmount,
    UpscaleOutputFormat? outputFormat,
    int? jpegQuality,
    bool? webpLossless,
    int? webpQuality,
  }) => UpscaleOptions(
    size: size ?? this.size,
    method: method ?? this.method,
    model: model ?? this.model,
    modelStrength: modelStrength ?? this.modelStrength,
    sharpen: sharpen ?? this.sharpen,
    sharpenAmount: sharpenAmount ?? this.sharpenAmount,
    outputFormat: outputFormat ?? this.outputFormat,
    jpegQuality: jpegQuality ?? this.jpegQuality,
    webpLossless: webpLossless ?? this.webpLossless,
    webpQuality: webpQuality ?? this.webpQuality,
  );

  /// Settings that affect oriented source preparation or model inference.
  String get preparationKey {
    final sizeKey = switch (size) {
      KeepOriginal() => 'original',
      Multiply(:final factor) => 'multiply:$factor',
      FitWithin(:final maxWidth, :final maxHeight) =>
        'fit:$maxWidth:$maxHeight',
    };
    final infer = method == UpscaleMethod.model && modelStrength > 0;
    return '$sizeKey|$method|${infer ? model : '-'}|${infer ? 'inference' : '-'}';
  }

  /// Settings that affect final pixels or bytes, excluding inactive controls.
  String get finishingKey {
    final parts = <Object?>[
      preparationKey,
      if (method == UpscaleMethod.model) modelStrength,
      if (usesFinishingSharpen) sharpenAmount,
      outputFormat,
      if (outputFormat == UpscaleOutputFormat.jpeg) jpegQuality,
      if (outputFormat == UpscaleOutputFormat.webp) ...[
        webpLossless,
        if (!webpLossless) webpQuality,
      ],
    ];
    return parts.join('|');
  }

  @override
  bool operator ==(Object other) =>
      other is UpscaleOptions &&
      _sizeEquals(size, other.size) &&
      method == other.method &&
      model == other.model &&
      modelStrength == other.modelStrength &&
      sharpen == other.sharpen &&
      sharpenAmount == other.sharpenAmount &&
      outputFormat == other.outputFormat &&
      jpegQuality == other.jpegQuality &&
      webpLossless == other.webpLossless &&
      webpQuality == other.webpQuality;

  @override
  int get hashCode => Object.hash(
    _sizeHash(size),
    method,
    model,
    modelStrength,
    sharpen,
    sharpenAmount,
    outputFormat,
    jpegQuality,
    webpLossless,
    webpQuality,
  );

  static bool _sizeEquals(UpscaleSize a, UpscaleSize b) => switch ((a, b)) {
    (KeepOriginal(), KeepOriginal()) => true,
    (Multiply(factor: final left), Multiply(factor: final right)) =>
      left == right,
    (
      FitWithin(maxWidth: final leftWidth, maxHeight: final leftHeight),
      FitWithin(maxWidth: final rightWidth, maxHeight: final rightHeight),
    ) =>
      leftWidth == rightWidth && leftHeight == rightHeight,
    _ => false,
  };

  static int _sizeHash(UpscaleSize size) => switch (size) {
    KeepOriginal() => 'original'.hashCode,
    Multiply(:final factor) => Object.hash('multiply', factor),
    FitWithin(:final maxWidth, :final maxHeight) => Object.hash(
      'fit',
      maxWidth,
      maxHeight,
    ),
  };
}

abstract interface class UpscaleEngine {
  Future<UpscaleOutput> process(
    String input,
    String jobDir,
    UpscaleOptions options,
    bool Function() cancelled,
  );
  Future<void> close();
}

/// Job-owned, oriented source and optional model layer used to render a
/// preview revision. Paths become invalid when [ownerPath] is cleaned.
final class PreparedUpscaleImage {
  const PreparedUpscaleImage({
    required this.ownerPath,
    required this.sourcePath,
    required this.plan,
    required this.sourceSize,
    required this.targetSize,
    required this.extension,
    required this.hasAlpha,
    required this.reducedDepth,
    required this.preparationKey,
    required this.method,
    required this.model,
    this.modelLayerPath,
    this.sourceDigest,
    this.estimatedPreviewBytes = 0,
    this.skipped = false,
  });

  final String ownerPath;
  final String sourcePath;
  final UpscalePlan plan;
  final ImageSize sourceSize;
  final ImageSize targetSize;
  final String extension;
  final bool hasAlpha;
  final bool reducedDepth;
  final String preparationKey;
  final UpscaleMethod method;
  final UpscaleModel model;
  final String? modelLayerPath;
  final String? sourceDigest;
  final int estimatedPreviewBytes;
  final bool skipped;
  bool get hasModelLayer => modelLayerPath != null;
}

/// Increasing revisions identify slider and encoding refreshes. Every output
/// revision must have a distinct path.
final class PreviewRevision {
  const PreviewRevision(this.value);
  final int value;

  @override
  bool operator ==(Object other) =>
      other is PreviewRevision && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

/// A candidate is safe to show/save only after signature, format and
/// dimensions have been checked from its encoded bytes.
final class VerifiedUpscaleCandidate {
  const VerifiedUpscaleCandidate({
    required this.path,
    required this.revision,
    required this.dimensions,
    required this.effectiveSettings,
    required this.extension,
    required this.outputBytes,
    this.fallback,
    this.fallbackReason,
  });

  final String path;
  final PreviewRevision revision;
  final ImageSize dimensions;
  final UpscaleOptions effectiveSettings;
  final String extension;
  final int outputBytes;
  final UpscaleFallback? fallback;
  final UpscaleFallbackReason? fallbackReason;
}

abstract interface class UpscalePreviewEngine {
  Future<PreparedUpscaleImage> prepare(
    String input,
    String ownerPath,
    UpscaleOptions options,
    bool Function() cancelled,
  );

  Future<VerifiedUpscaleCandidate> finish(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String outputPath,
    PreviewRevision revision,
    bool Function() cancelled,
  );

  Future<void> close();
}

final class UpscaleOutput {
  const UpscaleOutput(
    this.plan, {
    this.path,
    this.extension,
    this.actual,
    this.fallback,
    this.fallbackReason,
    this.outputBytes,
    this.effectiveSettings,
    this.reducedDepth = false,
  });

  final UpscalePlan plan;
  final String? path;
  final String? extension;
  final ImageSize? actual;
  final UpscaleFallback? fallback;
  final UpscaleFallbackReason? fallbackReason;
  final int? outputBytes;
  final UpscaleOptions? effectiveSettings;
  final bool reducedDepth;

  UpscaleOutput withoutTemporaryPath() => UpscaleOutput(
    plan,
    extension: extension,
    actual: actual,
    fallback: fallback,
    fallbackReason: fallbackReason,
    outputBytes: outputBytes,
    effectiveSettings: effectiveSettings,
    reducedDepth: reducedDepth,
  );
}

final class UpscaleResult {
  const UpscaleResult(
    this.item,
    this.status, {
    this.output,
    this.destination,
    this.problem,
  });

  final ImageItem item;
  final UpscaleStatus status;
  final UpscaleOutput? output;
  final String? destination;
  final UpscaleProblem? problem;
}

final class UpscaleReport {
  UpscaleReport(this.source, this.options, List<UpscaleResult> results)
    : results = List.unmodifiable(results);
  final ImageSource source;
  final UpscaleOptions options;
  final List<UpscaleResult> results;
  int count(UpscaleStatus status) =>
      results.where((r) => r.status == status).length;
}
