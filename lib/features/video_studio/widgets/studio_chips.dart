import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../_shared/widgets/option_slider.dart';
import '../../../l10n/app_localizations.dart';
import '../view/studio_format.dart';

/// Small labeled time readout (icon + label + mm:ss), used by the trim and
/// cut panels.
class TrimChip extends StatelessWidget {
  const TrimChip({
    super.key,
    required this.icon,
    required this.label,
    required this.ms,
    this.highlight = false,
  });
  final IconData icon;
  final String label;
  final int ms;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final accent = highlight ? AppColors.accentA : AppColors.accentB;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: highlight ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: accent, size: 12),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(color: AppColors.textLo, fontSize: 10),
          ),
          const SizedBox(width: 4),
          Text(
            fmtMs(ms),
            style: TextStyle(
              color: highlight ? AppColors.textHi : AppColors.accentB,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Small pill toggle used by the Properties panel's loop-count row.
class SmallChip extends StatelessWidget {
  const SmallChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accentA.withValues(alpha: 0.25)
              : AppColors.glassTint,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.accentA : AppColors.glassStroke,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.accentB : AppColors.textLo,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// Resize tool panel body: resolution presets + a free scale slider.
class ResizeChips extends StatelessWidget {
  const ResizeChips({
    super.key,
    required this.sourceWidth,
    required this.targetWidth,
    required this.showFitHint,
    required this.onSetZoomToActualSize,
    required this.onChanged,
    this.splineAvailable = false,
    this.enhanceSpline = false,
    this.onSplineChanged,
    this.enhancementAvailable = false,
    this.enhanceVideo = false,
    this.enhancementBaked = false,
    this.useCpu = false,
    this.showCpuOverride = false,
    this.outputHeight,
    this.outputWidth,
    this.maxEnhanceWidth,
    this.onEnhanceChanged,
    this.onUseCpuChanged,
    this.enhancementNeedsTrim = false,
  });
  final int sourceWidth;
  final int? targetWidth;
  final bool showFitHint;
  final VoidCallback onSetZoomToActualSize;
  final void Function(int?) onChanged;
  final bool splineAvailable;
  final bool enhanceSpline;
  final ValueChanged<bool>? onSplineChanged;
  final bool enhancementAvailable;
  final bool enhanceVideo;
  final bool enhancementBaked;
  final bool useCpu;
  final bool showCpuOverride;
  final int? outputHeight;
  final int? outputWidth;
  final int? maxEnhanceWidth;
  final ValueChanged<bool>? onEnhanceChanged;
  final ValueChanged<bool>? onUseCpuChanged;
  final bool enhancementNeedsTrim;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final presets = <(String, int?)>[
      (
        enhanceVideo ? l10n.studioEnhanceOriginalSize : l10n.commonOriginal,
        null,
      ),
      if (!enhanceVideo) ...[
        ('1080p', 1920),
        ('720p', 1280),
        ('480p', 854),
        ('320p', 480),
      ],
    ];
    final resultW =
        (enhanceVideo ? outputWidth : targetWidth) ??
        (sourceWidth > 0 ? sourceWidth : null);
    final pct = (resultW != null && sourceWidth > 0)
        ? (resultW / sourceWidth * 100).round()
        : 100;
    final maxWidth = maxEnhanceWidth ?? sourceWidth;
    final minWidth = ((sourceWidth / 20).round() * 2).clamp(
      2,
      maxWidth < 2 ? 2 : maxWidth,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (splineAvailable)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(l10n.studioEnhanceVideo),
            value: enhanceSpline,
            onChanged: onSplineChanged,
          ),
        if (enhancementAvailable || enhanceVideo)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(l10n.studioEnhanceVideoAi),
            value: enhanceVideo,
            onChanged: enhancementBaked ? null : onEnhanceChanged,
          ),
        if (enhancementAvailable || enhanceVideo || enhancementBaked) ...[
          if (enhancementBaked)
            Text(
              l10n.studioEnhanceApplied,
              style: const TextStyle(color: AppColors.textLo, fontSize: 12),
            ),
          if (enhancementAvailable && showCpuOverride)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.studioEnhanceUseCpu),
              value: useCpu,
              onChanged: onUseCpuChanged,
            ),
          if (enhanceVideo && enhancementAvailable) ...[
            Text(
              enhancementNeedsTrim
                  ? l10n.studioEnhanceTrimLimit
                  : l10n.studioEnhanceHint,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
            if (resultW != null && outputHeight != null)
              Text(
                l10n.studioEnhanceOutputSize(
                  outputWidth ?? resultW,
                  outputHeight!,
                ),
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
          ],
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: presets.map((p) {
            final selected = p.$2 == targetWidth;
            final disabled =
                p.$2 != null && sourceWidth > 0 && p.$2! >= sourceWidth;
            return ChoiceChip(
              label: Text(p.$1),
              selected: selected,
              onSelected: disabled ? null : (_) => onChanged(p.$2),
              selectedColor: AppColors.accentA.withValues(alpha: 0.3),
              backgroundColor: AppColors.glassTint,
              labelStyle: TextStyle(
                color: disabled
                    ? AppColors.textLo.withValues(alpha: 0.4)
                    : selected
                    ? AppColors.accentB
                    : AppColors.textHi,
                fontSize: 13,
              ),
              side: BorderSide(
                color: selected ? AppColors.accentA : AppColors.glassStroke,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            );
          }).toList(),
        ),
        if (showFitHint &&
            sourceWidth > 0 &&
            targetWidth != null &&
            targetWidth != sourceWidth) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.studioResizeFitHint,
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
              InkWell(
                onTap: onSetZoomToActualSize,
                child: Text(
                  l10n.studioSetZoomToActualSize,
                  style: const TextStyle(
                    color: AppColors.accentB,
                    fontSize: 12,
                    decoration: TextDecoration.underline,
                    decorationColor: AppColors.accentB,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (sourceWidth > 0 && (!enhanceVideo || maxWidth > minWidth)) ...[
          const SizedBox(height: 16),
          OptionSlider(
            label: l10n.studioScaleLabel,
            value: enhanceVideo
                ? (resultW ?? sourceWidth).toDouble()
                : pct.toDouble(),
            min: enhanceVideo ? minWidth.toDouble() : 10,
            max: enhanceVideo ? maxWidth.toDouble() : 200,
            divisions: enhanceVideo
                ? ((maxWidth - minWidth) ~/ 2).clamp(1, 1920)
                : 38,
            displayValue: resultW != null ? '$pct% · ${resultW}px' : '$pct%',
            onChanged: (v) {
              if (enhanceVideo) {
                final width = v.round();
                onChanged(width == sourceWidth ? null : width);
                return;
              }
              final p = v.round();
              onChanged(p == 100 ? null : (sourceWidth * p / 100).round());
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.studioScaleSmaller,
                style: const TextStyle(color: AppColors.textLo, fontSize: 11),
              ),
              Text(
                l10n.studioScaleLarger,
                style: const TextStyle(color: AppColors.textLo, fontSize: 11),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
