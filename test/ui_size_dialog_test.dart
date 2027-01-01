import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/widgets/glass/glass_confirm_dialog.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  testWidgets('confirmation remains reachable at large text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2.4)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => GlassConfirmDialog.show(
              context,
              title: 'Confirmation',
              message: 'Please confirm this operation. ' * 8,
              confirmLabel: 'Confirm',
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
