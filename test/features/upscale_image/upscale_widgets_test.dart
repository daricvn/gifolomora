import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';
import 'package:gifolomora/features/upscale_image/view/upscale_image_screen.dart';
import 'package:gifolomora/features/upscale_image/view/upscale_preview.dart';
import 'package:gifolomora/features/upscale_image/view/upscale_results.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  Future<void> show(
    WidgetTester tester, {
    bool models = true,
    Widget? child,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          upscaleModelsEnabledProvider.overrideWithValue(models),
          upscaleEncoderAvailabilityProvider.overrideWith(
            (_) async => {
              UpscaleOutputFormat.png: true,
              UpscaleOutputFormat.jpeg: true,
              UpscaleOutputFormat.webp: false,
            },
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: child ?? const UpscaleImageScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> press(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await Scrollable.ensureVisible(tester.element(target), alignment: .5);
    await tester.pump();
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    'narrow layout clamps previews and ignores hidden invalid bounds',
    (tester) async {
      await show(tester, models: false);
      expect(find.text('Model Upscaler'), findsNothing);
      expect(find.textContaining('800×400 → 1600×800'), findsOneWidget);
      await press(tester, '4×');
      expect(find.textContaining('800×400 → 2048×1024'), findsOneWidget);
      await press(tester, 'Fit within');
      await tester.enterText(find.byKey(const ValueKey('maxWidth')), '2049');
      await tester.pump();
      expect(find.textContaining('Enter 1 to 2048'), findsOneWidget);
      await press(tester, 'Keep original size');
      expect(find.byType(TextFormField), findsNothing);
      expect(find.textContaining('Enter 1 to 2048'), findsNothing);
      expect(find.text('Sharpen'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Enhance'), 150);
      expect(find.text('Enhance'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Enlarge'), -150);
      await press(tester, 'Enlarge');
      expect(find.textContaining('Enter 1 to 2048'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'each size mode starts with Photo M and remembers its own model',
    (tester) async {
      await show(tester);
      await press(tester, 'Model Upscaler');
      expect(find.text('Photo M'), findsOneWidget);
      await press(tester, 'Photo M');
      await press(tester, 'Illustration');
      expect(find.text('Illustration').hitTestable(), findsOneWidget);
      await press(tester, 'Keep original size');
      expect(find.text('Sharpen'), findsOneWidget);
      await press(tester, 'Model Upscaler');
      expect(find.text('Photo M'), findsOneWidget);
      await press(tester, 'Enlarge');
      expect(find.text('Illustration'), findsOneWidget);
      expect(find.textContaining('.onnx'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'comparison drag keeps one transform and 100% uses physical pixels',
    (tester) async {
      await show(
        tester,
        child: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              height: 260,
              child: UpscaleComparison(
                originalPath: 'missing-original.png',
                resultPath: 'missing-result.png',
                resultSize: ImageSize(1120, 1040),
                beforeLabel: 'Before',
                afterLabel: 'After',
                compareLabel: 'Compare',
                fitLabel: 'Fit',
                actualPixelsLabel: '100%',
              ),
            ),
          ),
        ),
      );
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(640, 1520);
      await tester.pump();
      final viewer = find.byType(InteractiveViewer);
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      await tester.dragFrom(tester.getCenter(viewer), const Offset(56, 0));
      await tester.pump();
      expect(transform.value.storage[0], 1);
      final divider = tester
          .widgetList<Semantics>(find.byType(Semantics))
          .firstWhere((node) => node.properties.slider == true);
      expect(divider.properties.value, isNot('50%'));
      await tester.tap(find.byTooltip('100%'));
      await tester.pump();
      expect(transform.value.storage[0], closeTo(2, .001));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('expanded quality sections stay open after changing controls', (
    tester,
  ) async {
    await show(tester, models: false);
    final sections = find.byType(ExpansionTile);
    void checkGap() {
      final gap =
          tester.getTopLeft(sections.last).dy -
          tester.getBottomLeft(sections.first).dy;
      expect(gap, greaterThanOrEqualTo(12));
    }

    checkGap();
    await press(tester, 'Fine adjustments');
    await press(tester, 'Finishing sharpen');
    expect(find.text('Sharpen amount'), findsOneWidget);
    await press(tester, 'Output settings');
    await press(tester, 'Original format');
    await press(tester, 'JPEG');
    expect(find.text('JPEG quality'), findsOneWidget);
    checkGap();
    expect(find.text('Sharpen amount'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'report lists provider name, dimensions, model and actual fallback',
    (tester) async {
      final plan = resolveUpscale(
        const ImageSize(321, 197),
        const KeepOriginal(),
      );
      final report = UpscaleReport(
        ImageSource.files,
        const UpscaleOptions(size: KeepOriginal(), method: UpscaleMethod.model),
        [
          UpscaleResult(
            ImageItem(id: '1', handle: '1', segments: ['x.webp']),
            UpscaleStatus.saved,
            destination: 'final (1).png',
            output: UpscaleOutput(
              plan,
              actual: plan.source,
              extension: 'png',
              fallback: UpscaleFallback.encoder,
            ),
          ),
        ],
      );
      await show(tester, child: UpscaleResults(report));
      expect(find.textContaining('Photo M'), findsOneWidget);
      expect(find.textContaining('321×197 → 321×197 · PNG'), findsOneWidget);
      expect(find.textContaining('encoder is unavailable'), findsOneWidget);
      expect(find.text('final (1).png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
