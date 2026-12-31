import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;

import '../../../core/services/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/services/upscale/video_enhancement_eligibility.dart';
import '../../_shared/widgets/option_slider.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import '../controller/windows_video_enhancement_job.dart';
import '../view/studio_format.dart';
import 'action_bar.dart';
import 'cut_panel.dart';
import 'error_card.dart';
import 'processing_overlay.dart';
import 'studio_chips.dart';
import 'studio_panels.dart';
import 'studio_text_panel.dart';
import 'tool_selector.dart';
import 'trim_panel.dart';

// ── Control dock: tool selector + active panel + actions ─────────────────────

class ControlDock extends StatelessWidget {
  const ControlDock({
    super.key,
    required this.state,
    required this.ctrl,
    required this.previewZoom,
    required this.toast,
    required this.positionMs,
    required this.onSeekPreview,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final ValueNotifier<double?> previewZoom;
  final void Function(String) toast;
  final ValueListenable<int> positionMs;
  final void Function(int ms) onSeekPreview;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final enhancement = switch (state.progress) {
      final VideoEnhancementProgress value => value,
      _ => null,
    };
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final processing = state.isProcessing;
    final previewAudio = state.enhancementAudioStream;
    // Glassy overlay (GlassAppBar-style blur): the dock floats over the
    // preview pane, so an oversized video's bottom edge stays visible,
    // blurred, behind it.
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.bg1.withValues(alpha: 0.55),
            border: const Border(
              top: BorderSide(color: AppColors.glassStroke, width: 0.5),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ExcludeFocus(
                excluding: processing,
                child: ExcludeSemantics(
                  excluding: processing,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottomInset),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ToolSelector(
                          state: state,
                          onSelect: ctrl.setActiveTool,
                        ),
                        if (!processing) ...[
                          const SizedBox(height: 12),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOut,
                            alignment: Alignment.topCenter,
                            child: _ToolPanel(
                              state: state,
                              ctrl: ctrl,
                              previewZoom: previewZoom,
                              positionMs: positionMs,
                              onSeekPreview: onSeekPreview,
                              toast: toast,
                            ),
                          ),
                          if (state.enhanceVideo &&
                              previewAudio?.multiple == true &&
                              (previewAudio?.index ?? -1) >= 0)
                            Text(
                              l10n.studioEnhanceAudioStream(
                                previewAudio!.index!,
                              ),
                              style: const TextStyle(
                                color: AppColors.textLo,
                                fontSize: 12,
                              ),
                            ),
                          if (state.error != null) ...[
                            const SizedBox(height: 10),
                            ErrorCard(
                              message: [
                                switch (state.error!) {
                                  videoEnhancementUnavailableError =>
                                    l10n.studioEnhanceUnavailable,
                                  videoEnhancementInputError =>
                                    l10n.studioEnhanceInputLimit,
                                  videoEnhancementTimingError =>
                                    l10n.studioEnhanceTimingUnsupported,
                                  videoEnhancementContainerError =>
                                    l10n.studioEnhanceContainerUnsupported,
                                  videoEnhancementCodecError =>
                                    l10n.studioEnhanceCodecUnsupported,
                                  videoEnhancementPixelAspectError =>
                                    l10n.studioEnhancePixelAspectUnsupported,
                                  videoEnhancementFormatError =>
                                    l10n.studioEnhanceVideoFormatUnsupported,
                                  videoEnhancementTrackError =>
                                    l10n.studioEnhanceVideoTrackUnsupported,
                                  videoEnhancementReadError =>
                                    l10n.studioEnhanceReadFailed,
                                  videoEnhancementAudioError =>
                                    l10n.studioEnhanceAudio,
                                  videoEnhancementGpuRequiredError =>
                                    l10n.studioEnhanceGpuRequired,
                                  videoEnhancementStorageError =>
                                    l10n.studioEnhanceStorage,
                                  videoEnhancementFailedError =>
                                    l10n.studioEnhanceFailed,
                                  videoEnhancementDurationError =>
                                    l10n.studioEnhanceTrimLimit,
                                  final message => message,
                                },
                                ?state.errorDetail,
                              ].join('\n'),
                              onRetry: ctrl.canRetryExport
                                  ? ctrl.retryExport
                                  : null,
                            ),
                          ],
                        ],
                        const SizedBox(height: 12),
                        ActionBar(state: state, ctrl: ctrl, toast: toast),
                      ],
                    ),
                  ),
                ),
              ),
              if (processing) ...[
                const Positioned.fill(child: ColoredBox(color: Colors.black87)),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + bottomInset),
                  child: ProcessingOverlay(
                    label: switch (state.progress) {
                      VideoEnhancementProgress(
                        phase: VideoEnhancementPhase.preparing,
                      ) =>
                        l10n.studioEnhancePreparing,
                      VideoEnhancementProgress(
                        phase: VideoEnhancementPhase.cpu,
                      ) =>
                        l10n.studioEnhanceCpu,
                      VideoEnhancementProgress(
                        phase: VideoEnhancementPhase.gpu,
                      ) =>
                        l10n.studioEnhanceGpu,
                      VideoEnhancementProgress(
                        phase: VideoEnhancementPhase.audio,
                      ) =>
                        l10n.studioEnhanceReencodingAudio,
                      _ =>
                        state.isGif
                            ? l10n.studioRenderingGif
                            : l10n.studioEncoding,
                    },
                    details: [
                      if (enhancement?.outputSize case final size?)
                        l10n.studioEnhanceOutputSize(size.width, size.height),
                      if (enhancement?.audioStreamIndex case final index?)
                        l10n.studioEnhanceAudioStream(index),
                      if (enhancement?.sdr == true) l10n.studioEnhanceSdr,
                    ],
                    progress: state.progress?.fraction,
                    onCancel: ctrl.cancel,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// Reports the child's laid-out size (post-frame) so the preview pane can
// subtract the dock height when computing Fit.
class SizeReporter extends SingleChildRenderObjectWidget {
  const SizeReporter({super.key, required this.onSize, required Widget child})
    : super(child: child);
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderSizeReporter(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSizeReporter renderObject,
  ) => renderObject.onSize = onSize;
}

class RenderSizeReporter extends RenderProxyBox {
  RenderSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (_last != size) {
      _last = size;
      final s = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}

class _ToolPanel extends StatelessWidget {
  const _ToolPanel({
    required this.state,
    required this.ctrl,
    required this.previewZoom,
    required this.positionMs,
    required this.onSeekPreview,
    required this.toast,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final ValueNotifier<double?> previewZoom;
  final ValueListenable<int> positionMs;
  final void Function(int ms) onSeekPreview;
  final void Function(String) toast;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: _panel(context),
    );
  }

  Widget _panel(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    switch (state.activeTool) {
      case StudioTool.crop:
        return Row(
          key: const ValueKey('crop'),
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                l10n.studioCropDragHint,
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
            ),
            if (!state.isCropFull)
              TextButton.icon(
                onPressed: ctrl.resetCrop,
                icon: const Icon(
                  Icons.crop_free_rounded,
                  size: 14,
                  color: AppColors.accentB,
                ),
                label: Text(
                  l10n.commonReset,
                  style: const TextStyle(
                    color: AppColors.accentB,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        );
      case StudioTool.resize:
        return ValueListenableBuilder<double?>(
          key: const ValueKey('resize'),
          valueListenable: previewZoom,
          builder: (context, zoom, _) => Consumer(
            builder: (context, ref, _) {
              final runnerAvailable = ref.watch(
                videoEnhancementAvailableProvider,
              );
              final tier = ref.watch(
                videoEnhancementTierProvider(state.useCpuForVideoEnhancement),
              );
              final settings = ref.watch(appSettingsProvider).valueOrNull;
              final available = runnerAvailable && state.supportsEnhancement;
              return ResizeChips(
                sourceWidth: state.rotatedCropWidth ?? state.sourceWidth,
                targetWidth: state.targetWidth,
                showFitHint: zoom == null,
                onSetZoomToActualSize: () => previewZoom.value = 1.0,
                onChanged: ctrl.setResize,
                splineAvailable:
                    !state.isGif && ref.watch(videoSplineAvailableProvider),
                enhanceSpline: state.enhanceSpline,
                onSplineChanged: ctrl.setEnhanceSpline,
                enhancementAvailable: available,
                enhanceVideo: !state.isGif && state.enhanceVideo,
                enhancementBaked: !state.isGif && state.enhancementBaked,
                useCpu: state.useCpuForVideoEnhancement,
                showCpuOverride:
                    available &&
                    settings?.softwareVideoPreview == false &&
                    (tier == VideoEnhancementTier.gpu ||
                        state.useCpuForVideoEnhancement) &&
                    !state.enhancementBaked,
                outputWidth: state.enhancedVideoTargetWidth,
                maxEnhanceWidth: state.enhancementMaxWidth,
                outputHeight: state.enhancedVideoTargetHeight,
                enhancementNeedsTrim: state.enhancementNeedsTrim,
                onEnhanceChanged: ctrl.setEnhanceVideo,
                onUseCpuChanged: ctrl.setUseCpuForVideoEnhancement,
              );
            },
          ),
        );
      case StudioTool.rotate:
        return _RotatePanel(
          key: const ValueKey('rotate'),
          state: state,
          ctrl: ctrl,
        );
      case StudioTool.speed:
        return Column(
          key: const ValueKey('speed'),
          children: [
            OptionSlider(
              label: l10n.studioPlaybackSpeedLabel,
              value: state.speedFactor,
              min: 0.25,
              max: 4.0,
              divisions: 75,
              displayValue: _speedLabel(l10n, state.speedFactor),
              onChanged: (v) => ctrl.setSpeed(snapSpeed(v)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  l10n.effectsSpeedSlower,
                  style: const TextStyle(color: AppColors.textLo, fontSize: 11),
                ),
                Text(
                  l10n.effectsSpeedFaster,
                  style: const TextStyle(color: AppColors.textLo, fontSize: 11),
                ),
              ],
            ),
          ],
        );
      case StudioTool.trim:
        return ValueListenableBuilder<int>(
          key: const ValueKey('trim'),
          valueListenable: positionMs,
          builder: (_, pos, _) => TrimPanel(
            state: state,
            ctrl: ctrl,
            positionMs: pos,
            onSeekPreview: onSeekPreview,
          ),
        );
      case StudioTool.cut:
        return ValueListenableBuilder<int>(
          key: const ValueKey('cut'),
          valueListenable: positionMs,
          builder: (_, pos, _) => CutPanel(
            state: state,
            ctrl: ctrl,
            positionMs: pos,
            onSeekPreview: onSeekPreview,
            toast: toast,
          ),
        );
      case StudioTool.text:
        return StudioTextPanel(
          key: const ValueKey('text'),
          state: state,
          ctrl: ctrl,
        );
      case StudioTool.optimize:
        return OptimizePanel(
          key: const ValueKey('optimize'),
          state: state,
          ctrl: ctrl,
        );
      case StudioTool.properties:
        return PropertiesPanel(
          key: const ValueKey('properties'),
          state: state,
          ctrl: ctrl,
        );
      case StudioTool.gif:
        return GifPanel(
          key: const ValueKey('gif'),
          state: state,
          ctrl: ctrl,
          toast: toast,
        );
      case StudioTool.webm:
        return WebmPanel(
          key: const ValueKey('webm'),
          state: state,
          ctrl: ctrl,
          toast: toast,
        );
      case null:
        return const SizedBox(width: double.infinity, key: ValueKey('none'));
    }
  }

  String _speedLabel(AppLocalizations l10n, double v) {
    if ((v - 1.0).abs() < 0.01) return l10n.effectsSpeedLabelOriginal;
    if (v < 1.0) {
      return l10n.effectsSpeedLabelSlower(v.toStringAsFixed(2));
    }
    return l10n.effectsSpeedLabelFaster(v.toStringAsFixed(2));
  }
}

class _RotatePanel extends StatelessWidget {
  const _RotatePanel({super.key, required this.state, required this.ctrl});
  final VideoStudioState state;
  final VideoStudioController ctrl;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final degrees = state.rotationQuarterTurns * 90;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Tooltip(
          message: l10n.studioRotateLeft,
          child: IconButton.filledTonal(
            onPressed: ctrl.rotateLeft,
            icon: const Icon(Icons.rotate_left_rounded),
          ),
        ),
        Text(
          l10n.studioRotateQuarterTurns(degrees),
          style: const TextStyle(color: AppColors.textHi, fontSize: 13),
        ),
        Tooltip(
          message: l10n.studioRotateRight,
          child: IconButton.filledTonal(
            onPressed: ctrl.rotateRight,
            icon: const Icon(Icons.rotate_right_rounded),
          ),
        ),
        TextButton.icon(
          onPressed: state.rotationQuarterTurns == 0
              ? null
              : ctrl.resetRotation,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: Text(l10n.commonReset),
        ),
      ],
    );
  }
}
