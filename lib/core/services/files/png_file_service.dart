import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../features/optimize_png/model/png_models.dart';
import '../../../features/upscale_image/model/upscale_models.dart';
import 'image_file_service.dart';

/// PNG-specific compatibility adapter over shared image file handling.
class PngFileService {
  PngFileService({MethodChannel? androidChannel, bool? android})
    : _images = ImageFileService(
        androidChannel: androidChannel,
        android: android,
        allowedExtensions: const ['png'],
        verifyOutput: false,
      );

  static const int maxInputBytes = ImageFileService.maxInputBytes;
  final ImageFileService _images;

  Future<PngSelection?> pickFiles() async =>
      _translate(() => _images.pickFiles());
  PngSelection fromDroppedPaths(Iterable<String> paths) =>
      _images.fromDroppedPaths(paths);
  Future<PngSelection?> pickFolder() async =>
      _translate(() => _images.pickFolder());
  Future<PngSelection> scan(String root, bool recursive) async =>
      _translate(() => _images.scan(root, recursive));
  Future<String?> pickDestination() async =>
      _translate(() => _images.pickDestination());
  Future<String> stage(PngItem item, String jobDir) async =>
      _translate(() => _images.stage(item, jobDir));

  Future<String?> saveAs(PngItem item, String path) async => _translate(
    () => _images.saveAs(
      item,
      path,
      '${p.basenameWithoutExtension(item.name)}-optimised.png',
    ),
  );

  Future<String> saveToFolder(String root, PngItem item, String path) async =>
      _translate(() => _images.saveToFolder(root, item, path, item.name));

  Future<T> _translate<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on UpscaleProblem catch (problem) {
      if (problem == UpscaleProblem.tooLarge) throw PngProblem.tooLarge;
      throw PngProblem.access;
    } on PlatformException {
      throw PngProblem.access;
    }
  }
}
