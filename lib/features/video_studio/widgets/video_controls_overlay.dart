import 'dart:async';

import 'package:flutter/material.dart';

import '../../_shared/widgets/video_preview.dart';
import '../view/studio_format.dart';

// ── Video controls overlay (YouTube-style play/pause + scrubber) ─────────────
//
// Shows on hover (desktop) or tap (touch); auto-hides ~3s after playback
// resumes, stays up while paused or scrubbing. Drives the shared
// VideoPreviewController for play/pause + seek.
class VideoControlsOverlay extends StatefulWidget {
  const VideoControlsOverlay({
    super.key,
    required this.controller,
    required this.positionMs,
    required this.durationMs,
    required this.onSeek,
    required this.onVisibleChanged,
  });
  final VideoPreviewController controller;
  final int positionMs;
  final int durationMs;
  final void Function(int ms) onSeek;
  final void Function(bool visible) onVisibleChanged;

  @override
  State<VideoControlsOverlay> createState() => _VideoControlsOverlayState();
}

class _VideoControlsOverlayState extends State<VideoControlsOverlay> {
  bool _visible = false;
  bool _dragging = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.playing.addListener(_onPlayingChanged);
  }

  @override
  void dispose() {
    widget.controller.playing.removeListener(_onPlayingChanged);
    _hideTimer?.cancel();
    if (_visible) widget.onVisibleChanged(false);
    super.dispose();
  }

  void _onPlayingChanged() {
    // Only manages timer — never reveals. Loop emits false→true; revealing here
    // causes unwanted flash. Show only from user gestures (_show).
    if (widget.controller.playing.value) {
      if (_visible) _scheduleHide();
    } else {
      _hideTimer?.cancel();
      // keep visible if already visible; don't force-show
    }
  }

  void _setVisible(bool v) {
    setState(() => _visible = v);
    widget.onVisibleChanged(v);
  }

  void _show() {
    _hideTimer?.cancel();
    if (!_visible) _setVisible(true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      // Stay visible while paused or scrubbing.
      if (!mounted || _dragging || !widget.controller.playing.value) return;
      _setVisible(false);
    });
  }

  void _toggleVisible() {
    if (_visible) {
      _hideTimer?.cancel();
      _setVisible(false);
    } else {
      _show();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dur = widget.durationMs;
    final maxMs = (dur > 0 ? dur : 1).toDouble();
    final pos = widget.positionMs.toDouble().clamp(0.0, maxMs);
    return MouseRegion(
      onEnter: (_) => _show(),
      onHover: (_) => _show(),
      onExit: (_) {
        if (widget.controller.playing.value && mounted) {
          _hideTimer?.cancel();
          _setVisible(false);
        }
      },
      child: Stack(
        children: [
          // Tap empty area to toggle the chrome (touch). Always present so a
          // tap re-shows controls after they auto-hide.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _toggleVisible,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_visible,
              child: AnimatedOpacity(
                opacity: _visible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: _chrome(pos, maxMs, dur),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chrome(double pos, double maxMs, int dur) {
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.55),
                ],
              ),
            ),
          ),
        ),
        Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: widget.controller.playing,
            builder: (_, playing, _) => _CenterPlayButton(
              playing: playing,
              onTap: () {
                widget.controller.togglePlay();
                _show();
              },
            ),
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: 4,
          child: Row(
            children: [
              Text(
                fmtMs(pos.round()),
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 3,
                    activeTrackColor: Colors.red,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.3),
                    thumbColor: Colors.red,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                    overlayColor: Colors.red.withValues(alpha: 0.2),
                  ),
                  child: Slider(
                    value: pos,
                    max: maxMs,
                    onChangeStart: (_) {
                      _dragging = true;
                      _hideTimer?.cancel();
                    },
                    onChanged: dur > 0 ? (v) => widget.onSeek(v.round()) : null,
                    onChangeEnd: (_) {
                      _dragging = false;
                      _scheduleHide();
                    },
                  ),
                ),
              ),
              Text(
                fmtMs(dur),
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CenterPlayButton extends StatelessWidget {
  const _CenterPlayButton({required this.playing, required this.onTap});
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          shape: BoxShape.circle,
        ),
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          color: Colors.white,
          size: 34,
        ),
      ),
    );
  }
}
