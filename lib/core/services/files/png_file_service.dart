import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../features/optimize_png/model/png_models.dart';

/// Selection, staging and collision-safe output for the PNG optimizer.
class PngFileService {
  PngFileService({MethodChannel? androidChannel, bool? android})
    : _android =
          androidChannel ?? const MethodChannel('gifolomora/png_documents'),
      _androidOverride = android;

  static const int maxInputBytes = 32 * 1024 * 1024;
  static int _replaceSequence = 0;
  final MethodChannel _android;
  final bool? _androidOverride;
  bool get _isAndroid => _androidOverride ?? (!kIsWeb && Platform.isAndroid);

  Future<PngSelection?> pickFiles() async {
    if (_isAndroid) {
      final rows = await _android.invokeListMethod<Map<dynamic, dynamic>>(
        'pickFiles',
      );
      if (rows == null) return null;
      final items = rows
          .map((row) {
            final handle = row['uri'] as String;
            return PngItem(
              id: handle,
              handle: handle,
              segments: [row['name'] as String],
            );
          })
          .where((item) => _isPng(item.name))
          .toList();
      return PngSelection.files(_unique(items));
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png'],
      allowMultiple: true,
      withData: false,
    );
    if (result == null) return null;
    final items = result.files
        .where((f) => f.path != null && _isPng(f.name))
        .map((f) {
          final path = p.normalize(f.path!);
          return PngItem(
            id: p.normalize(p.absolute(path)),
            handle: path,
            segments: [p.basename(path)],
          );
        });
    return PngSelection.files(_unique(items.toList()));
  }

  PngSelection fromDroppedPaths(Iterable<String> paths) {
    final items = paths
        .where(_isPng)
        .map((path) {
          final normalized = p.normalize(path);
          return PngItem(
            id: p.normalize(p.absolute(normalized)),
            handle: normalized,
            segments: [p.basename(normalized)],
          );
        })
        .toList();
    return PngSelection.files(_unique(items));
  }

  Future<PngSelection?> pickFolder() async {
    final root = _isAndroid
        ? await _android.invokeMethod<String>('pickFolder')
        : await FilePicker.platform.getDirectoryPath();
    if (root == null) return null;
    return scan(root, false);
  }

