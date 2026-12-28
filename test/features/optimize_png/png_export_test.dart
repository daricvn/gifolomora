import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/png_file_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/optimize_png/controller/optimize_png_controller.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

// Only the dialogs are scripted. Scan, stage, isolate, write and clean are real.
class _FolderPickers extends PngFileService {
  _FolderPickers(this.root);
  final String root;

  @override
  Future<PngSelection> pickFolder() => scan(root, false);

  @override
  Future<String> pickDestination() async => root;
}

class _Temp extends TempFileService {
  _Temp(this.root);
  final String root;

  @override
  Future<String> createJobDir({String? baseDirOverride}) =>
      super.createJobDir(baseDirOverride: root);
}

void main() {
  test(
    'recursive same-folder export reconciles disk and report, preserving originals',
    () async {
      final tmp = await Directory.systemTemp.createTemp('png_export_');
      addTearDown(() => tmp.delete(recursive: true));
      final folder = await Directory(p.join(tmp.path, 'photos')).create();
      final nested = await Directory(p.join(folder.path, 'nested')).create();
      final source = img.Image(width: 64, height: 32, numChannels: 4);
      for (final pixel in source) {
        pixel.setRgba(100, 150, 255, pixel.x * 4);
      }
      final bytes = img.encodePng(source, level: 0);
      for (final dir in [folder, nested]) {
        await File(p.join(dir.path, 'logo.png')).writeAsBytes(bytes);
      }
      await File(p.join(nested.path, 'broken.PNG')).writeAsString('bad');
      final container = ProviderContainer(
        overrides: [
          pngFileServiceProvider.overrideWithValue(_FolderPickers(folder.path)),
          tempFileServiceProvider.overrideWithValue(_Temp(tmp.path)),
        ],
      );
      addTearDown(container.dispose);
      final provider = optimizePngControllerProvider;
      container.listen(provider, (_, _) {});
      final controller = container.read(provider.notifier);
      await controller.pickFolder();
      expect(container.read(provider).selection!.saveAs, isFalse);
      expect(container.read(provider).selection!.items, hasLength(1));
      await controller.setRecursive(true);
      await controller.run();
      final report = container.read(provider).report!;
      expect(report.results, hasLength(3));
      expect(report.count(PngStatus.failed), 1);
      expect(report.count(PngStatus.saved), 2);
      var written = 0;
      for (final dir in [folder, nested]) {
        expect(await File(p.join(dir.path, 'logo.png')).readAsBytes(), bytes);
        final output = await File(
          p.join(dir.path, 'logo (1).png'),
        ).readAsBytes();
        written += output.length;
        final decoded = img.decodePng(output)!;
        expect((decoded.width, decoded.height), (source.width, source.height));
        for (final pixel in decoded) {
          expect(pixel.a, pixel.x * 4);
        }
      }
      expect(report.writtenBytes, written);
      expect(report.savedBytes, bytes.length * 2 - written);
      expect(report.savedBytes, greaterThan(0));
      expect(await tmp.list().length, 1);
      expect(await nested.list().length, 3);
    },
  );
}
