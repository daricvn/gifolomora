import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../_shared/widgets/gif_optimize_presets.dart';
import '../../_shared/widgets/local_palettes_toggle.dart';
import '../../_shared/widgets/option_slider.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import '../view/studio_format.dart';
import 'studio_buttons.dart';
import 'studio_chips.dart';

// ── GIF panel (video stage only): fps + size-cap warning + Make GIF action ──

class GifPanel extends StatelessWidget {
  const GifPanel({
    super.key,
    required this.state,
    required this.ctrl,
    required this.toast,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final void Function(String) toast;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final maxFps = state.maxGifFps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OptionSlider(
          label: l10n.studioFrameRateLabel,
          value: state.fps.toDouble().clamp(2, maxFps.toDouble()),
          min: 2,
          max: maxFps.toDouble(),
          divisions: maxFps > 2 ? maxFps - 2 : 1,
          displayValue: '${state.fps.clamp(2, maxFps)} fps',
          onChanged: (v) => ctrl.setFps(v.round()),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.studioCappedFpsHint(maxFps),
          style: const TextStyle(color: AppColors.textLo, fontSize: 11),
        ),
        if (state.gifWidthCapped) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.amber,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.studioGifCappedWidthHint(state.maxGifWidth),
                  style: const TextStyle(color: AppColors.textLo, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
        if (showForceOriginalGifWidth(state)) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.studioIgnoreGifSizeLimit,
                  style: const TextStyle(color: AppColors.textHi, fontSize: 14),
                ),
              ),
              Switch(
                value: state.forceOriginalGifWidth,
                onChanged: state.effectiveOutputMs < 25000
                    ? ctrl.setForceOriginalGifWidth
                    : null,
                activeThumbColor: AppColors.accentB,
              ),
            ],
          ),
          if (state.forceOriginalGifWidthActive)
            Text(
              l10n.studioFullSizeSlowWarning,
              style: const TextStyle(color: AppColors.textLo, fontSize: 11),
            ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: StudioMakeActionButton(
            icon: Icons.auto_awesome_rounded,
            label: l10n.studioMakeGifButton,
            onTap: () async {
              if (state.effectiveOutputMs > 40000) {
                final proceed = await GlassConfirmDialog.show(
                  context,
                  title: l10n.studioVideoTooLongTitle,
                  message: l10n.studioGifLimitMessage,
                  confirmLabel: l10n.studioUseFirst40s,
                );
                if (proceed != true) return;
              }
              final ok = await ctrl.makeGif();
              if (!ok) toast(l10n.studioCouldNotCreateGif);
            },
          ),
        ),
      ],
    );
  }
}

// ── WebM panel (GIF stage only): convert to WebM + switch to video editing ──

class WebmPanel extends StatelessWidget {
  const WebmPanel({
    super.key,
    required this.state,
    required this.ctrl,
    required this.toast,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final void Function(String) toast;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.studioWebmConvertHint,
          style: const TextStyle(color: AppColors.textLo, fontSize: 12),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: StudioMakeActionButton(
            icon: Icons.movie_creation_rounded,
            label: l10n.studioConvertToWebmButton,
            onTap: () async {
              final ok = await ctrl.makeWebm();
              if (!ok) toast(l10n.studioCouldNotConvertWebm);
            },
          ),
        ),
      ],
    );
  }
}

// ── Optimize panel ────────────────────────────────────────────────────────────

class OptimizePanel extends StatelessWidget {
  const OptimizePanel({super.key, required this.state, required this.ctrl});
  final VideoStudioState state;
  final VideoStudioController ctrl;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Switch(
              value: state.doOptimize,
              onChanged: ctrl.setDoOptimize,
              activeThumbColor: AppColors.accentB,
            ),
            const SizedBox(width: 8),
            Text(
              l10n.imagesOptimizeToggleLabel,
              style: const TextStyle(color: AppColors.textHi, fontSize: 14),
            ),
          ],
        ),
        if (state.doOptimize) ...[
          const SizedBox(height: 10),
          GifOptimizePresets(
            colors: state.optimizeColors,
            lossy: state.optimizeLossy,
            frameDrop: state.optimizeFrameDrop,
            localPalettes: state.optimizeLocalPalettes,
            onSelected: ctrl.applyOptimizePreset,
          ),
          const SizedBox(height: 14),
          OptionSlider(
            label: l10n.optimizeColorsLabel,
            value: state.optimizeColors.toDouble(),
            min: 16,
            max: 254,
            divisions: 29,
            displayValue: '${state.optimizeColors}',
            onChanged: (v) => ctrl.setOptimizeColors(v.round()),
          ),
          const SizedBox(height: 8),
          OptionSlider(
            label: l10n.optimizeLossyLabel,
            value: state.optimizeLossy.toDouble(),
            min: 0,
            max: 80,
            divisions: 16,
            displayValue: state.optimizeLossy == 0
                ? l10n.commonOff
                : '${state.optimizeLossy}',
            onChanged: (v) => ctrl.setOptimizeLossy(v.round()),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.optimizeRemoveFrames,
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
            children:
                [
                  (l10n.optimizeKeepAll, 0),
                  (l10n.optimizeFrameDropQuarter, 4),
                  (l10n.optimizeFrameDropThird, 3),
                  (l10n.optimizeFrameDropHalf, 2),
                ].map((p) {
                  final selected = p.$2 == state.optimizeFrameDrop;
                  return ChoiceChip(
                    label: Text(p.$1),
                    selected: selected,
                    onSelected: (_) => ctrl.setOptimizeFrameDrop(p.$2),
                    selectedColor: AppColors.accentA.withValues(alpha: 0.3),
                    backgroundColor: AppColors.glassTint,
                    labelStyle: TextStyle(
                      color: selected ? AppColors.accentB : AppColors.textHi,
                      fontSize: 13,
                    ),
                    side: BorderSide(
                      color: selected
                          ? AppColors.accentA
                          : AppColors.glassStroke,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  );
                }).toList(),
          ),
          const SizedBox(height: 14),
          LocalPalettesToggle(
            value: state.optimizeLocalPalettes,
            onChanged: ctrl.setOptimizeLocalPalettes,
          ),
        ],
      ],
    );
  }
}

