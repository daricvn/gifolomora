import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/_shared/widgets/video_preview.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(
    () async =>
        directory = await Directory.systemTemp.createTemp('preview_test_'),
  );
  tearDown(() async => directory.delete(recursive: true));

  Future<File> makeGif(String name, List<(int, int, int, int)> frames) async {
    final encoder = img.GifEncoder(
      repeat: 0,
      quantizerType: img.QuantizerType.octree,
    );
    for (final (r, g, b, delay) in frames) {
      final frame = img.Image(width: 2, height: 2);
      img.fill(frame, color: img.ColorRgb8(r, g, b));
      encoder.addFrame(frame, duration: delay);
    }
    return File('${directory.path}/$name.gif')
      ..writeAsBytesSync(encoder.finish()!);
  }

  Widget preview(
    File file, {
    VideoPreviewController? controller,
    int start = 0,
  }) => MaterialApp(
    home: Center(
      child: SizedBox(
        width: 100,
        height: 100,
        child: VideoPreview(
          file: file,
          videoWidth: 2,
          videoHeight: 2,
          controller: controller,
          trimStartMs: start,
        ),
      ),
    ),
  );

  Future<void> waitForImage(WidgetTester tester) async {
    for (var i = 0; i < 100 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.byType(RawImage), findsOneWidget);
  }

  Future<List<int>> pixel(WidgetTester tester) async {
    final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    return bytes!.buffer.asUint8List().take(4).toList();
  }

  testWidgets('trim boundary and latest seek select variable-duration frames', (
    tester,
  ) async {
    final file = await makeGif('variable', [
      (255, 0, 0, 10),
      (0, 255, 0, 20),
      (0, 0, 255, 30),
    ]);
    final controller = VideoPreviewController();
    await tester.pumpWidget(preview(file, controller: controller, start: 100));
    await waitForImage(tester);
    expect(await pixel(tester), [0, 255, 0, 255]);
    controller.seekTo(99);
    await tester.pump();
    expect(await pixel(tester), [255, 0, 0, 255]);
    controller.seekTo(100);
    controller.seekTo(300);
    await tester.pump();
    expect(await pixel(tester), [0, 0, 255, 255]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    controller.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('single frame and source replacement render current GIF', (
    tester,
  ) async {
    final first = await makeGif('first', [(255, 0, 0, 10)]);
    final second = await makeGif('second', [(0, 0, 255, 10)]);
    await tester.pumpWidget(preview(first));
    await waitForImage(tester);
    expect(await pixel(tester), [255, 0, 0, 255]);
    await tester.pumpWidget(preview(second));
    await tester.pump();
    await waitForImage(tester);
    expect(await pixel(tester), [0, 0, 255, 255]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed GIF can be replaced by valid source', (tester) async {
    final bad = File('${directory.path}/bad.gif')..writeAsBytesSync([1, 2, 3]);
    final good = await makeGif('good', [(0, 255, 0, 10)]);
    await tester.pumpWidget(preview(bad));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pumpWidget(preview(good));
    await waitForImage(tester);
    expect(await pixel(tester), [0, 255, 0, 255]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
