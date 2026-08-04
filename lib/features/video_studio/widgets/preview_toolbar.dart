import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';

// ── Zoom control (preview magnifier) ─────────────────────────────────────────

// label, video-px scale. null scale = Fit to window.
const kZoomPresets = <(String, double?)>[
  ('25%', 0.25),
  ('50%', 0.5),
  ('75%', 0.75),
  ('100%', 1.0),
  ('125%', 1.25),
  ('150%', 1.5),
  ('200%', 2.0),
  ('250%', 2.5),
  ('300%', 3.0),
  ('Fit', null),
];

class ZoomControl extends StatelessWidget {
  const ZoomControl({super.key, required this.zoom, required this.onChanged});
  final double? zoom;
  final void Function(double?) onChanged;

  String _label(AppLocalizations l10n) {
    if (zoom == null) return l10n.studioZoomFit;
    for (final p in kZoomPresets) {
      if (p.$2 == zoom) return p.$1;
    }
    return '${(zoom! * 100).round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<int>(
      tooltip: l10n.studioZoomTooltip,
      position: PopupMenuPosition.under,
      color: AppColors.bg1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.glassStroke),
      ),
      onSelected: (i) => onChanged(kZoomPresets[i].$2),
      itemBuilder: (context) => [
        for (var i = 0; i < kZoomPresets.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 40,
            child: Row(
              children: [
                Icon(
                  Icons.check_rounded,
                  size: 15,
                  color: kZoomPresets[i].$2 == zoom
                      ? AppColors.accentB
                      : Colors.transparent,
                ),
                const SizedBox(width: 8),
                Text(
                  kZoomPresets[i].$1 == 'Fit'
                      ? l10n.studioZoomFitToWindow
                      : kZoomPresets[i].$1,
                  style: TextStyle(
                    color: kZoomPresets[i].$2 == zoom
                        ? AppColors.accentB
                        : AppColors.textHi,
                    fontSize: 13,
                    fontWeight: kZoomPresets[i].$2 == zoom
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: GlassContainer(
        borderRadius: 10,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.zoom_in_rounded,
              size: 15,
              color: AppColors.accentB,
            ),
            const SizedBox(width: 5),
            Text(
              _label(l10n),
              style: const TextStyle(
                color: AppColors.textHi,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(
              Icons.arrow_drop_down_rounded,
              size: 18,
              color: AppColors.textLo,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Compare (before/after) button ────────────────────────────────────────────
// Hold to peek the original input file; release to return to the live edit.

class CompareButton extends StatelessWidget {
  const CompareButton({super.key, required this.active, required this.onHoldChanged});
  final bool active;
  final ValueChanged<bool> onHoldChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return GestureDetector(
      onTapDown: (_) => onHoldChanged(true),
      onTapUp: (_) => onHoldChanged(false),
      onTapCancel: () => onHoldChanged(false),
      child: GlassContainer(
        borderRadius: 10,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_rounded,
              size: 15,
              color: active ? AppColors.accentB : AppColors.textHi,
            ),
            const SizedBox(width: 5),
            Text(
              active ? l10n.commonOriginal : l10n.studioCompareLabel,
              style: TextStyle(
                color: active ? AppColors.accentB : AppColors.textHi,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