  Future<PngSelection> scan(String root, bool recursive) async {
    if (_isAndroid) {
      final raw = await _android.invokeListMethod<Map<dynamic, dynamic>>(
        'scan',
        {'root': root, 'recursive': recursive},
      );
      if (raw == null) throw PngProblem.access;
      final items = raw.map((entry) {
        final segments = (entry['segments'] as List).cast<String>();
        return PngItem(
          id: entry['id'] as String,
          handle: entry['uri'] as String,
          segments: segments,
        );
      }).toList();
      return PngSelection.folder(root, _unique(items), recursive: recursive);
    }
    final dir = Directory(root);
    if (!await dir.exists()) throw PngProblem.access;
    final items = <PngItem>[];
    final visited = <String>{};
    Future<void> walk(Directory current, List<String> parent) async {
      final canonical = await current.resolveSymbolicLinks();
      if (!visited.add(canonical)) return;
      await for (final entity in current.list(followLinks: false)) {
        if (entity is Link) continue;
        final name = p.basename(entity.path);
        if (entity is File && _isPng(name)) {
          final segments = [...parent, name];
          final id = p.normalize(p.absolute(entity.path));
          items.add(PngItem(id: id, handle: entity.path, segments: segments));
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
    return PngSelection.folder(root, _unique(items), recursive: recursive);
  }

  Future<String?> pickDestination() async => _isAndroid
      ? _android.invokeMethod<String>('pickDestination')
      : FilePicker.platform.getDirectoryPath();

  Future<String> stage(PngItem item, String jobDir) async {
    final out = p.join(jobDir, 'source.png');
    if (!_isAndroid && p.equals(p.absolute(out), p.absolute(item.handle))) {
      throw PngProblem.access;
    }
    try {
      if (_isAndroid) {
        await _android.invokeMethod<void>('stage', {
          'uri': item.handle,
          'path': out,
          'limit': maxInputBytes,
        });
      } else {
        final source = File(item.handle);
        final size = await source.length();
        if (size > maxInputBytes) throw PngProblem.tooLarge;
        await _copyExclusive(source, File(out));
      }
      final size = await File(out).length();
      if (size > maxInputBytes) {
        await File(out).delete();
        throw PngProblem.tooLarge;
      }
      return out;
    } on PlatformException catch (e) {
      if (e.code == 'too_large') throw PngProblem.tooLarge;
      throw PngProblem.access;
    } catch (e) {
      if (e is PngProblem) rethrow;
      throw PngProblem.access;
    }
  }

  Future<String?> saveAs(PngItem item, String path) async {
    if (_isAndroid) {
      try {
        return await _android.invokeMethod<String>('saveAs', {
          'name': '${p.basenameWithoutExtension(item.name)}-optimised.png',
          'path': path,
          'source': item.handle,
        });
      } on PlatformException {
        throw PngProblem.access;
      }
    }
    final suggested = '${p.basenameWithoutExtension(item.name)}-optimised.png';
    final target = await FilePicker.platform.saveFile(
      fileName: suggested,
      type: FileType.custom,
      allowedExtensions: ['png'],
    );
    if (target == null) return null;
    try {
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
        throw PngProblem.access;
      }
      // The native Save As dialog owns overwrite confirmation. Once it
      // returns a path, honour the user's choice by replacing that file.
      await _copyReplacing(File(path), File(target));
    } on PngProblem {
      rethrow;
    } on FileSystemException {
      throw PngProblem.access;
    }
    return target;
  }

  Future<String> saveToFolder(String root, PngItem item, String path) async {
    if (_isAndroid) {
      try {
        return (await _android.invokeMethod<String>('saveToFolder', {
          'root': root,
          'segments': item.segments,
          'path': path,
          'source': item.handle,
        }))!;
      } on PlatformException {
        throw PngProblem.access;
      }
    }
    final rootPath = p.normalize(p.absolute(root));
    final segments = item.segments;
    final directory = p.joinAll([
      rootPath,
      ...segments.take(segments.length - 1),
    ]);
    await _createSafeDirectories(rootPath, segments.take(segments.length - 1));
    final ext = p.extension(item.name);
    final stem = p.basenameWithoutExtension(item.name);
    var index = 0;
    while (true) {
      final name = index == 0 ? item.name : '$stem ($index)$ext';
      final dest = File(p.join(directory, name));
      try {
        await _copyExclusive(File(path), dest);
        return dest.path;
      } on _PngDestinationExists {
        index++;
      } on FileSystemException {
        throw PngProblem.access;
      }
    }
  }

  static bool _isPng(String name) => p.extension(name).toLowerCase() == '.png';
  static List<PngItem> _unique(List<PngItem> items) {
    final byId = <String, PngItem>{};
    for (final item in items) {
      final key = Platform.isWindows ? item.id.toLowerCase() : item.id;
      byId.putIfAbsent(key, () => item);
    }
    return byId.values.toList();
  }

  static Future<void> _copyExclusive(File source, File destination) async {
    await destination.parent.create(recursive: true);
    try {
      await destination.create(exclusive: true);
    } on FileSystemException catch (e) {
      if ({17, 80, 183}.contains(e.osError?.errorCode)) {
        throw _PngDestinationExists();
      }
      rethrow;
    }
    RandomAccessFile? output;
    try {
      output = await destination.open(mode: FileMode.writeOnly);
      await for (final chunk in source.openRead()) {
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
    try {
      await _copyExclusive(source, temporary);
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
      if (await temporary.exists()) await temporary.delete();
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
      if (kind == FileSystemEntityType.link) throw PngProblem.access;
      if (kind == FileSystemEntityType.notFound) {
        try {
          await Directory(current).create();
        } on FileSystemException {
          throw PngProblem.access;
        }
      } else if (kind != FileSystemEntityType.directory) {
        throw PngProblem.access;
      }
    }
  }
}

class _PngDestinationExists implements Exception {}
