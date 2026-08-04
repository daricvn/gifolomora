import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../controller/video_studio_controller.dart';

/// ffmpeg drawtext anchors the glyph top at y; Flutter's line box keeps
/// ~0.1em of ascent above caps. Lift the preview text so the on-screen top
/// matches the rendered output. (calibration knob — mirrors the Text
/// Overlay screen)
const double kTextTopBias = 0.10;

/// Visibility rule for the "keep original size" checkbox: under 25s it
/// tracks whether the cap would kick in; at/after 25s it only stays visible
/// (and disabled) if the user had already checked it.
bool showForceOriginalGifWidth(VideoStudioState s) =>
    s.effectiveOutputMs < 25000 ? s.gifWidthCapped : s.forceOriginalGifWidth;

/// Matches app_router's fade + 4%-slide transition for non-home routes — this
/// page is a Navigator push (a sub-flow of Export, not a top-level GoRoute) so
/// it can't reuse that private helper directly.
PageRouteBuilder<T> formatPageRoute<T>(Widget child) => PageRouteBuilder<T>(
  transitionDuration: const Duration(milliseconds: 240),
  reverseTransitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, animation, secondaryAnimation) => child,
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    final fade = CurveTween(curve: Curves.easeOut).animate(animation);
    final slide = Tween<Offset>(
      begin: const Offset(0.04, 0),
      end: Offset.zero,
    ).animate(CurveTween(curve: Curves.easeOut).animate(animation));
    return FadeTransition(
      opacity: fade,
      child: SlideTransition(position: slide, child: child),
    );
  },
);

/// Formats a millisecond duration as `m:ss` (or `0:00` for non-positive).
String fmtMs(int ms) {
  if (ms <= 0) return '0:00';
  final s = ms ~/ 1000;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Snaps a raw zoom value to 5% steps within [0.25, 3.0], the same
/// granularity as the zoom preset dropdown values.
double snapZoom(double value) => (value.clamp(0.25, 3.0) * 20).round() / 20;

/// Snaps a raw playback-speed value to the nearest named preset when close
/// enough, else rounds to 2 decimal places.
double snapSpeed(double v) {
  const snaps = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0];
  for (final s in snaps) {
    if ((v - s).abs() < 0.04) return s;
  }
  return double.parse(v.toStringAsFixed(2));
}

/// Samples the accent wheel (violet -> cyan -> magenta -> violet) at phase
/// [t] in [0,1), wrapping, so two samples a fixed phase apart give a
/// gradient that drifts through the palette without ever jumping.
Color accentCycle(double t) {
  const wheel = [AppColors.accentA, AppColors.accentB, AppColors.accentC];
  final x = (t % 1.0) * wheel.length;
  final i = x.floor();
  return Color.lerp(
    wheel[i % wheel.length],
    wheel[(i + 1) % wheel.length],
    x - i,
  )!;
}
