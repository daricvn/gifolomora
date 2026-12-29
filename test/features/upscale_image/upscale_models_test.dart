import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';

void main() {
  test('options defaults preserve current rendering and encoding', () {
    const options = UpscaleOptions();
    expect(options.modelStrength, 100);
    expect(options.sharpen, isFalse);
    expect(options.sharpenAmount, 0.6);
    expect(options.outputFormat, UpscaleOutputFormat.original);
    expect(options.jpegQuality, 95);
    expect(options.webpLossless, isTrue);
    expect(options.webpQuality, 90);
    expect(options.valid, isTrue);
  });

  test('copyWith retains inactive choices across method changes', () {
    const model = UpscaleOptions(
      method: UpscaleMethod.model,
      modelStrength: 65,
      sharpen: true,
      sharpenAmount: 0.8,
      outputFormat: UpscaleOutputFormat.jpeg,
      jpegQuality: 85,
    );
    final sharpen = model.copyWith(
      size: const KeepOriginal(),
      method: UpscaleMethod.sharpen,
    );
    expect(sharpen.modelStrength, 65);
    expect(sharpen.sharpenAmount, 0.8);
    expect(sharpen.jpegQuality, 85);
    expect(sharpen.valid, isTrue);
  });

  test('validates only controls active in selected modes', () {
    expect(
      const UpscaleOptions(
        method: UpscaleMethod.lanczos,
        modelStrength: 101,
        sharpenAmount: 1.5,
        jpegQuality: 69,
        webpQuality: 101,
      ).valid,
      isTrue,
    );
    expect(
      const UpscaleOptions(method: UpscaleMethod.model, modelStrength: 0).valid,
      isTrue,
    );
    expect(
      const UpscaleOptions(
        method: UpscaleMethod.model,
        modelStrength: 101,
      ).valid,
      isFalse,
    );
    expect(
      const UpscaleOptions(
        size: KeepOriginal(),
        method: UpscaleMethod.sharpen,
        sharpenAmount: 1.1,
      ).valid,
      isFalse,
    );
    expect(
      const UpscaleOptions(
        outputFormat: UpscaleOutputFormat.jpeg,
        jpegQuality: 92,
      ).valid,
      isFalse,
    );
    expect(
      const UpscaleOptions(
        outputFormat: UpscaleOutputFormat.webp,
        webpLossless: false,
        webpQuality: 101,
      ).valid,
      isFalse,
    );
  });

  test('options compare sizes by values, not object identity', () {
    const a = UpscaleOptions(size: FitWithin(800, 600));
    const b = UpscaleOptions(size: FitWithin(800, 600));
    const c = UpscaleOptions(size: FitWithin(801, 600));
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
  });

  test('inactive choices do not change render keys', () {
    const baseline = UpscaleOptions();
    final inactive = baseline.copyWith(
      modelStrength: 17,
      sharpenAmount: 0.2,
      jpegQuality: 70,
      webpLossless: false,
      webpQuality: 1,
    );
    expect(inactive.preparationKey, baseline.preparationKey);
    expect(inactive.finishingKey, baseline.finishingKey);
  });

  test('model preparation keys distinguish inference from bypass', () {
    const bypass = UpscaleOptions(
      method: UpscaleMethod.model,
      modelStrength: 0,
    );
    const light = UpscaleOptions(
      method: UpscaleMethod.model,
      modelStrength: 25,
    );
    const heavy = UpscaleOptions(
      method: UpscaleMethod.model,
      modelStrength: 75,
    );
    expect(light.preparationKey, heavy.preparationKey);
    expect(bypass.preparationKey, isNot(light.preparationKey));
  });
}
