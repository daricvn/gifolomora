import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../model/upscale_models.dart';

String modelLabel(UpscaleModel model) => switch (model) {
  UpscaleModel.photoM => 'Photo M',
  UpscaleModel.illustration => 'Illustration',
};

String outputFormatLabel(AppLocalizations l, UpscaleOutputFormat format) =>
    switch (format) {
      UpscaleOutputFormat.original => l.upscaleFormatOriginal,
      UpscaleOutputFormat.png => l.upscaleFormatPng,
      UpscaleOutputFormat.jpeg => l.upscaleFormatJpeg,
      UpscaleOutputFormat.webp => l.upscaleFormatWebp,
    };

String methodLabel(AppLocalizations l, UpscaleMethod method) =>
    switch (method) {
      UpscaleMethod.sharpen => l.upscaleSharpen,
      UpscaleMethod.bicubic => 'Bicubic',
      UpscaleMethod.lanczos => 'Lanczos',
      UpscaleMethod.spline => 'Spline',
      UpscaleMethod.model => l.upscaleModel,
    };

String fallbackText(AppLocalizations l, UpscaleFallback reason) =>
    switch (reason) {
      UpscaleFallback.alpha => l.upscaleAlphaFallback,
      UpscaleFallback.encoder => l.upscaleEncoderFallback,
    };

String problemText(AppLocalizations l, UpscaleProblem problem) =>
    switch (problem) {
      UpscaleProblem.animated => l.upscaleAnimated,
      UpscaleProblem.unsupported => l.pngOutcomeUnsupported,
      UpscaleProblem.invalid => l.upscaleInvalid,
      UpscaleProblem.tooLarge => l.pngErrorTooLarge,
      UpscaleProblem.previewTooLarge => l.upscalePreviewTooLarge,
      UpscaleProblem.previewSkipped => l.upscaleSkipHint,
      UpscaleProblem.access => l.pngErrorAccess,
      UpscaleProblem.processing => l.upscaleProcessingError,
      UpscaleProblem.modelUnavailable => l.upscaleModelError,
      UpscaleProblem.cancelled => l.upscaleCancelled,
      UpscaleProblem.probe => l.upscaleProbeError,
      UpscaleProblem.verification => l.upscaleVerificationError,
      UpscaleProblem.space => l.upscaleSpace,
      UpscaleProblem.encoderUnavailable => l.upscaleEncoderUnavailable,
      UpscaleProblem.sourceChanged => l.upscaleSourceChanged,
    };

String _status(AppLocalizations l, UpscaleStatus status) => switch (status) {
  UpscaleStatus.saved => l.webmSavedToast,
  UpscaleStatus.failed => l.upscaleFailed,
  UpscaleStatus.unsupported => l.pngOutcomeUnsupported,
  UpscaleStatus.skipped => l.upscaleSkipped,
  UpscaleStatus.cancelled => l.upscaleCancelled,
};

class UpscaleResults extends StatelessWidget {
  const UpscaleResults(this.report, {super.key});
  final UpscaleReport report;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final options = report.options;
    return AlertDialog(
      backgroundColor: AppColors.bg1,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(l.upscaleResults),
      content: SizedBox(
        width: 520,
        height: MediaQuery.sizeOf(context).height * .6,
        child: ListView.separated(
          itemCount: report.results.length + 1,
          separatorBuilder: (_, _) =>
              const Divider(color: AppColors.glassStroke),
          itemBuilder: (_, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      options.enhance ? l.upscaleKeep : l.upscaleEnlarge,
                      methodLabel(l, options.method),
                      if (options.method == UpscaleMethod.model)
                        '${modelLabel(options.model)} · ${options.modelStrength}%',
                      l.upscaleOutputFormat,
                      outputFormatLabel(l, options.outputFormat),
                    ].join(' · '),
                    style: const TextStyle(color: AppColors.accentB),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      for (final status in UpscaleStatus.values)
                        if (report.count(status) > 0)
                          Text(
                            '${_status(l, status)}  ${report.count(status)}',
                          ),
                    ],
                  ),
                ],
              );
            }
            final result = report.results[index - 1];
            final output = result.output;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.item.relativePath,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  [
                    _status(l, result.status),
                    if (output != null)
                      output.plan.skipped
                          ? '${output.plan.source}'
                          : '${output.plan.source} → ${output.actual}',
                    if (output?.extension case final ext?) ext.toUpperCase(),
                    if (output?.outputBytes case final bytes?) '$bytes bytes',
                  ].join(' · '),
                ),
                if (result.status == UpscaleStatus.skipped)
                  Text(l.upscaleSkipHint),
                if (result.problem case final problem?)
                  Text(problemText(l, problem)),
                if (output?.fallback case final reason?)
                  Text(fallbackText(l, reason)),
                if (output?.effectiveSettings case final effective?)
                  if (effective.usesFinishingSharpen)
                    Text(
                      '${l.upscaleSharpenAmount}: ${effective.sharpenAmount.toStringAsFixed(1)}',
                    ),
                if (output?.reducedDepth == true) Text(l.upscaleDepth),
                if (output?.extension == 'jpg' || output?.extension == 'jpeg')
                  Text(l.upscaleJpeg),
                if (result.destination case final path?)
                  SelectableText(
                    path,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textLo,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.commonClose),
        ),
      ],
    );
  }
}
