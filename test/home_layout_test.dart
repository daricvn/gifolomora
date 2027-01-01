import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gifolomora/core/theme/ui_text_scaler.dart';
import 'package:gifolomora/features/home/view/home_screen.dart';
import 'package:gifolomora/l10n/app_localizations.dart';
import 'package:gifolomora/features/home/widgets/featured_tool_card.dart';
import 'package:gifolomora/features/home/widgets/tool_card.dart';

void main() {
  Future<void> setViewport(
    WidgetTester tester,
    Size size, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool large = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: large
                  ? LargeUiTextScaler(TextScaler.linear(textScale))
                  : TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
  }

  testWidgets('home fits larger text on phone and desktop', (tester) async {
    for (final size in [
      const Size(390, 844),
      const Size(844, 390),
      const Size(1280, 720),
    ]) {
      for (final large in [false, true]) {
        await setViewport(
          tester,
          size,
          locale: const Locale('de'),
          large: large,
        );
        final create = tester.getRect(
          find.byKey(const ValueKey('home-create-section')),
        );
        final refine = tester.getRect(
          find.byKey(const ValueKey('home-refine-section')),
        );
        expect(refine.left > create.right, size.width >= 700);
        final grids = tester.widgetList<GridView>(find.byType(GridView));
        expect(
          grids.map(
            (grid) =>
                (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                    .crossAxisCount,
          ),
          [1, 2],
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'viewport $size, Large $large',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  testWidgets('home supports very large text', (tester) async {
    for (final locale in [const Locale('de'), const Locale('ja')]) {
      for (final size in [
        const Size(390, 844),
        const Size(844, 390),
        const Size(800, 560),
      ]) {
        await setViewport(tester, size, locale: locale, textScale: 2.4);
        expect(tester.takeException(), isNull, reason: 'viewport $size');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  tearDown(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  testWidgets('home fits portrait handset without render overflow', (
    tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    expect(find.byType(FeaturedToolCard), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home fits landscape tablet without render overflow', (
    tester,
  ) async {
    await setViewport(tester, const Size(844, 390));
    expect(find.text('Optimise GIF'), findsOneWidget);
    expect(find.text('Optimise PNG'), findsOneWidget);
    expect(find.text('Upscale Image'), findsOneWidget);
    final create = tester.getRect(
      find.byKey(const ValueKey('home-create-section')),
    );
    final refine = tester.getRect(
      find.byKey(const ValueKey('home-refine-section')),
    );
    expect((create.top - refine.top).abs(), lessThan(8));
    expect(refine.left, greaterThan(create.right));
    final firstCard = tester.getRect(find.byType(FeaturedToolCard).first);
    expect(firstCard.top, lessThan(390));
    final lastEditCard = tester.getRect(find.byType(WideToolCard).last);
    expect(lastEditCard.bottom, lessThanOrEqualTo(390));
    expect(create.bottom, closeTo(refine.bottom, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop dashboard aligns tool cards below app bar', (
    tester,
  ) async {
    await setViewport(tester, const Size(1280, 720));
    final create = tester.getRect(
      find.byKey(const ValueKey('home-create-section')),
    );
    final refine = tester.getRect(
      find.byKey(const ValueKey('home-refine-section')),
    );
    expect((create.top - refine.top).abs(), lessThan(8));
    expect(refine.left, greaterThan(create.right));
    expect(refine.right - create.left, greaterThan(1100));
    final createCard = tester.getRect(find.byType(FeaturedToolCard).first);
    final editCard = tester.getRect(find.byType(WideToolCard).last);
    expect((createCard.width - editCard.width).abs(), lessThan(40));
    expect(
      tester.getTopLeft(find.text('Create a GIF')).dy,
      greaterThanOrEqualTo(64),
    );
    expect(
      tester.getTopLeft(find.text('Edit & optimize')).dy,
      greaterThanOrEqualTo(64),
    );
    expect(find.byType(FeaturedToolCard), findsWidgets);
    expect(
      tester.getRect(find.byType(FeaturedToolCard).first).bottom,
      lessThanOrEqualTo(720),
    );
    expect(create.bottom, closeTo(refine.bottom, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('home recomputes layout across orientation and window resize', (
    tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final create = tester.getRect(
      find.byKey(const ValueKey('home-create-section')),
    );
    final refine = tester.getRect(
      find.byKey(const ValueKey('home-refine-section')),
    );
    expect((create.top - refine.top).abs(), lessThan(8));
    expect(refine.left, greaterThan(create.right));
    expect(
      tester.getRect(find.byType(FeaturedToolCard).first).bottom,
      lessThanOrEqualTo(720),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('breakpoints stay usable with German copy', (tester) async {
    for (final size in const [
      Size(700, 360),
      Size(700, 600),
      Size(1024, 768),
      Size(1100, 720),
    ]) {
      await setViewport(tester, size, locale: const Locale('de'));
      expect(find.byKey(const ValueKey('home-create-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-refine-section')), findsOneWidget);
      expect(find.byType(FeaturedToolCard), findsWidgets);
      expect(tester.takeException(), isNull, reason: 'viewport $size');

      final create = tester.getRect(
        find.byKey(const ValueKey('home-create-section')),
      );
      final refine = tester.getRect(
        find.byKey(const ValueKey('home-refine-section')),
      );
      final sideBySide = size.width >= 700;
      expect(
        (refine.left > create.right),
        sideBySide,
        reason: 'viewport $size',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
