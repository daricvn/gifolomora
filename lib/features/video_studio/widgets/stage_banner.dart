import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';

/// Top-of-screen banner: video/GIF stage badge, dims + audio caption, and
/// the "change file" action.
class StageBanner extends StatelessWidget {
  const StageBanner({super.key, required this.state, this.onChangeVideo});
  final VideoStudioState state;
  final VoidCallback? onChangeVideo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final dims = state.sourceWidth > 0
        ? '${state.sourceWidth}×${state.sourceHeight}'
        : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              gradient: state.isGif ? null : AppGradients.primaryButton,
              color: state.isGif
                  ? AppColors.accentC.withValues(alpha: 0.25)
                  : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  state.isGif ? Icons.gif_box_rounded : Icons.movie_rounded,
                  color: Colors.white,
                  size: 15,
                ),
                const SizedBox(width: 6),
                Text(
                  state.isGif ? l10n.studioEditingGif : l10n.studioEditingVideo,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              [
                if (dims.isNotEmpty) dims,
                if (!state.isGif)
                  state.hasAudio ? l10n.studioAudioLabel : l10n.studioNoAudioLabel,
              ].join(' · '),
              style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onChangeVideo != null)
            TextButton.icon(
              onPressed: onChangeVideo,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(
                Icons.video_library_rounded,
                size: 15,
                color: AppColors.accentB,
              ),
              label: Text(
                l10n.studioChangeButton,
                style: const TextStyle(color: AppColors.accentB, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
