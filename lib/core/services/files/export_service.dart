import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class ExportDestination {
  const ExportDestination({
    required this.path,
    required this.displayName,
    required this.isDocument,
  });
  final String path;
  final String displayName;
  final bool isDocument;
}

class ExportService {
  ExportService({MethodChannel? androidChannel, bool? android})
    : _androidChannel =
          androidChannel ?? const MethodChannel('gifolomora/png_documents'),
      _android = android ?? Platform.isAndroid;

  final MethodChannel _androidChannel;
  final bool _android;
  bool _saving = false;

  Future<ExportDestination?> saveGif(
    File tempFile, {
    String defaultName = 'animated.gif',
  }) => _save(tempFile, defaultName, 'gif', 'Save GIF');

  Future<ExportDestination?> saveVideo(
    File tempFile, {
    String defaultName = 'edited.mp4',
    String extension = 'mp4',
  }) => _save(tempFile, defaultName, extension, 'Save Video');

  Future<ExportDestination?> saveWebm(
    File tempFile, {
    String defaultName = 'converted.webm',
  }) => _save(tempFile, defaultName, 'webm', 'Save WebM');

  Future<ExportDestination?> _save(
    File source,
    String name,
    String extension,
    String title,
  ) async {
    if (_saving) throw StateError('Export already in progress');
    _saving = true;
    try {
      if (_android) {
        final result = await _androidChannel.invokeMapMethod<String, dynamic>(
          'exportMedia',
          {'path': source.path, 'name': name},
        );
        if (result == null) return null;
        final uri = result['uri'];
        final actualName = result['name'];
        if (uri is! String ||
            !uri.startsWith('content://') ||
            actualName is! String ||
            actualName.isEmpty) {
          throw StateError('Invalid export destination');
        }
        return ExportDestination(
          path: uri,
          displayName: actualName,
          isDocument: true,
        );
      }
      final path = await FilePicker.platform.saveFile(
        dialogTitle: title,
        fileName: name,
        type: FileType.custom,
        allowedExtensions: [extension],
      );
      if (path == null) return null;
      await source.copy(path);
      return ExportDestination(
        path: path,
        displayName: p.basename(path),
        isDocument: false,
      );
    } finally {
      _saving = false;
    }
  }

  /// Batch export: one directory picker, then every entry (temp file → desired
  /// base name, no extension) is copied in as `<name>.webm`, suffixing
  /// ` (1)`, ` (2)`… on collision. Twenty sequential saveFile dialogs is not a
  /// UX. Returns the chosen directory, or null if cancelled/already saving.
  Future<Directory?> saveWebmBatch(List<MapEntry<File, String>> items) async {
    if (_saving) return null;
    _saving = true;
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Choose export folder',
      );
      if (dirPath == null) return null;
      final used = <String>{};
      for (final entry in items) {
        var name = '${entry.value}.webm';
        var counter = 1;
        while (used.contains(name) ||
            File(p.join(dirPath, name)).existsSync()) {
          name = '${entry.value} ($counter).webm';
          counter++;
        }
        used.add(name);
        await entry.key.copy(p.join(dirPath, name));
      }
      return Directory(dirPath);
    } finally {
      _saving = false;
    }
  }
}