// ── Properties panel (video: volume · smooth loop; gif: fps · loop count · boomerang · smooth loop) ──────

class PropertiesPanel extends StatelessWidget {
  const PropertiesPanel({super.key, required this.state, required this.ctrl});
  final VideoStudioState state;
  final VideoStudioController ctrl;

  static const _loops = <(String, int)>[
    ('∞', 0),
    ('1', 1),
    ('2', 2),
    ('3', 3),
    ('5', 5),
    ('10', 10),
  ];

  // Shared by both stages: switch + status text + conditional crossfade
  // slider. [noun] fills the "___ longer than 3s only." gate message.
  List<Widget> _smoothLoopControls(AppLocalizations l10n, String noun) => [
    Row(
      children: [
        Switch(
          value: state.smoothLoop,
          onChanged: state.canSmoothLoop ? ctrl.setSmoothLoop : null,
          activeThumbColor: AppColors.accentB,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            l10n.studioSmoothLoopLabel(state.smoothLoopCrossfadeMs),
            style: const TextStyle(color: AppColors.textHi, fontSize: 14),
          ),
        ),
      ],
    ),
    const SizedBox(height: 6),
    Text(
      !state.canSmoothLoop
          ? l10n.studioLoopMinLengthHint(noun)
          : (state.smoothLoop && !state.smoothLoopValid
                ? l10n.studioCrossfadeTooShort
                : l10n.studioLoopsSeamlessly),
      style: const TextStyle(color: AppColors.textLo, fontSize: 11),
    ),
    if (state.smoothLoop) ...[
      const SizedBox(height: 8),
      OptionSlider(
        label: l10n.studioCrossfadeDurationLabel,
        value: state.smoothLoopCrossfadeMs.toDouble(),
        min: 500,
        max: 1000,
        divisions: 5,
        displayValue: '${state.smoothLoopCrossfadeMs}ms',
        onChanged: (v) => ctrl.setSmoothLoopCrossfadeMs(v.round()),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Video: volume + smooth loop (no fps/loopCount/boomerang — GIF concepts).
    if (!state.isGif) {
      final pct = (state.volume * 100).round();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OptionSlider(
            label: l10n.studioVolumeLabel,
            value: (state.volume * 100).clamp(0, 200),
            min: 0,
            max: 200,
            divisions: 40,
            displayValue: state.hasAudio ? '$pct%' : l10n.studioNoAudioCaption,
            onChanged: state.hasAudio ? (v) => ctrl.setVolume(v / 100) : (_) {},
          ),
          const SizedBox(height: 4),
          Text(
            state.hasAudio
                ? l10n.studioVolumeHint
                : l10n.studioNoAudioTrackHint,
            style: const TextStyle(color: AppColors.textLo, fontSize: 11),
          ),
          const SizedBox(height: 14),
          ..._smoothLoopControls(l10n, l10n.studioNounClips),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OptionSlider(
          label: l10n.studioFrameRateLabel,
          value: state.fps.toDouble().clamp(5, 30),
          min: 5,
          max: 30,
          divisions: 25,
          displayValue: '${state.fps} fps',
          onChanged: (v) => ctrl.setFps(v.round()),
        ),
        const SizedBox(height: 4),
        Text(
          state.isGif ? l10n.studioFpsLowerHint : l10n.studioFpsHigherHint,
          style: const TextStyle(color: AppColors.textLo, fontSize: 11),
        ),
        const SizedBox(height: 14),
        Text(
          l10n.studioLoopsLabel,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final opt in _loops)
              SmallChip(
                label: opt.$1,
                selected: state.loopCount == opt.$2,
                onTap: () => ctrl.setLoopCount(opt.$2),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          state.loopCount == 0
              ? l10n.studioPlaysForever
              : l10n.studioPlaysThenRepeats(state.loopCount),
          style: const TextStyle(color: AppColors.textLo, fontSize: 11),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Switch(
              value: state.boomerang,
              onChanged: state.smoothLoop ? null : ctrl.setBoomerang,
              activeThumbColor: AppColors.accentB,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.studioBoomerangLabel,
                style: const TextStyle(color: AppColors.textHi, fontSize: 14),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ..._smoothLoopControls(l10n, l10n.studioNounGifs),
      ],
    );
  }
}
