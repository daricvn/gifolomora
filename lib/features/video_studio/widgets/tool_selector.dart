import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../core/theme/ui_text_scaler.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import 'studio_buttons.dart';

/// The row of tool tiles (Crop/Resize/Speed/Trim/Cut/Text/Optimize/
/// Properties/GIF/WebM) above the active tool's panel.
class ToolSelector extends StatelessWidget {
  const ToolSelector({super.key, required this.state, required this.onSelect});
  final VideoStudioState state;
  final void Function(StudioTool?) onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final active = state.activeTool;
    final isGif = state.isGif;
    // (tool, icon, label)
    final tools = [
      (StudioTool.crop, Icons.crop_rounded, l10n.toolCropLabel),
      (
        StudioTool.rotate,
        Icons.rotate_90_degrees_ccw_rounded,
        l10n.studioToolRotate,
      ),
      (
        StudioTool.resize,
        Icons.photo_size_select_large_rounded,
        l10n.toolResizeLabel,
      ),
      (StudioTool.speed, Icons.speed_rounded, l10n.commonSpeed),
      (StudioTool.trim, Icons.straighten_rounded, l10n.studioToolTrim),
      if (!isGif) (StudioTool.cut, Icons.cut_rounded, l10n.studioToolCut),
      (StudioTool.text, Icons.title_rounded, l10n.studioToolText),
      if (isGif)
        (StudioTool.optimize, Icons.tune_rounded, l10n.studioToolOptimize),
      (
        StudioTool.properties,
        Icons.settings_suggest_rounded,
        l10n.studioToolProps,
      ),
      if (!isGif) (StudioTool.gif, Icons.gif_box_rounded, 'GIF'),
      if (isGif) (StudioTool.webm, Icons.movie_creation_rounded, 'WebM'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = LargeUiTextScaler.layoutOf(context).scale(11) / 11;
        final tileWidth = math
            .max(
              54.0 * textScale,
              (constraints.maxWidth - 6 * (tools.length - 1)) / tools.length,
            )
            .clamp(0.0, constraints.maxWidth);
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in tools)
              SizedBox(
                width: tileWidth,
                child: (t.$1 == StudioTool.gif || t.$1 == StudioTool.webm)
                    ? _AccentToolButton(
                        icon: t.$2,
                        label: t.$3,
                        selected: active == t.$1,
                        edited: state.isToolEdited(t.$1),
                        onTap: () => onSelect(active == t.$1 ? null : t.$1),
                      )
                    : _ToolButton(
                        icon: t.$2,
                        label: t.$3,
                        selected: active == t.$1,
                        edited: state.isToolEdited(t.$1),
                        onTap: () => onSelect(active == t.$1 ? null : t.$1),
                      ),
              ),
          ],
        );
      },
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.selected,
    this.edited = false,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final bool edited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = selected ? Colors.white : AppColors.textHi;
    final btn = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        gradient: selected ? AppGradients.primaryButton : null,
        color: selected ? null : AppColors.glassTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? Colors.transparent : AppColors.glassStroke,
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18, color: effectiveColor),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              color: effectiveColor,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: !edited
          ? btn
          : Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                btn,
                Positioned(
                  top: -2,
                  right: -2,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: selected ? Colors.white : AppColors.accentC,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.bg1, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// Standout variant of [_ToolButton] for the GIF tool: animated gradient
// border (unselected) or fill (selected) plus a soft glow, so the export
// entry point reads as the destination of the video stage.
// Accent tool button (GIF, WebM): animated gradient border/icon shared by
// both stage-switching tools so they read as one visual family.
class _AccentToolButton extends StatelessWidget {
  const _AccentToolButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.edited,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final bool edited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = GradientCycle(
      builder: (context, gradient) => Container(
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: gradient.colors.first.withValues(
                alpha: selected ? 0.55 : 0.35,
              ),
              blurRadius: selected ? 14 : 10,
            ),
          ],
        ),
        // Gradient border: outer gradient box, inset dark inner box. A plain
        // Border.all can't take a gradient.
        padding: const EdgeInsets.all(1.4),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8.6),
          decoration: BoxDecoration(
            color: selected ? Colors.transparent : AppColors.bg1,
            borderRadius: BorderRadius.circular(10.6),
          ),
          child: Column(
            children: [
              selected
                  ? Icon(icon, size: 18, color: Colors.white)
                  : ShaderMask(
                      shaderCallback: (r) => gradient.createShader(r),
                      child: Icon(icon, size: 18, color: Colors.white),
                    ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : AppColors.textHi,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: !edited
          ? btn
          : Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                btn,
                Positioned(
                  top: -2,
                  right: -2,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: selected ? Colors.white : AppColors.accentC,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.bg1, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
