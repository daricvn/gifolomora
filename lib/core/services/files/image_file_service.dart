import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../features/upscale_image/model/upscale_models.dart';

/// Selection, staging and collision-safe output for still image processing.
class ImageFileService {
  ImageFileService({
    MethodChannel? androidChannel,
    bool? android,
    this.verifyOutput = true,
    List<String> allowedExtensions = const [
      'jpg',
      'jpeg',
      'png',
      'webp',
      'bmp',
    ],
  }) : _android =
           androidChannel ?? const MethodChannel('gifolomora/png_documents'),
       _androidOverride = android,
       _extensions = allowedExtensions
           .map((e) => '.${e.toLowerCase().replaceFirst('.', '')}')
           .toSet();

  static const int maxInputBytes = maxImageInputBytes;
  static int _replaceSequence = 0;
  final MethodChannel _android;
  final bool? _androidOverride;
  final bool verifyOutput;
  final Set<String> _extensions;
  bool get _isAndroid => _androidOverride ?? (!kIsWeb && Platform.isAndroid);

  Future<ImageSelection?> pickFiles() async {
    if (_isAndroid) {
      final rows = await _android.invokeListMethod<Map<dynamic, dynamic>>(
        'pickFiles',
        {'extensions': _extensions.map((e) => e.substring(1)).toList()},
      );
      if (rows == null) return null;
      final items = rows
          .map((row) {
            final handle = row['uri'] as String;
            return ImageItem(
              id: handle,
              handle: handle,
              segments: [row['name'] as String],
            );
          })
          .where((item) => _isImage(item.name))
          .toList();
      return ImageSelection.files(_unique(items));
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: _extensions.map((e) => e.substring(1)).toList(),
      allowMultiple: true,
      withData: false,
    );
    if (result == null) return null;
    final items = result.files
        .where((f) => f.path != null && _isImage(f.name))
        .map((f) {
          final path = p.normalize(f.path!);
          return ImageItem(
            id: p.normalize(p.absolute(path)),
            handle: path,
            segments: [p.basename(path)],
          );
        });
    return ImageSelection.files(_unique(items.toList()));
  }

  ImageSelection fromDroppedPaths(Iterable<String> paths) {
    final items = paths.where(_isImage).map((path) {
      final normalized = p.normalize(path);
      return ImageItem(
        id: p.normalize(p.absolute(normalized)),
        handle: normalized,
        segments: [p.basename(normalized)],
      );
    }).toList();
    return ImageSelection.files(_unique(items));
  }

  Future<ImageSelection?> pickFolder() async {
    final root = _isAndroid
        ? await _android.invokeMethod<String>('pickFolder')
        : await FilePicker.platform.getDirectoryPath();
    if (root == null) return null;
    return scan(root, false);
  }

  Future<ImageSelection> scan(String root, bool recursive) async {
    if (_isAndroid) {
      final raw = await _android
          .invokeListMethod<Map<dynamic, dynamic>>('scan', {
            'root': root,
            'recursive': recursive,
            'extensions': _extensions.map((e) => e.substring(1)).toList(),
          });
      if (raw == null) throw UpscaleProblem.access;
      final items = raw.map((entry) {
        final segments = (entry['segments'] as List).cast<String>();
        return ImageItem(
          id: entry['id'] as String,
          handle: entry['uri'] as String,
          segments: segments,
        );
      }).toList();
      return ImageSelection.folder(root, _unique(items), recursive: recursive);
    }
    final dir = Directory(root);
    if (!await dir.exists()) throw UpscaleProblem.access;
    final items = <ImageItem>[];
    final visited = <String>{};
    Future<void> walk(Directory current, List<String> parent) async {
      final canonical = await current.resolveSymbolicLinks();
      if (!visited.add(canonical)) return;
      await for (final entity in current.list(followLinks: false)) {
        if (entity is Link) continue;
        final name = p.basename(entity.path);
        if (entity is File && _isImage(name)) {
          final segments = [...parent, name];
          final id = p.normalize(p.absolute(entity.path));
          items.add(ImageItem(id: id, handle: entity.path, segments: segments));
        } else if (recursive && entity is Directory) {
          await walk(entity, [...parent, name]);
        }
      }
    }

    await walk(dir, const []);
    items.sort(
      (a, b) =>
          a.relativePath.toLowerCase().compareTo(b.relativePath.toLowerCase()),
    );
    return ImageSelection.folder(root, _unique(items), recursive: recursive);
  }

  Future<String?> pickDestination() async => _isAndroid
      ? _android.invokeMethod<String>('pickDestination')
      : FilePicker.platform.getDirectoryPath();

