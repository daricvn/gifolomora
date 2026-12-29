import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/png_file_service.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/optimize_png/controller/optimize_png_controller.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';
import 'package:gifolomora/features/optimize_png/view/optimize_png_screen.dart';
import 'package:gifolomora/features/optimize_png/widgets/png_results_dialog.dart';
import 'package:gifolomora/features/optimize_png/widgets/png_source_card.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

class _PngController extends OptimizePngController {
  _PngController(this.initial);
  final PngState initial;

  @override
  PngState build() => initial;

  void update(PngState next) => state = next;
}

Widget _app(Widget child) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

PngItem _item(String path, {String? id}) =>
    PngItem(id: id ?? path, handle: path, segments: path.split('/'));

class _Picker extends Fake implements PngFileService {
  int files = 0;
  int folders = 0;

  @override
  Future<PngSelection?> pickFiles() async =>
      PngSelection.files([_item('image-${++files}.png')]);

  @override
  Future<PngSelection?> pickFolder() async => PngSelection.folder(
    'content://docs/tree/primary%3AArt%2Fset-${++folders}',
    [],
  );
}

void main() {
  testWidgets('source cards switch remembered targets and Change repicks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final picker = _Picker();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pngFileServiceProvider.overrideWithValue(picker)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OptimizePngScreen(),
        ),
      ),
    );
    final files = find.widgetWithText(PngSourceCard, 'Select File');
    final folder = find.widgetWithText(PngSourceCard, 'Select Folder');
    final checked = find.byIcon(Icons.radio_button_checked_rounded);
    expect(tester.getRect(files).right, lessThan(tester.getRect(folder).left));
    expect(tester.getRect(files).top, tester.getRect(folder).top);
    expect(find.descendant(of: files, matching: checked), findsOneWidget);
    await tester.tap(find.text('Select File'));
    await tester.pump();
    await tester.tap(find.text('Select Folder'));
    await tester.pump();
    expect(find.text('set-1'), findsOneWidget);
    expect(find.text('Include subfolders'), findsOneWidget);
    expect(find.descendant(of: folder, matching: checked), findsOneWidget);
    expect(checked, findsOneWidget);

    await tester.tap(find.text('Select File'));
    await tester.pump();
    expect(find.text('Include subfolders'), findsNothing);
    expect(find.text('image-1.png'), findsOneWidget);
    expect((picker.files, picker.folders), (1, 1));
    await tester.tap(find.descendant(of: files, matching: find.text('Change')));
    await tester.pump();
    expect(find.text('image-2.png'), findsOneWidget);
    await tester.tap(
      find.descendant(of: folder, matching: find.text('Change')),
    );
    await tester.pump();
    expect(find.text('set-2'), findsOneWidget);
    expect((picker.files, picker.folders), (2, 2));
    expect(find.descendant(of: folder, matching: checked), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen shows folder recursion and disables run for empty scan', (
    tester,
  ) async {
    final state = PngState(
      source: PngSource.folder,
      folder: PngSelection.folder('root', const []),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          optimizePngControllerProvider.overrideWith(
            () => _PngController(state),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OptimizePngScreen(),
        ),
      ),
    );
    expect(find.text('Include subfolders'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('No PNG files found in this folder.'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No PNG files found in this folder.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Optimise · choose output folder'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Optimise · choose output folder'), findsOneWidget);
    final run = tester.widget<GestureDetector>(
      find.widgetWithText(GestureDetector, 'Optimise · choose output folder').last,
    );
    expect(run.onTap, isNull);
  });

  testWidgets(
    'results show exact smaller and larger outcomes with mixed status',
    (tester) async {
      final report = PngReport([
        PngResult.saved(
          _item('one.png'),
          const PngCandidate('smaller', 1000, 750),
          '/out/one.png',
        ),
        PngResult.saved(
          _item('nested/two.png'),
          const PngCandidate('larger', 100, 108),
          '/out/two.png',
        ),
        PngResult.failed(_item('bad.png'), PngProblem.invalid),
        PngResult.failed(_item('animated.png'), PngProblem.animated),
        PngResult.failed(_item('large.png'), PngProblem.tooLarge),
      ]);
      await tester.pumpWidget(_app(PngResultsDialog(report: report)));
      await tester.pump();
      expect(find.text('Total: 1.1 KB → 850 B'), findsOneWidget);
      expect(find.text('Saved 250 B (22.7%)'), findsOneWidget);
      expect(find.text('25% smaller'), findsOneWidget);
      final file = tester.getRect(find.text('one.png'));
      final sizes = tester.getRect(find.text('1000 B → 750 B'));
      final change = tester.getRect(find.text('25% smaller'));
      expect(sizes.left, greaterThan(file.right));
      expect(sizes.right, closeTo(change.right, 1));
      expect(file.center.dy, closeTo((sizes.top + change.bottom) / 2, 1));
      expect(find.text('8% larger · Original copied'), findsOneWidget);
      expect(find.text('Invalid or damaged PNG file.'), findsOneWidget);
      expect(
        find.textContaining('Animated PNG is unsupported'),
        findsOneWidget,
      );
      expect(find.text('Failed: 1'), findsOneWidget);
      expect(find.text('Unsupported: 2'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Image exceeds supported size limits.'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Image exceeds supported size limits.'), findsOneWidget);
    },
  );

  testWidgets('long relative paths remain scrollable on narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final path =
        '${List.generate(14, (i) => 'folder-$i').join('/')}/a-very-long-png-name.png';
    final report = PngReport([
      PngResult.saved(
        _item(path),
        const PngCandidate('same', 800, 800),
        '/out/file.png',
      ),
      PngResult.failed(_item('last.png'), PngProblem.access),
    ]);
    await tester.pumpWidget(_app(PngResultsDialog(report: report)));
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Could not access this file or folder.'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Could not access this file or folder.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ties and tiny growth copy original with explicit outcomes', (
    tester,
  ) async {
    final report = PngReport([
      PngResult.saved(
        _item('tie.png'),
        const PngCandidate('tie', 100, 100),
        '/out/tie.png',
      ),
      PngResult.saved(
        _item('tiny.png'),
        const PngCandidate('tiny-growth', 10000, 10001),
        '/out/tiny.png',
      ),
    ]);
    await tester.pumpWidget(_app(PngResultsDialog(report: report)));
    await tester.pump();

    expect(find.text('0% change · Original copied'), findsOneWidget);
    expect(find.text('Total: 9.9 KB → 9.9 KB'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('<0.1% larger · Original copied'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('<0.1% larger · Original copied'), findsOneWidget);
  });

  testWidgets('screen rebuilds when selection changes', (tester) async {
    final container = ProviderContainer(
      overrides: [
        optimizePngControllerProvider.overrideWith(
          () => _PngController(const PngState()),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OptimizePngScreen(),
        ),
      ),
    );
    expect(find.text('Select File'), findsOneWidget);

    (container.read(optimizePngControllerProvider.notifier) as _PngController)
        .update(
          PngState(files: PngSelection.files([_item('folder/image.png')])),
        );
    await tester.pump();
    expect(find.text('Selected files: 1'), findsOneWidget);
    expect(find.text('folder/image.png'), findsOneWidget);
  });

  testWidgets('screen presents one results dialog per report after rebuilds', (
    tester,
  ) async {
    final report = PngReport([
      PngResult.failed(_item('bad.png'), PngProblem.invalid),
    ]);
    final container = ProviderContainer(
      overrides: [
        optimizePngControllerProvider.overrideWith(
          () => _PngController(PngState(report: report)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OptimizePngScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);

    (container.read(optimizePngControllerProvider.notifier) as _PngController)
        .update(PngState(report: report, completed: 1));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('dialog fits short landscape and scrolls detail rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final report = PngReport(
      List.generate(
        12,
        (i) => PngResult.failed(_item('failed-$i.png'), PngProblem.access),
      ),
    );
    await tester.pumpWidget(_app(PngResultsDialog(report: report)));
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Total: 0 B → 0 B'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
