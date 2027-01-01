import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/core/theme/ui_text_scaler.dart';
import 'package:gifolomora/features/home/widgets/recents_strip.dart';
import 'package:gifolomora/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('recent export cards fit at Large with enlarged system text', (
    tester,
  ) async {
    final export = {
      'path': 'example.webm',
      'displayName': 'Export with a long filename.webm',
      'toolName': 'Video Studio',
      'toolRoute': '/video-studio',
      'ts': DateTime.now()
          .subtract(const Duration(days: 123))
          .millisecondsSinceEpoch,
    };
    SharedPreferences.setMockInitialValues({
      'recent_exports': [jsonEncode(export)],
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(recentsProvider.future);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('de'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const LargeUiTextScaler(TextScaler.linear(2)),
            ),
            child: child!,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(child: RecentsStrip()),
          ),
        ),
      ),
    );
    expect(find.text('Export with a long filename.webm'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView)).height, greaterThan(106));
    expect(tester.takeException(), isNull);
  });
}
