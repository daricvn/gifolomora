import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_progress.dart';
import 'package:gifolomora/features/video_studio/controller/video_studio_controller.dart';
import 'package:gifolomora/features/video_studio/widgets/control_dock.dart';
import 'package:gifolomora/features/video_studio/widgets/preview_toolbar.dart';
import 'package:gifolomora/l10n/app_localizations.dart';

void main() {
  testWidgets('large text keeps dock actions reachable on short screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = ValueNotifier(const VideoStudioState(activeTool: null));
    final zoom = ValueNotifier<double?>(null);
    final position = ValueNotifier(0);
    final ctrl = _DockController(state);
    addTearDown(state.dispose);
    addTearDown(zoom.dispose);
    addTearDown(position.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ValueListenableBuilder<VideoStudioState>(
              valueListenable: state,
              builder: (_, value, _) => ControlDock(
                state: value,
                ctrl: ctrl,
                previewZoom: zoom,
                toast: (_) {},
                positionMs: position,
                onSeekPreview: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Exportieren'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    state.value = const VideoStudioState(isProcessing: true, activeTool: null);
    await tester.pump();
    await tester.ensureVisible(find.text('Abbrechen'));
    await tester.tap(find.text('Abbrechen'));
    await tester.pump();
    expect(state.value.isProcessing, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('processing locks the dock and leaves preview zoom usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = ValueNotifier(const VideoStudioState());
    final zoom = ValueNotifier<double?>(null);
    final position = ValueNotifier(0);
    final ctrl = _DockController(state);
    addTearDown(state.dispose);
    addTearDown(zoom.dispose);
    addTearDown(position.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(
            children: [
              Align(
                alignment: Alignment.topRight,
                child: ValueListenableBuilder<double?>(
                  valueListenable: zoom,
                  builder: (_, value, _) => ZoomControl(
                    zoom: value,
                    onChanged: (value) => zoom.value = value,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: ValueListenableBuilder<VideoStudioState>(
                  valueListenable: state,
                  builder: (_, value, _) => ControlDock(
                    state: value,
                    ctrl: ctrl,
                    previewZoom: zoom,
                    toast: (_) {},
                    positionMs: position,
                    onSeekPreview: (_) {},
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final cropPanel = find.byKey(const ValueKey('crop'));
    expect(cropPanel, findsOneWidget);

    state.value = const VideoStudioState(isProcessing: true, activeTool: null);
    await tester.pump();
    expect(cropPanel, findsNothing);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNull,
    );

    state.value = const VideoStudioState(
      isProcessing: true,
      activeTool: null,
      progress: FfmpegProgress(fraction: 0.42),
    );
    await tester.pump();
    expect(find.text('42%  Encoding…'), findsOneWidget);

    final crop = find.text('Crop');
    await tester.tap(crop, warnIfMissed: false);
    expect(ctrl.selectedTool, isNull);

    await tester.tap(find.byType(ZoomControl));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('50%'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(zoom.value, 0.5);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(crop);
    expect(ctrl.selectedTool, StudioTool.crop);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _DockController implements VideoStudioController {
  @override
  bool get savingOutput => false;
  _DockController(this.studioState);

  final ValueNotifier<VideoStudioState> studioState;
  StudioTool? selectedTool;

  @override
  void setActiveTool(StudioTool? tool) => selectedTool = tool;

  @override
  Future<void> cancel() async {
    studioState.value = const VideoStudioState(activeTool: null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
