import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/theme/app_colors.dart';
import 'package:gifolomora/features/video_studio/view/studio_format.dart';

void main() {
  group('fmtMs', () {
    test('non-positive ms formats as 0:00', () {
      expect(fmtMs(0), '0:00');
      expect(fmtMs(-500), '0:00');
    });

    test('formats sub-minute duration', () {
      expect(fmtMs(9000), '0:09');
    });

    test('formats minutes and seconds, zero-padded', () {
      expect(fmtMs(65000), '1:05');
    });
  });

  group('snapZoom', () {
    test('snaps to nearest 5% step', () {
      expect(snapZoom(1.02), 1.0);
      expect(snapZoom(1.03), 1.05);
    });

    test('clamps below range to 25%', () {
      expect(snapZoom(0.1), 0.25);
    });

    test('clamps above range to 300%', () {
      expect(snapZoom(5.0), 3.0);
    });
  });

  group('snapSpeed', () {
    test('snaps near a preset to that preset', () {
      expect(snapSpeed(1.02), 1.0);
      expect(snapSpeed(2.03), 2.0);
    });

    test('leaves values far from any preset rounded to 2 decimals', () {
      expect(snapSpeed(0.8765), 0.88);
    });
  });

  group('accentCycle', () {
    test('wraps back to the starting color at phase 1', () {
      expect(accentCycle(0.0), accentCycle(1.0));
    });

    test('midpoint between two wheel colors interpolates', () {
      final expected = Color.lerp(AppColors.accentA, AppColors.accentB, 0.5);
      expect(accentCycle(1 / 6), expected);
    });
  });
}
