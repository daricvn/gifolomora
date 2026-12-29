import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/image_file_service.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';

List<int> _signature(String format) => switch (format) {
  'png' => [
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    ...List.filled(4, 0),
  ],
  'webp' => [
    0x52,
    0x49,
    0x46,
    0x46,
    ...List.filled(4, 0),
    0x57,
    0x45,
    0x42,
    0x50,
  ],
  _ => throw ArgumentError.value(format),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(
    () async => temp = await Directory.systemTemp.createTemp('image-files-'),
  );
  tearDown(() async => temp.delete(recursive: true));

  test(
    'dropped and scanned images allow supported still formats only',
    () async {
      for (final name in [
        'a.jpg',
        'b.JPEG',
        'c.png',
        'd.webp',
        'e.bmp',
        'no.gif',
      ]) {
        await File('${temp.path}/$name').writeAsBytes([1]);
      }
      final service = ImageFileService(android: false);
      expect(
        service
            .fromDroppedPaths(
              Directory(
                temp.path,
              ).listSync().whereType<File>().map((f) => f.path),
            )
            .items
            .map((i) => i.name),
        unorderedEquals(['a.jpg', 'b.JPEG', 'c.png', 'd.webp', 'e.bmp']),
      );
      expect((await service.scan(temp.path, false)).items, hasLength(5));
    },
  );

  test('stage preserves source extension and enforces input cap', () async {
    final source = File('${temp.path}/picture.webp')..writeAsBytesSync([1, 2]);
    final item = ImageItem(
      id: source.path,
      handle: source.path,
      segments: ['picture.webp'],
    );
    final staged = await ImageFileService(
      android: false,
    ).stage(item, temp.path);
    expect(staged, endsWith('source.webp'));
    expect(await File(staged).readAsBytes(), [1, 2]);
    final large = File('${temp.path}/large.png');
    final handle = await large.open(mode: FileMode.write);
    await handle.truncate(ImageFileService.maxInputBytes + 1);
    await handle.close();
    await expectLater(
      ImageFileService(android: false).stage(
        ImageItem(id: large.path, handle: large.path, segments: ['large.png']),
        temp.path,
      ),
      throwsA(UpscaleProblem.tooLarge),
    );
  });

  test('Android folder output sends separate generated name', () async {
    const channel = MethodChannel('image-files-output-test');
    String? sentName;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveToFolder') {
            sentName = call.arguments['segments'].last as String;
            return 'result.webp';
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final item = ImageItem(
      id: 'uri',
      handle: 'content://source/1',
      segments: ['sub', 'photo.png'],
    );
    final candidate = File('${temp.path}/candidate.webp')
      ..writeAsBytesSync(_signature('webp'));
    final result =
        await ImageFileService(
          androidChannel: channel,
          android: true,
        ).saveToFolder(
          'content://root',
          item,
          candidate.path,
          'photo-upscaled.webp',
        );
    expect(sentName, 'photo-upscaled.webp');
    expect(result, 'result.webp');
  });

  test('Android Save As discards picked document when cancelled', () async {
    const channel = MethodChannel('image-files-save-cancel-test');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'saveAs') return 'content://out/new.png';
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final item = ImageItem(
      id: 'uri',
      handle: 'content://source/1',
      segments: ['photo.png'],
    );
    final candidate = File('${temp.path}/candidate.png')
      ..writeAsBytesSync(_signature('png'));
    final result = await ImageFileService(
      androidChannel: channel,
      android: true,
    ).saveAs(item, candidate.path, 'photo-upscaled.png', cancelled: () => true);
    expect(result, isNull);
    expect(calls, ['saveAs', 'discardDocument']);
  });

  test(
    'WebP fallback uses PNG for both SAF paths and returns assigned name',
    () async {
      const channel = MethodChannel('gifolomora/png_documents');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      const name = 'photo-upscaled.png';
      const actual = 'photo-upscaled (1).png';
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        final args = call.arguments as Map;
        expect(args['source'], 'content://source/1');
        if (call.method == 'saveToFolder') {
          expect(args['segments'], ['sub', name]);
          expect(args['outputName'], name);
          return actual;
        }
        expect(args['name'], name);
        if (call.method == 'saveAs') return 'content://out/2';
        expect(args['uri'], 'content://out/2');
        return actual;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = ImageFileService(android: true);
      final item = ImageItem(
        id: '1',
        handle: 'content://source/1',
        segments: ['sub', 'photo.webp'],
      );
      final candidate = File('${temp.path}/result.png')
        ..writeAsBytesSync(_signature('png'));
      expect(await service.saveAs(item, candidate.path, name), actual);
      expect(
        await service.saveToFolder(
          'content://tree',
          item,
          candidate.path,
          name,
        ),
        actual,
      );
      expect(item.relativePath, 'sub/photo.webp');
      expect(calls, ['saveAs', 'writeDocument', 'saveToFolder']);
    },
  );

  test(
    'same-root and nested saves cannot change snapshot or escape root',
    () async {
      final source = File('${temp.path}/input.webp')..writeAsBytesSync([1]);
      final service = ImageFileService(android: false);
      final scan = await service.scan(temp.path, true);
      final item = scan.items.single;
      final path = File('${temp.path}/result.png')
        ..writeAsBytesSync(_signature('png'));
      for (final root in [temp.path, '${temp.path}/nested']) {
        for (var i = 0; i < 2; i++) {
          final dest = await service.saveToFolder(
            root,
            item,
            path.path,
            'input-upscaled.png',
          );
          expect(
            dest,
            endsWith(i == 0 ? 'input-upscaled.png' : 'input-upscaled (1).png'),
          );
          expect(await File(dest).readAsBytes(), _signature('png'));
        }
      }
      expect(scan.items, hasLength(1));
      expect(await source.readAsBytes(), [1]);
      await expectLater(
        service.saveToFolder(temp.path, item, path.path, '../escape.png'),
        throwsA(UpscaleProblem.access),
      );
    },
  );
}
