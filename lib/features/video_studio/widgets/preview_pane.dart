import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/providers.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../_shared/widgets/video_preview.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import '../view/studio_format.dart';
import 'preview_toolbar.dart';
import 'studio_chip.dart';
import 'studio_text_layer.dart';
import 'video_controls_overlay.dart';

/// The video/GIF preview canvas: fit/zoom scaling, pinch/scroll zoom, pan
/// when zoomed past the pane, crop/text overlays, cut/position chips, the
/// YouTube-style scrubber, and the compare/zoom toolbar. Sits above the
/// glass control dock in the studio's body Stack.
class PreviewPane extends ConsumerStatefulWidget {
  const PreviewPane({
    super.key,
    required this.state,
    required this.ctrl,
    required this.dockHeight,
    required this.previewZoom,
    required this.positionMs,
    required this.controlsVisible,
    required this.previewCtrl,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final ValueListenable<double> dockHeight;
  final ValueNotifier<double?> previewZoom;
  final ValueNotifier<int> positionMs;
  final ValueNotifier<bool> controlsVisible;
  final VideoPreviewController previewCtrl;

  @override
  ConsumerState<PreviewPane> createState() => _PreviewPaneState();
}

class _PreviewPaneState extends ConsumerState<PreviewPane> {
  static const _initialZoomInset = 8.0;

  // Preview zoom: null = Fit to window; otherwise a video-px scale.
  double? _zoom;
  bool _zoomInitialized = false;
  bool _dockLaidOut = false;
  // Hold-to-peek: true while the compare button is pressed.
  bool _comparing = false;
  // Pan offset for the preview when zoomed past the pane. Owned so it can be
  // reset to identity when the frame shrinks back to fit (else stale pan keeps
  // the preview pushed off-screen and truncated).
  final TransformationController _transform = TransformationController();
  // Ctrl+scroll (desktop) / pinch (touch) zoom over the preview. Pointer
  // tracking is raw (Listener), not a GestureDetector, so it never enters the
  // gesture arena and can't steal the drag from InteractiveViewer's own pan
  // recognizer — single-finger moves fall straight through untouched.
  final Map<int, Offset> _zoomPointers = {};
  double? _pinchStartDistance;
  double? _pinchStartZoom;

  @override
  void initState() {
    super.initState();
    widget.previewZoom.addListener(_syncZoom);
    // The dock reports its height after layout. Choose the initial zoom on
    // the next build, with that height available.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _dockLaidOut = true);
    });
  }

  void _syncZoom() {
    if (_zoom != widget.previewZoom.value) {
      _setZoom(widget.previewZoom.value);
    }
  }

  void _setZoom(double? zoom) {
    setState(() {
      _zoom = zoom;
      _zoomInitialized = true;
    });
    widget.previewZoom.value = zoom;
  }

