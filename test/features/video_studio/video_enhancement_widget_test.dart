import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/video_studio/widgets/studio_chips.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  testWidgets('enhancement defaults to original with a 1080p slider', (
    tester,
  ) async {
    bool? enhanced;
    bool? cpu;
    int? selectedWidth;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ResizeChips(
              sourceWidth: 320,
              targetWidth: null,
              showFitHint: false,
              onSetZoomToActualSize: () {},
              onChanged: (width) => selectedWidth = width,
              enhancementAvailable: true,
              enhanceVideo: true,
              splineAvailable: true,
              showCpuOverride: true,
              outputWidth: 320,
              outputHeight: 180,
              maxEnhanceWidth: 1920,
              onEnhanceChanged: (value) => enhanced = value,
              onUseCpuChanged: (value) => cpu = value,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Original Size'), findsOneWidget);
    expect(find.text('Enhance Video (AI)'), findsOneWidget);
    expect(find.text('Output: 320 × 180 px'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 320);
    expect(slider.max, 1920);
    slider.onChanged!(1280);
    expect(selectedWidth, 1280);
    final switches = find.byType(SwitchListTile);
    expect(switches, findsNWidgets(3));
    await tester.tap(switches.at(1));
    await tester.pump();
    expect(enhanced, isFalse);
    await tester.tap(switches.last);
    await tester.pump();
    expect(cpu, isTrue);
  });

  testWidgets('unavailable capability hides enhancement controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ResizeChips(
            sourceWidth: 320,
            targetWidth: null,
            showFitHint: false,
            onSetZoomToActualSize: () {},
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Enhance Video'), findsNothing);
    expect(find.text('Enhance Video (AI)'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 200);
  });

  testWidgets('classic video exposes independent Spline and resize presets', (
    tester,
  ) async {
    bool? spline;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ResizeChips(
            sourceWidth: 3840,
            targetWidth: null,
            showFitHint: false,
            onSetZoomToActualSize: () {},
            onChanged: (_) {},
            splineAvailable: true,
            onSplineChanged: (value) => spline = value,
          ),
        ),
      ),
    );
    expect(find.text('Enhance Video'), findsOneWidget);
    expect(find.text('Enhance Video (AI)'), findsNothing);
    expect(find.text('1080p'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    expect(spline, isTrue);
  });

  testWidgets('pending AI switch can be removed after capability loss', (
    tester,
  ) async {
    bool? enhanced;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ResizeChips(
            sourceWidth: 1280,
            targetWidth: null,
            showFitHint: false,
            onSetZoomToActualSize: () {},
            onChanged: (_) {},
            enhanceVideo: true,
            onEnhanceChanged: (value) => enhanced = value,
          ),
        ),
      ),
    );
    expect(find.text('Enhance Video (AI)'), findsOneWidget);
    expect(find.text('Use CPU instead of GPU'), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    expect(enhanced, isFalse);
  });
}
