import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/app_localizations.dart';

enum GifOptimizePreset {
  quality(246, 0, 0),
  balanced(147, 35, 0),
  small(65, 60, 4);

  const GifOptimizePreset(this.colors, this.lossy, this.frameDrop);
  final int colors;
  final int lossy;
  final int frameDrop;
  bool get localPalettes => false;

  bool matches(int colors, int lossy, int frameDrop, bool localPalettes) =>
      this.colors == colors &&
      this.lossy == lossy &&
      this.frameDrop == frameDrop &&
      this.localPalettes == localPalettes;
}

class GifOptimizePresets extends StatelessWidget {
  const GifOptimizePresets({
    super.key,
    required this.colors,
    required this.lossy,
    required this.frameDrop,
    required this.localPalettes,
    required this.onSelected,
  });

  final int colors;
  final int lossy;
  final int frameDrop;
  final bool localPalettes;
  final ValueChanged<GifOptimizePreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final labels = [
      l10n.optimizePresetQuality,
      l10n.optimizePresetBalanced,
      l10n.optimizePresetSmall,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.optimizePresets,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in GifOptimizePreset.values)
              ChoiceChip(
                label: Text(labels[preset.index]),
                selected: preset.matches(
                  colors,
                  lossy,
                  frameDrop,
                  localPalettes,
                ),
                onSelected: (_) => onSelected(preset),
                selectedColor: AppColors.accentA.withValues(alpha: 0.3),
                backgroundColor: AppColors.glassTint,
                labelStyle: TextStyle(
                  color: preset.matches(colors, lossy, frameDrop, localPalettes)
                      ? AppColors.accentB
                      : AppColors.textHi,
                  fontSize: 13,
                ),
                side: BorderSide(
                  color: preset.matches(colors, lossy, frameDrop, localPalettes)
                      ? AppColors.accentA
                      : AppColors.glassStroke,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
