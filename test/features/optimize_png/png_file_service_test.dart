import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/png_file_service.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late PngFileService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('png-files-');
    service = PngFileService();
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  Future<File> put(String relative, List<int> bytes) async {
    final file = File('${temp.path}${Platform.pathSeparator}$relative');
    await file.parent.create(recursive: true);
    return file..writeAsBytesSync(bytes);
  }

  test(
    'folder scan filters case-insensitively and respects recursion',
    () async {
      await put('z.PNG', [1]);
      await put('ignore.jpg', [2]);
      await put('inner/a.png', [3]);

      final flat = await service.scan(temp.path, false);
      final nested = await service.scan(temp.path, true);

      expect(flat.items.map((i) => i.name), ['z.PNG']);
      expect(nested.items.map((i) => i.relativePath), ['inner/a.png', 'z.PNG']);
    },
  );

  test('stage snapshots source and enforces byte limit', () async {
    final file = await put('source.png', [1, 2, 3]);
    final item = PngItem(
      id: file.path,
      handle: file.path,
      segments: ['source.png'],
    );
    final job = await Directory('${temp.path}/job').create();
    final staged = await service.stage(item, job.path);
    await file.writeAsBytes([4]);
    expect(await File(staged).readAsBytes(), [1, 2, 3]);

    final tooBig = File('${temp.path}/large.png');
    await tooBig.writeAsBytes(List.filled(PngFileService.maxInputBytes + 1, 0));
    final largeItem = PngItem(
      id: tooBig.path,
      handle: tooBig.path,
      segments: ['large.png'],
    );
    await expectLater(
      service.stage(largeItem, job.path),
      throwsA(PngProblem.tooLarge),
    );
  });

  test(
    'same-folder output gets collision suffix, preserves source and bytes',
    () async {
      final source = await put('original.png', [1, 2, 3]);
      final candidate = await put('candidate.png', [8, 9]);
      final item = PngItem(
        id: source.path,
        handle: source.path,
        segments: ['original.png'],
      );

      final destination = await service.saveToFolder(
        temp.path,
        item,
        candidate.path,
      );

      expect(destination, endsWith('original (1).png'));
      expect(await source.readAsBytes(), [1, 2, 3]);
      expect(await File(destination).readAsBytes(), [8, 9]);
    },
  );

  test(
    'nested destination mirrors relative folders and suffixes existing names',
    () async {
      final source = await put('tree/sub/a.png', [1]);
      final candidate = await put('candidate.png', [7]);
      final output = await Directory('${temp.path}/out').create();
      await put('out/sub/a.png', [2]);
      final item = PngItem(
        id: source.path,
        handle: source.path,
        segments: ['sub', 'a.png'],
      );

      final destination = await service.saveToFolder(
        output.path,
        item,
        candidate.path,
      );

      expect(destination, endsWith('sub${Platform.pathSeparator}a (1).png'));
      expect(await File(destination).readAsBytes(), [7]);
    },
  );

  test('destination inside regular file reports access failure', () async {
    final source = await put('tree/a.png', [1]);
    final candidate = await put('candidate.png', [7]);
    final badRoot = await put('not-a-folder', [0]);
    final item = PngItem(
      id: source.path,
      handle: source.path,
      segments: ['nested', 'a.png'],
    );

    await expectLater(
      service.saveToFolder(badRoot.path, item, candidate.path),
      throwsA(PngProblem.access),
    );
  });

  test(
    'Android channel picker cancellation returns null on injected channel',
    () async {
      const channel = MethodChannel('png-files-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final androidService = PngFileService(
        androidChannel: channel,
        android: true,
      );

      expect(await androidService.pickFiles(), isNull);
      expect(await androidService.pickFolder(), isNull);
      expect(await androidService.pickDestination(), isNull);
    },
  );

  test(
    'injected Android channel stages, scans, and returns saved URI',
    () async {
      const channel = MethodChannel('png-files-operations-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'stage':
                await File(
                  call.arguments['path'] as String,
                ).writeAsBytes([1, 2]);
                return null;
              case 'scan':
                return [
                  {
                    'id': 'content://doc/1',
                    'uri': 'content://doc/1',
                    'segments': ['A.PNG'],
                  },
                ];
              case 'saveToFolder':
                return 'content://out/actual-name.png';
              default:
                return null;
            }
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final androidService = PngFileService(
        androidChannel: channel,
        android: true,
      );
      final selection = await androidService.scan('content://tree/root', true);
      final staged = await androidService.stage(
        selection.items.single,
        temp.path,
      );
      final result = await androidService.saveToFolder(
        'content://out',
        selection.items.single,
        staged,
      );

      expect(selection.items.single.name, 'A.PNG');
      expect(await File(staged).readAsBytes(), [1, 2]);
      expect(result, 'content://out/actual-name.png');
    },
  );

  test(
    'desktop selection deduplicates paths and exports flat with suffixes',
    () async {
      final first = await put('left/same.png', [1]);
      final second = await put('right/same.png', [2]);
      final fake = _FakeFilePicker()
        ..picked = FilePickerResult([
          PlatformFile(name: 'same.png', size: 1, path: first.path),
          PlatformFile(name: 'same.png', size: 1, path: first.path),
          PlatformFile(name: 'same.png', size: 1, path: second.path),
        ]);
      FilePicker.platform = fake;

      final selection = await PngFileService().pickFiles();
      final candidate = await put('candidate.png', [9]);
      final output = await Directory('${temp.path}/output').create();
      final saved = <String>[];
      for (final item in selection!.items) {
        saved.add(
          await PngFileService().saveToFolder(
            output.path,
            item,
            candidate.path,
          ),
        );
      }

      expect(selection.items, hasLength(2));
      expect(saved.map((path) => path.split(Platform.pathSeparator).last), [
        'same.png',
        'same (1).png',
      ]);
      expect(await File(saved[0]).readAsBytes(), [9]);
      expect(await File(saved[1]).readAsBytes(), [9]);
    },
  );

  test(
    'desktop Save As honors overwrite confirmation, writes and cancels',
    () async {
      final source = await put('input.png', [1, 2]);
      final candidate = await put('candidate.png', [3]);
      final fake = _FakeFilePicker();
      FilePicker.platform = fake;
      final item = PngItem(
        id: source.path,
        handle: source.path,
        segments: ['input.png'],
      );
      final target = await put('already.png', [8]);
      fake.savePath = target.path;

      final replaced = await PngFileService().saveAs(item, candidate.path);
      expect(replaced, target.path);
      expect(fake.suggestedName, 'input-optimised.png');
      expect(await target.readAsBytes(), [3]);

      fake.savePath = source.path;
      await expectLater(
        PngFileService().saveAs(item, candidate.path),
        throwsA(PngProblem.access),
      );
      expect(await source.readAsBytes(), [1, 2]);

      fake.savePath = '${temp.path}/new-output.png';
      final destination = await PngFileService().saveAs(item, candidate.path);
      expect(destination, fake.savePath);
      expect(await File(destination!).readAsBytes(), [3]);

      fake.savePath = null;
      expect(await PngFileService().saveAs(item, candidate.path), isNull);
    },
  );
}

class _FakeFilePicker extends FilePicker {
  FilePickerResult? picked;
  String? savePath;
  String? suggestedName;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => picked;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    List<int>? bytes,
    bool lockParentWindow = false,
  }) async {
    suggestedName = fileName;
    return savePath;
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => null;
}
