import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/text_overlay/model/text_item.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:gifolomora/features/video_studio/widgets/studio_text_layer.dart';
import 'package:gifolomora/features/video_studio/widgets/tool_selector.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  testWidgets('UI text scaling preserves authored text preview geometry', (
    tester,
  ) async {
    final ctrl = _FakeVideoStudioController();
    Widget preview(double scale) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 200,
            height: 120,
            child: Stack(
              children: [
                StudioTextLayer(
                  state: const VideoStudioState(
                    textItems: [
                      TextItem(
                        id: 'label',
                        text: 'Hello',
                        nx: 0.3,
                        ny: 0.3,
                        fontSize: 24,
                      ),
                    ],
                  ),
                  ctrl: ctrl,
                  renderW: 200,
                  renderH: 120,
                  srcW: 200,
                  srcH: 120,
                  cropInset: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(preview(1));
    final original = tester.getRect(find.text('Hello').first);
    await tester.pumpWidget(preview(2.4));
    expect(tester.getRect(find.text('Hello').first), original);
  });
  testWidgets('Rotate tool tile fits narrow 320px layout', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ToolSelector(state: const VideoStudioState(), onSelect: (_) {}),
        ),
      ),
    );

    expect(find.text('Rotate'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('text drag follows source-local x axis through quarter turn', (
    tester,
  ) async {
    final ctrl = _FakeVideoStudioController();
    const item = TextItem(
      id: 'label',
      text: 'X',
      nx: 0.3,
      ny: 0.3,
      fontSize: 24,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RotatedBox(
              quarterTurns: 1,
              child: SizedBox(
                width: 200,
                height: 120,
                child: Stack(
                  children: [
                    StudioTextLayer(
                      state: const VideoStudioState(
                        textItems: [item],
                        selectedTextId: 'label',
                      ),
                      ctrl: ctrl,
                      renderW: 200,
                      renderH: 120,
                      srcW: 200,
                      srcH: 120,
                      cropInset: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final start = tester.getCenter(find.text('X'));
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 20)); // Cross touch slop.
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(ctrl.lastMoved, isNotNull);
    expect(ctrl.lastMoved!.nx, closeTo(0.5, 0.02));
    expect(ctrl.lastMoved!.ny, closeTo(0.3, 0.02));
  });
}

class _FakeVideoStudioController implements VideoStudioController {
  ({double nx, double ny})? lastMoved;

  @override
  void moveSelectedText(double nx, double ny) {
    lastMoved = (nx: nx, ny: ny);
  }

  @override
  void selectText(String? id) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
