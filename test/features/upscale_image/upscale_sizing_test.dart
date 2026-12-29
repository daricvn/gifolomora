import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';

void main() {
  test(
    'fit resolves proportional dimensions independently, retaining odd sides',
    () {
      const box = FitWithin(1200, 900);
      expect(
        resolveUpscale(const ImageSize(800, 400), box).target,
        const ImageSize(1200, 600),
      );
      expect(
        resolveUpscale(const ImageSize(400, 800), box).target,
        const ImageSize(450, 900),
      );
      expect(resolveUpscale(const ImageSize(1200, 500), box).skipped, isTrue);
      expect(
        resolveUpscale(const ImageSize(2, 1), const FitWithin(5, 5)).target,
        const ImageSize(5, 3),
      );
    },
  );

  test('presets cap longest oriented edge, record original request', () {
    final wide = resolveUpscale(const ImageSize(1400, 700), const Multiply(2));
    expect(wide.requested, const ImageSize(2800, 1400));
    expect(wide.target, const ImageSize(2048, 1024));
    expect(
      resolveUpscale(const ImageSize(900, 1800), const Multiply(2)).target,
      const ImageSize(1024, 2048),
    );
    for (final size in const [
      Multiply(2),
      Multiply(3),
      Multiply(4),
      FitWithin(2048, 2048),
    ]) {
      for (final source in const [
        ImageSize(2048, 900),
        ImageSize(3217, 757),
        ImageSize(1, 0xffffffff),
      ]) {
        final plan = resolveUpscale(source, size);
        expect(plan.skipped, isTrue);
        expect(plan.target.longest, lessThanOrEqualTo(maxUpscaledLongestEdge));
        expect(plan.target.width, isPositive);
      }
    }
  });

  test('same-size enhancement always runs, even above 2K', () {
    for (final source in const [
      ImageSize(321, 197),
      ImageSize(400, 800),
      ImageSize(2048, 900),
      ImageSize(5000, 2500),
    ]) {
      final plan = resolveUpscale(source, const KeepOriginal());
      expect(plan.target, source);
      expect(plan.skipped, isFalse);
    }
  });

  test('rejects invalid dimensions, factors and method combinations', () {
    for (final size in const [
      FitWithin(2049, 1),
      FitWithin(1, 2049),
      FitWithin(0, 1),
      Multiply(1),
      Multiply(5),
    ]) {
      expect(
        () => resolveUpscale(const ImageSize(1, 1), size),
        throwsArgumentError,
      );
      expect(
        UpscaleOptions(size: size).validate,
        throwsA(UpscaleProblem.invalid),
      );
    }
    for (final source in const [
      ImageSize(0, 1),
      ImageSize(2, -1),
      ImageSize(0x7fffffffffffffff, 1),
    ]) {
      expect(
        () => resolveUpscale(source, const Multiply(4)),
        throwsArgumentError,
      );
    }
    for (final method in UpscaleMethod.values) {
      final enlarge = UpscaleOptions(method: method);
      final keep = UpscaleOptions(method: method, size: const KeepOriginal());
      expect(enlarge.valid, method != UpscaleMethod.sharpen);
      expect(
        keep.valid,
        [UpscaleMethod.sharpen, UpscaleMethod.model].contains(method),
      );
    }
  });
}
