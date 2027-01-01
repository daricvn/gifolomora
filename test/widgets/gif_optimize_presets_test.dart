import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/_shared/widgets/gif_optimize_presets.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  testWidgets('presets apply settings and manual changes clear selection', (
    tester,
  ) async {
    var colors = 128;
    var lossy = 40;
    var frameDrop = 0;
    var localPalettes = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return GifOptimizePresets(
                colors: colors,
                lossy: lossy,
                frameDrop: frameDrop,
                localPalettes: localPalettes,
                onSelected: (preset) => setState(() {
                  colors = preset.colors;
                  lossy = preset.lossy;
                  frameDrop = preset.frameDrop;
                  localPalettes = preset.localPalettes;
                }),
              );
            },
          ),
        ),
      ),
    );

    bool selected(String label) => tester
        .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
        .selected;
    expect(selected('Balanced'), isTrue);
    await tester.tap(find.text('Small file'));
    await tester.pump();
    expect([colors, lossy, frameDrop, localPalettes], [64, 60, 4, false]);
    expect(selected('Small file'), isTrue);
    update(() => localPalettes = true);
    await tester.pump();
    expect(
      GifOptimizePreset.values.where(
        (p) => p.matches(colors, lossy, frameDrop, localPalettes),
      ),
      isEmpty,
    );
    await tester.tap(find.text('High quality'));
    await tester.pump();
    expect([colors, lossy, frameDrop, localPalettes], [240, 0, 0, false]);
    expect(selected('High quality'), isTrue);
  });
}
