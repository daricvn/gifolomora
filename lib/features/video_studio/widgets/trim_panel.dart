import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import 'studio_chips.dart';
import 'video_trim_slider.dart';

// ── Trim panel ────────────────────────────────────────────────────────────────

class TrimPanel extends StatelessWidget {
  const TrimPanel({
    super.key,
    required this.state,
    required this.ctrl,
    required this.positionMs,
    required this.onSeekPreview,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final int positionMs;
  final void Function(int ms) onSeekPreview;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final totalMs = state.sourceDurationMs;
    final endMs = state.effectiveTrimEndMs;
    final clipMs = (endMs - state.trimStartMs).clamp(
      0,
      totalMs > 0 ? totalMs : 1,
    );

    return Column(
      children: [
        if (totalMs > 0) ...[
          VideoTrimSlider(
            totalMs: totalMs,
            startMs: state.trimStartMs,
            endMs: endMs,
            positionMs: positionMs.clamp(0, totalMs),
            onStartChanged: ctrl.setTrimStart,
            onEndChanged: ctrl.setTrimEnd,
            onSeek: onSeekPreview,
          ),
          const SizedBox(height: 6),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TrimChip(
              icon: Icons.login_rounded,
              label: l10n.studioTrimInLabel,
              ms: state.trimStartMs,
            ),
            TrimChip(
              icon: Icons.straighten_rounded,
              label: l10n.studioTrimClipLabel,
              ms: clipMs,
              highlight: true,
            ),
            TrimChip(icon: Icons.logout_rounded, label: l10n.studioTrimOutLabel, ms: endMs),
            if (state.hasTrim)
              TextButton.icon(
                onPressed: ctrl.resetTrim,
                icon: const Icon(
                  Icons.restore_rounded,
                  size: 13,
                  color: AppColors.accentB,
                ),
                label: Text(
                  l10n.commonReset,
                  style: const TextStyle(color: AppColors.accentB, fontSize: 12),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const Icon(Icons.speed_rounded, size: 13, color: AppColors.textLo),
            const SizedBox(width: 4),
            Text(
              l10n.studioGifCappedFpsHint(state.maxGifFps),
              style: const TextStyle(color: AppColors.textLo, fontSize: 11),
            ),
          ],
        ),
      ],
    );
  }
}