  Future<String> stage(ImageItem item, String jobDir) async {
    final out = p.join(jobDir, 'source${p.extension(item.name)}');
    if (!_isAndroid && p.equals(p.absolute(out), p.absolute(item.handle))) {
      throw UpscaleProblem.access;
    }
    try {
      if (_isAndroid) {
        await _android.invokeMethod<void>('stage', {
          'uri': item.handle,
          'path': out,
          'limit': maxInputBytes,
        });
      } else {
        if (await FileSystemEntity.type(item.handle, followLinks: false) !=
            FileSystemEntityType.file) {
          throw UpscaleProblem.access;
        }
        final source = File(item.handle);
        final size = await source.length();
        if (size > maxInputBytes) throw UpscaleProblem.tooLarge;
        await _copyExclusive(source, File(out), limit: maxInputBytes);
      }
      final size = await File(out).length();
      if (size > maxInputBytes) {
        await File(out).delete();
        throw UpscaleProblem.tooLarge;
      }
      return out;
    } on PlatformException catch (e) {
      if (e.code == 'too_large') throw UpscaleProblem.tooLarge;
      throw UpscaleProblem.access;
    } catch (e) {
      if (e is UpscaleProblem) rethrow;
      throw UpscaleProblem.access;
    }
  }

  Future<String?> saveAs(
    ImageItem item,
    String path,
    String outputName, {
    bool Function()? cancelled,
  }) async {
    _checkOutputName(outputName);
    if (verifyOutput) await _verifyEncodedFile(path, p.extension(outputName));
    if (_isAndroid) {
      try {
        final destination = await _android.invokeMethod<String>('saveAs', {
          'name': outputName,
          'path': path,
          'source': item.handle,
        });
        if (destination == null) return null;
        if (cancelled?.call() ?? false) {
          await _android.invokeMethod<void>('discardDocument', {
            'uri': destination,
            'source': item.handle,
          });
          return null;
        }
        final actualName = await _android.invokeMethod<String>(
          'writeDocument',
          {
            'uri': destination,
            'path': path,
            'source': item.handle,
            'name': outputName,
          },
        );
        if (actualName == null) throw UpscaleProblem.access;
        if (verifyOutput) _checkProviderName(actualName, outputName);
        return actualName;
      } on PlatformException {
        throw UpscaleProblem.access;
      }
    }
    final target = await FilePicker.platform.saveFile(
      fileName: outputName,
      type: FileType.custom,
      allowedExtensions: [p.extension(outputName).substring(1)],
    );
    if (target == null) return null;
    if (cancelled?.call() ?? false) return null;
    try {
      final expectedExtension = p.extension(outputName).toLowerCase();
      final selectedExtension = p.extension(target).toLowerCase();
      const jpeg = {'.jpg', '.jpeg'};
      final jpgAlias =
          jpeg.contains(expectedExtension) && jpeg.contains(selectedExtension);
      if (selectedExtension != expectedExtension && !jpgAlias) {
        throw UpscaleProblem.access;
      }
      var sameAsSource = p.equals(
        p.normalize(p.absolute(target)),
        p.normalize(p.absolute(item.handle)),
      );
      if (!sameAsSource) {
        try {
          sameAsSource = await FileSystemEntity.identical(target, item.handle);
        } on FileSystemException {
          sameAsSource = false;
        }
      }
      if (sameAsSource) {
        throw UpscaleProblem.access;
      }
      // The native Save As dialog owns overwrite confirmation. Once it
      // returns a path, honour the user's choice by replacing that file.
      if (cancelled?.call() ?? false) return null;
      await _copyReplacing(File(path), File(target));
    } on UpscaleProblem {
      rethrow;
    } on FileSystemException {
      throw UpscaleProblem.access;
    }
    return target;
  }

  Future<String> saveToFolder(
    String root,
    ImageItem item,
    String path,
    String outputName,
  ) async {
    _checkOutputName(outputName);
    if (verifyOutput) await _verifyEncodedFile(path, p.extension(outputName));
    if (_isAndroid) {
      try {
        final actualName = await _android.invokeMethod<String>('saveToFolder', {
          'root': root,
          'segments': [
            ...item.segments.take(item.segments.length - 1),
            outputName,
          ],
          'path': path,
          'source': item.handle,
          'outputName': outputName,
        });
        if (actualName == null) throw UpscaleProblem.access;
        if (verifyOutput) _checkProviderName(actualName, outputName);
        return actualName;
      } on PlatformException {
        throw UpscaleProblem.access;
      }
    }
    final rootPath = p.normalize(p.absolute(root));
    final segments = [
      ...item.segments.take(item.segments.length - 1),
      outputName,
    ];
    final directory = p.joinAll([
      rootPath,
      ...segments.take(segments.length - 1),
    ]);
    await _createSafeDirectories(rootPath, segments.take(segments.length - 1));
    final ext = p.extension(outputName);
    final stem = p.basenameWithoutExtension(outputName);
    var index = 0;
    while (true) {
      final name = index == 0 ? outputName : '$stem ($index)$ext';
      final dest = File(p.join(directory, name));
      try {
        await _copyExclusive(File(path), dest);
        return dest.path;
      } on _DestinationExists {
        index++;
      } on FileSystemException {
        throw UpscaleProblem.access;
      }
    }
  }