  @override
  void dispose() {
    widget.previewZoom.removeListener(_syncZoom);
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = widget.state;
    final ctrl = widget.ctrl;
    return ValueListenableBuilder<double>(
      valueListenable: widget.dockHeight,
      builder: (context, dockH, _) => LayoutBuilder(
        builder: (context, constraints) {
          final originalFile = state.originalFile ?? state.inputFile;
          final canCompare = !state.isProcessing &&
              originalFile != null &&
              state.hasComparableEdit;
          if (_comparing && !canCompare) {
            _comparing = false;
          }
          final cropActive =
              !state.isProcessing && state.activeTool == StudioTool.crop;
          final srcW = state.sourceWidth;
          final srcH = state.sourceHeight;
          final quarterTurns = _comparing ? 0 : state.rotationQuarterTurns;
          final originalInfo = state.originalMediaInfo;
          final mediaW = _comparing
              ? (originalInfo?.uprightWidth ?? 0)
              : srcW;
          final mediaH = _comparing
              ? (originalInfo?.uprightHeight ?? 0)
              : srcH;

          // At 100% the crop selection uses the requested output width.
          // Keep the whole rotated canvas visible around that selection.
          final rotatedW = _comparing
              ? mediaW
              : (state.rotatedCanvasWidth ?? mediaW);
          final rotatedH = _comparing
              ? mediaH
              : (state.rotatedCanvasHeight ?? mediaH);
          double baseW = rotatedW.toDouble();
          double baseH = rotatedH.toDouble();
          final tw = state.targetWidth;
          final cropW = state.rotatedCropWidth ?? rotatedW;
          if (!_comparing && tw != null && cropW > 0) {
            baseW = rotatedW * tw / cropW;
            baseH = rotatedH * tw / cropW;
          }

          // Scale that fits the output frame inside the preview pane.
          // The pane extends under the glass dock, so Fit targets the
          // area above it — zoomed frames may slide beneath the blur.
          final visibleH = math.max(
            1.0,
            constraints.maxHeight - dockH,
          );
          final hasFrameSize = baseW > 0 && baseH > 0;
          double fitScale = 1.0;
          if (hasFrameSize) {
            fitScale = math.min(
              constraints.maxWidth / baseW,
              visibleH / baseH,
            );
            if (!_zoomInitialized && _dockLaidOut) {
              final fitsAtActualSize =
                  baseW + 2 * _initialZoomInset <= constraints.maxWidth &&
                  baseH + 2 * _initialZoomInset <= visibleH;
              _zoom = fitsAtActualSize ? 1.0 : null;
              _zoomInitialized = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) widget.previewZoom.value = _zoom;
              });
            }
          }

          // output-px -> logical-px scale for the rendered preview.
          final bool fitMode = _zoom == null;
          final double renderScale = fitMode ? fitScale : _zoom!;

          double renderW = constraints.maxWidth;
          double renderH = constraints.maxHeight;
          if (hasFrameSize) {
            renderW = baseW * renderScale;
            renderH = baseH * renderScale;
          }
          final unrotatedRenderW = quarterTurns.isOdd ? renderH : renderW;
          final unrotatedRenderH = quarterTurns.isOdd ? renderW : renderH;

          final textActive =
              !state.isProcessing && state.activeTool == StudioTool.text;

          final preview = SizedBox(
            width: renderW,
            height: renderH,
            child: GlassContainer(
              borderRadius: 20,
              padding: EdgeInsets.zero,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: RotatedBox(
                          quarterTurns: quarterTurns,
                          child: SizedBox(
                            width: unrotatedRenderW,
                            height: unrotatedRenderH,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                VideoPreview(
                                  // No key: didUpdateWidget already swaps `file`
                                  // (see video_preview.dart) without tearing down
                                  // the player. A path-based key here forced a full
                                  // dispose/recreate of the native player on every
                                  // compare-button press.
                                  file: _comparing
                                      ? originalFile!
                                      : state.sourceFile!,
                                  videoWidth: mediaW,
                                  videoHeight: mediaH,
                                  speedRate: _comparing
                                      ? 1.0
                                      : state.speedFactor,
                                  volume: _comparing ? 1.0 : state.volume,
                                  cropRect: _comparing
                                      ? null
                                      : (cropActive || !state.isCropFull)
                                      ? state.cropNormalized
                                      : null,
                                  interactive: !_comparing && cropActive,
                                  onCropChanged: ctrl.setCrop,
                                  controller: widget.previewCtrl,
                                  onPositionChanged: (ms) =>
                                      widget.positionMs.value = ms,
                                  trimStartMs: _comparing
                                      ? 0
                                      : state.trimStartMs,
                                  trimEndMs: _comparing
                                      ? 0
                                      : state.sourceDurationMs > 0
                                      ? state.effectiveTrimEndMs
                                      : 0,
                                  softwareRender:
                                      ref
                                          .watch(appSettingsProvider)
                                          .valueOrNull
                                          ?.softwareVideoPreview ??
                                      false,
                                ),
                                if (state.textItems.isNotEmpty && !_comparing)
                                  StudioTextLayer(
                                    state: state,
                                    ctrl: ctrl,
                                    renderW: unrotatedRenderW,
                                    renderH: unrotatedRenderH,
                                    srcW: srcW,
                                    srcH: srcH,
                                    cropInset:
                                        !_comparing &&
                                        (cropActive || !state.isCropFull),
                                    interactive: textActive,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_comparing)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: StudioChip(l10n.studioOriginalBadge),
                      ),
                    // Red tint + corner chip when playhead is inside a
                    // cut segment (hint only — marked for removal, not
                    // an error state). Only this leaf repaints per tick.
                    ValueListenableBuilder<int>(
                      valueListenable: widget.positionMs,
                      builder: (_, pos, _) {
                        final inCut =
                            !_comparing &&
                            !state.isGif &&
                            state.cutSegments.any(
                              (s) =>
                                  pos >= s.startMs &&
                                  pos < s.endMs,
                            );
                        if (!inCut) {
                          return const SizedBox.shrink();
                        }
                        return Positioned.fill(
                          child: IgnorePointer(
                            child: Stack(
                              children: [
                                const Positioned.fill(
                                  child: ColoredBox(
                                    color: Color(0x40FF0000),
                                  ),
                                ),
                                Positioned(
                                  top: 10,
                                  left: 10,
                                  child: Container(
                                    padding:
                                        const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                    decoration: BoxDecoration(
                                      color: Colors.red
                                          .withValues(
                                            alpha: 0.85,
                                          ),
                                      borderRadius:
                                          BorderRadius.circular(
                                            6,
                                          ),
                                    ),
                                    child: Row(
                                      mainAxisSize:
                                          MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.cut_rounded,
                                          color: Colors.white,
                                          size: 11,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          l10n.studioCutBadge,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight:
                                                FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    // Persistent position chip — hidden while the
                    // hover-chrome (which has its own time row) is up,
                    // so the two don't visually overlap; on GIF stage
                    // (no hover chrome) it's the only indicator.
                    ValueListenableBuilder<bool>(
                      valueListenable: widget.controlsVisible,
                      builder: (_, controlsVisible, _) {
                        if (controlsVisible) {
                          return const SizedBox.shrink();
                        }
                        return ValueListenableBuilder<int>(
                          valueListenable: widget.positionMs,
                          builder: (_, pos, _) => Positioned(
                            left: 10,
                            bottom: 8,
                            child: StudioChip(
                              l10n.studioPositionOfDuration(
                                fmtMs(pos),
                                fmtMs(state.sourceDurationMs),
                              ),
                              alpha: 0.55,
                              weight: FontWeight.w600,
                            ),
                          ),
                        );
                      },
                    ),
                    // YouTube-style controls — videos only, and only when
                    // no canvas tool (crop/text) owns the preview gestures.
                    if (!state.isGif &&
                        !cropActive &&
                        !textActive)
                      Positioned.fill(
                        child: ValueListenableBuilder<int>(
                          valueListenable: widget.positionMs,
                          builder: (_, pos, _) =>
                              VideoControlsOverlay(
                                controller: widget.previewCtrl,
                                positionMs: pos,
                                durationMs:
                                    state.sourceDurationMs,
                                onSeek: (ms) {
                                  widget.previewCtrl.seekTo(ms);
                                  widget.positionMs.value = ms;
                                },
                                onVisibleChanged: (v) =>
                                    widget.controlsVisible.value = v,
                              ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );

          final overflowX = renderW > constraints.maxWidth + 0.5;
          // Against the area above the dock — anything hidden
          // under the glass must be pannable back into view.
          final overflowY = renderH > visibleH + 0.5;
          // Crop's drag gesture owns the whole frame, so pan stays off
          // during crop to avoid fighting the handles.
          final canPan =
              !fitMode &&
              !cropActive &&
              !textActive &&
              (overflowX || overflowY);

          // Frame now fits the pane but a prior pan left a stale
          // translation — recenter so it isn't truncated to one edge.
          if (!canPan && !_transform.value.isIdentity()) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _transform.value = Matrix4.identity();
            });
          }

          final pane = ClipRect(
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              scaleEnabled: false,
              panEnabled: canPan,
              child: SizedBox(
                width: math.max(renderW, constraints.maxWidth),
                // Constant dock-height tail below the frame:
                // small frames center above the dock; oversized
                // ones start under the glass but pan up until
                // the bottom edge clears it.
                height: math.max(
                    renderH + dockH, constraints.maxHeight),
                child: Padding(
                  padding: EdgeInsets.only(bottom: dockH),
                  child: Center(child: preview),
                ),
              ),
            ),
          );

          final zoomablePane = Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              if (!HardwareKeyboard.instance.isControlPressed) {
                return;
              }
              final current = _zoom ?? fitScale;
              final next = snapZoom(
                current - event.scrollDelta.dy * 0.0015,
              );
              _setZoom(next);
            },
            onPointerDown: (event) {
              _zoomPointers[event.pointer] = event.position;
              if (_zoomPointers.length == 2) {
                final pts = _zoomPointers.values.toList();
                _pinchStartDistance = (pts[0] - pts[1]).distance;
                _pinchStartZoom = _zoom ?? fitScale;
              }
            },
            onPointerMove: (event) {
              if (!_zoomPointers.containsKey(event.pointer)) {
                return;
              }
              _zoomPointers[event.pointer] = event.position;
              final startDist = _pinchStartDistance;
              final startZoom = _pinchStartZoom;
              if (_zoomPointers.length == 2 &&
                  startDist != null &&
                  startDist > 0 &&
                  startZoom != null) {
                final pts = _zoomPointers.values.toList();
                final dist = (pts[0] - pts[1]).distance;
                final next = snapZoom(
                  startZoom * dist / startDist,
                );
                _setZoom(next);
              }
            },
            onPointerUp: (event) {
              _zoomPointers.remove(event.pointer);
              if (_zoomPointers.length < 2) {
                _pinchStartDistance = null;
                _pinchStartZoom = null;
              }
            },
            onPointerCancel: (event) {
              _zoomPointers.remove(event.pointer);
              _pinchStartDistance = null;
              _pinchStartZoom = null;
            },
            child: pane,
          );

          return Stack(
            children: [
              Positioned.fill(child: zoomablePane),
              if (canCompare)
                Positioned(
                  top: 8,
                  left: 8,
                  child: CompareButton(
                    active: _comparing,
                    onHoldChanged: (v) =>
                        setState(() => _comparing = v),
                  ),
                ),
              Positioned(
                top: 8,
                right: 8,
                child: ZoomControl(
                  zoom: _zoom,
                  onChanged: _setZoom,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
