import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gifolomora/app/app.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: GifolomoraApp()));
    expect(find.byType(MaterialApp), findsOneWidget);
  });

  testWidgets('UI size changes text scale without replacing navigator', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const GifolomoraApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    final context = navigator.context;
    final original = MediaQuery.textScalerOf(context).scale(14);
    expect(
      await container
          .read(appSettingsProvider.notifier)
          .setUiSize(UiSize.large),
      isTrue,
    );
    await tester.pump();
    expect(
      MediaQuery.textScalerOf(context).scale(14),
      closeTo(original * 1.5, 0.01),
    );
    expect(
      tester.state<NavigatorState>(find.byType(Navigator).first),
      same(navigator),
    );
    expect(
      await container
          .read(appSettingsProvider.notifier)
          .setUiSize(UiSize.defaultSize),
      isTrue,
    );
    await tester.pump();
    expect(MediaQuery.textScalerOf(context).scale(14), closeTo(original, 0.01));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('saved Large applies on first routed frame', (tester) async {
    SharedPreferences.setMockInitialValues({'ui_size': 'large'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const GifolomoraApp(),
      ),
    );
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    expect(
      MediaQuery.textScalerOf(navigator.context).scale(14),
      closeTo(21, 0.01),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