  bool _isImage(String name) =>
      _extensions.contains(p.extension(name).toLowerCase());

  void _checkProviderName(String actualName, String expectedName) {
    if (!isSafeImageSegment(actualName) || !_isImage(actualName)) {
      throw UpscaleProblem.access;
    }
    String extension(String name) {
      final value = p.extension(name).toLowerCase();
      return value == '.jpeg' ? '.jpg' : value;
    }

    if (extension(actualName) != extension(expectedName)) {
      throw UpscaleProblem.access;
    }
  }

  Future<void> _verifyEncodedFile(
    String path,
    String requestedExtension,
  ) async {
    final extension = requestedExtension.toLowerCase();
    final file = File(path);
    try {
      if (!await file.exists() || await file.length() < 12) {
        throw UpscaleProblem.verification;
      }
      final header = await file
          .openRead(0, 12)
          .expand((chunk) => chunk)
          .toList();
      final matches = switch (extension) {
        '.jpg' || '.jpeg' =>
          header.length >= 3 &&
              header[0] == 0xff &&
              header[1] == 0xd8 &&
              header[2] == 0xff,
        '.png' =>
          header.length >= 8 &&
              header[0] == 0x89 &&
              header[1] == 0x50 &&
              header[2] == 0x4e &&
              header[3] == 0x47 &&
              header[4] == 0x0d &&
              header[5] == 0x0a &&
              header[6] == 0x1a &&
              header[7] == 0x0a,
        '.webp' =>
          header.length >= 12 &&
              String.fromCharCodes(header.take(4)) == 'RIFF' &&
              String.fromCharCodes(header.skip(8).take(4)) == 'WEBP',
        '.bmp' => header.length >= 2 && header[0] == 0x42 && header[1] == 0x4d,
        _ => false,
      };
      if (!matches) throw UpscaleProblem.verification;
    } on UpscaleProblem {
      rethrow;
    } on FileSystemException {
      throw UpscaleProblem.access;
    }
  }

  void _checkOutputName(String name) {
    if (!isSafeImageSegment(name) || !_isImage(name)) {
      throw UpscaleProblem.access;
    }
  }

  static List<ImageItem> _unique(List<ImageItem> items) {
    final byId = <String, ImageItem>{};
    for (final item in items) {
      final key = Platform.isWindows ? item.id.toLowerCase() : item.id;
      byId.putIfAbsent(key, () => item);
    }
    return byId.values.toList();
  }

  static Future<void> _copyExclusive(
    File source,
    File destination, {
    int? limit,
  }) async {
    await destination.parent.create(recursive: true);
    try {
      await destination.create(exclusive: true);
    } on FileSystemException catch (e) {
      if ({17, 80, 183}.contains(e.osError?.errorCode)) {
        throw _DestinationExists();
      }
      rethrow;
    }
    RandomAccessFile? output;
    try {
      output = await destination.open(mode: FileMode.writeOnly);
      var total = 0;
      await for (final chunk in source.openRead()) {
        total += chunk.length;
        if (limit != null && total > limit) throw UpscaleProblem.tooLarge;
        await output.writeFrom(chunk);
      }
      await output.flush();
      await output.close();
      output = null;
    } catch (_) {
      try {
        await output?.close();
      } catch (_) {}
      await destination.delete().catchError((_) => destination);
      rethrow;
    }
  }

  static Future<void> _copyReplacing(File source, File destination) async {
    await destination.parent.create(recursive: true);
    final suffix =
        '${DateTime.now().microsecondsSinceEpoch}_${_replaceSequence++}';
    final temporary = File('${destination.path}.$suffix.tmp');
    final backup = File('${destination.path}.$suffix.bak');
    var backedUp = false;
    var staged = false;
    try {
      await _copyExclusive(source, temporary);
      staged = true;
      if (await destination.exists()) {
        await destination.rename(backup.path);
        backedUp = true;
      }
      await temporary.rename(destination.path);
      if (backedUp) await backup.delete();
    } catch (_) {
      if (backedUp && !await destination.exists() && await backup.exists()) {
        await backup.rename(destination.path);
      }
      if (staged && await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  static Future<void> _createSafeDirectories(
    String root,
    Iterable<String> children,
  ) async {
    var current = root;
    for (final part in children) {
      current = p.join(current, part);
      final kind = await FileSystemEntity.type(current, followLinks: false);
      if (kind == FileSystemEntityType.link) throw UpscaleProblem.access;
      if (kind == FileSystemEntityType.notFound) {
        try {
          await Directory(current).create();
        } on FileSystemException {
          throw UpscaleProblem.access;
        }
      } else if (kind != FileSystemEntityType.directory) {
        throw UpscaleProblem.access;
      }
    }
  }
}

class _DestinationExists implements Exception {}
