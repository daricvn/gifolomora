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
  });
  final int sourceWidth;
  final int? targetWidth;
  final bool showFitHint;
  final VoidCallback onSetZoomToActualSize;
  final void Function(int?) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final presets = <(String, int?)>[
      (l10n.commonOriginal, null),
      ('1080p', 1920),
      ('720p', 1280),
      ('480p', 854),
      ('320p', 480),
    ];
    final pct = (targetWidth != null && sourceWidth > 0)
        ? (targetWidth! / sourceWidth * 100).round()
        : 100;
    final sliderPct = pct.clamp(10, 200).toDouble();
    final resultW = targetWidth ?? (sourceWidth > 0 ? sourceWidth : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
        if (sourceWidth > 0) ...[
          const SizedBox(height: 16),
          OptionSlider(
            label: l10n.studioScaleLabel,
            value: sliderPct,
            min: 10,
            max: 200,
            divisions: 38,
            displayValue: resultW != null ? '$pct% · ${resultW}px' : '$pct%',
            onChanged: (v) {
              final p = v.round();
              if (p == 100) {
                onChanged(null);
              } else {
                onChanged((sourceWidth * p / 100).round());
              }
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
