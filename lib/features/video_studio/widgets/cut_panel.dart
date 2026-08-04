import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import '../view/studio_format.dart';
import 'cut_segment_slider.dart';
import 'studio_chips.dart';

// ── Cut panel ──────────────────────────────────────────────────────────────────

class CutPanel extends StatefulWidget {
  const CutPanel({
    super.key,
    required this.state,
    required this.ctrl,
    required this.positionMs,
    required this.onSeekPreview,
    required this.toast,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final int positionMs;
  final void Function(int ms) onSeekPreview;
  final void Function(String) toast;

  @override
  State<CutPanel> createState() => _CutPanelState();
}

class _CutPanelState extends State<CutPanel> {
  late int _pendingStartMs;
  late int _pendingEndMs;

  @override
  void initState() {
    super.initState();
    _initPending();
  }

  void _initPending() {
    final s = widget.state;
    final lo = s.trimStartMs;
    final hi = s.effectiveTrimEndMs;
    if (hi - lo <= 1000) {
      _pendingStartMs = lo;
      _pendingEndMs = hi;
      return;
    }
    const span = 1000;
    final start = widget.positionMs.clamp(lo, hi - span);
    _pendingStartMs = start;
    _pendingEndMs = start + span;
  }

  @override
  void didUpdateWidget(CutPanel old) {
    super.didUpdateWidget(old);
    final lo = widget.state.trimStartMs;
    final hi = widget.state.effectiveTrimEndMs;
    // Clamp both ends into the (possibly shrunk) trim window before fixing
    // order — clamping only the edge that moved (old code) could leave
    // start > end when the window shrank past the *other* edge, drawing an
    // inverted range.
    _pendingStartMs = _pendingStartMs.clamp(lo, hi);
    _pendingEndMs = _pendingEndMs.clamp(lo, hi);
    if (_pendingEndMs <= _pendingStartMs) {
      _pendingEndMs = (_pendingStartMs + 1000).clamp(lo, hi);
      if (_pendingEndMs <= _pendingStartMs) _pendingStartMs = _pendingEndMs;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final s = widget.state;
    final totalMs = s.sourceDurationMs;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (totalMs > 0) ...[
          CutSegmentSlider(
            totalMs: totalMs,
            trimStartMs: s.trimStartMs,
            trimEndMs: s.effectiveTrimEndMs,
            cutSegments: s.cutSegments,
            pendingStartMs: _pendingStartMs,
            pendingEndMs: _pendingEndMs,
            positionMs: widget.positionMs.clamp(0, totalMs),
            onPendingChanged: (start, end) => setState(() {
              _pendingStartMs = start;
              _pendingEndMs = end;
            }),
            onSeek: widget.onSeekPreview,
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            TrimChip(
              icon: Icons.login_rounded,
              label: l10n.studioCutFromLabel,
              ms: _pendingStartMs,
            ),
            const SizedBox(width: 8),
            TrimChip(
              icon: Icons.logout_rounded,
              label: l10n.studioCutToLabel,
              ms: _pendingEndMs,
            ),
            const Spacer(),
            Builder(
              builder: (_) {
                final zeroLen = _pendingEndMs - _pendingStartMs < 20;
                final covered =
                    zeroLen || s.isFullyCovered(_pendingStartMs, _pendingEndMs);
                final color = covered ? AppColors.textLo : Colors.redAccent;
                return GestureDetector(
                  onTap: covered
                      ? null
                      : () {
                          final ok = widget.ctrl.addCutSegment(
                            _pendingStartMs,
                            _pendingEndMs,
                          );
                          if (!ok) widget.toast(l10n.studioCantAddSegment);
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: color.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cut_rounded, color: color, size: 14),
                        const SizedBox(width: 6),
                        Text(
                          l10n.studioMarkForRemoval,
                          style: TextStyle(
                            color: color,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (s.cutSegments.isEmpty)
          Text(
            l10n.studioMarkSpanHint,
            style: const TextStyle(color: AppColors.textLo, fontSize: 12),
          )
        else ...[
          ...s.cutSegments.map(
            (seg) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.red.withValues(alpha: 0.30),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cut_rounded,
                          color: Colors.redAccent,
                          size: 12,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${fmtMs(seg.startMs)} – ${fmtMs(seg.endMs)}',
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => widget.ctrl.removeCutSegment(seg),
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: AppColors.textLo,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                l10n.studioCutOutputLabel(fmtMs(s.cutOutputMs)),
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: widget.ctrl.resetCut,
                icon: const Icon(
                  Icons.restore_rounded,
                  size: 13,
                  color: AppColors.accentB,
                ),
                label: Text(
                  l10n.commonClearAll,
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
        ],
      ],
    );
  }
}
