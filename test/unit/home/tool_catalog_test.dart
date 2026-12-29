import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/home/data/tool_catalog.dart';
import 'package:gifolomora/l10n/app_localizations.dart';
import 'package:gifolomora/router/app_router.dart';
import 'package:go_router/go_router.dart';

void main() {
  group('toolCatalog', () {
    test('total of 11 tools', () {
      expect(toolCatalog.length, equals(11));
      expect(refineTools.singleWhere((t) => t.id == 'upscale_image').gifOnly, isFalse);
    });

    test('image tools have distinct registered routes', () {
      final routes = appRouter.configuration.routes.whereType<GoRoute>();
      for (final (id, path) in [
        ('optimize', '/optimize'),
        ('optimize_png', '/optimize-png'),
        ('upscale_image', '/upscale-image'),
      ]) {
        expect(refineTools.singleWhere((tool) => tool.id == id).route, path);
        expect(routes.where((route) => route.path == path), hasLength(1));
      }
    });

    test('all tool routes are unique', () {
      final routes = toolCatalog.map((t) => t.route).toSet();
      expect(routes.length, equals(toolCatalog.length));
    });

    testWidgets('all tools have non-empty id, label, and description', (
      tester,
    ) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              ctx = context;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tool in toolCatalog) {
        expect(tool.id, isNotEmpty);
        expect(tool.label(ctx), isNotEmpty);
        expect(tool.description(ctx), isNotEmpty);
      }
    });

    test('createTools returns only ToolCategory.create entries', () {
      expect(createTools.every((t) => t.category == ToolCategory.create), isTrue);
    });

    test('refineTools returns only ToolCategory.refine entries', () {
      expect(refineTools.every((t) => t.category == ToolCategory.refine), isTrue);
    });

    test('createTools + refineTools = full catalog', () {
      final visible = toolCatalog.where((t) => !t.windowsOnly || Platform.isWindows);
      expect([...createTools, ...refineTools], unorderedEquals(visible));
    });

    test('video-to-gif and images-to-gif are create tools', () {
      final routes = createTools.map((t) => t.route).toSet();
      expect(routes, containsAll(['/video-studio', '/images-to-gif']));
    });

    test('refine tools include resize, crop, text-overlay, optimize, effects', () {
      final routes = refineTools.map((t) => t.route).toSet();
      expect(routes,
          containsAll(['/resize', '/crop', '/text-overlay', '/optimize', '/effects']));
    });

    test('screen_record is windowsOnly and hidden off-Windows', () {
      final entry = toolCatalog.firstWhere((t) => t.id == 'screen_record');
      expect(entry.windowsOnly, isTrue);
      expect(entry.category, ToolCategory.create);
      final inCreate = createTools.any((t) => t.id == 'screen_record');
      expect(inCreate, Platform.isWindows);
    });
  });
}
