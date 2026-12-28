import 'dart:typed_data';

import 'package:archive/archive.dart';

class PngChunk {
  const PngChunk(this.type, this.data);
  final String type;
  final Uint8List data;
}

class PngContainer {
  PngContainer._(this.bytes, this.chunks);

  static const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  static const maxBytes = 32 * 1024 * 1024;
  static const maxPixels = 8 * 1024 * 1024;
  static const maxInflatedBytes = 64 * 1024 * 1024;

  final Uint8List bytes;
  final List<PngChunk> chunks;
  int get width => _u32(chunks.first.data, 0);
  int get height => _u32(chunks.first.data, 4);
  int get bitDepth => chunks.first.data[8];
  int get colorType => chunks.first.data[9];
  bool get animated => chunks.any((c) => c.type == 'acTL');
  bool get hasOrientation => chunks.any((c) => c.type == 'eXIf');

  /// Color and physical metadata safe to copy to a newly indexed PNG.
  /// Returns null when metadata requires lossless encoding.
  List<PngChunk>? get paletteMetadata {
    final result = <PngChunk>[];
    var seenSrgb = false, seenGamma = false, seenPhys = false;
    var seenPlte = false, seenIdat = false;
    for (final chunk in chunks) {
      switch (chunk.type) {
        case 'PLTE':
          seenPlte = true;
          break;
        case 'IDAT':
          seenIdat = true;
          break;
        case 'sRGB':
          if (seenSrgb ||
              seenPlte ||
              seenIdat ||
              (colorType != 2 && colorType != 6) ||
              chunk.data.length != 1 ||
              chunk.data[0] > 3) {
            return null;
          }
          seenSrgb = true;
          result.add(chunk);
          break;
        case 'gAMA':
          if (seenGamma ||
              seenPlte ||
              seenIdat ||
              chunk.data.length != 4 ||
              _u32(chunk.data, 0) != 45455) {
            return null;
          }
          seenGamma = true;
          result.add(chunk);
          break;
        case 'pHYs':
          if (seenPhys ||
              seenIdat ||
              chunk.data.length != 9 ||
              chunk.data[8] > 1) {
            return null;
          }
          seenPhys = true;
          result.add(chunk);
          break;
        case 'iCCP' || 'cHRM' || 'cICP' || 'mDCV' || 'cLLI':
          return null;
      }
    }
    if (seenGamma && !seenSrgb) return null;
    return result;
  }

  static PngContainer parse(Uint8List bytes) {
    if (bytes.length > maxBytes) throw const PngContainerException.tooLarge();
    if (bytes.length < 20 || !_same(bytes, 0, signature)) {
      throw const PngContainerException.invalid();
    }
    final chunks = <PngChunk>[];
    var offset = 8;
    var sawEnd = false;
    var sawIdat = false;
    var idatEnded = false;
    var sawPlte = false;
    var sawTrns = false;
    while (offset < bytes.length) {
      if (bytes.length - offset < 12) {
        throw const PngContainerException.invalid();
      }
      final length = _u32(bytes, offset);
      if (length > bytes.length - offset - 12) {
        throw const PngContainerException.invalid();
      }
      final typeBytes = Uint8List.sublistView(bytes, offset + 4, offset + 8);
      final type = String.fromCharCodes(typeBytes);
      if (chunks.length >= 4096 || (chunks.isNotEmpty && type == 'IHDR')) {
        throw const PngContainerException.invalid();
      }
      if (chunks.isEmpty && (type != 'IHDR' || length != 13)) {
        throw const PngContainerException.invalid();
      }
      if (!RegExp(r'^[A-Za-z]{4}$').hasMatch(type)) {
        throw const PngContainerException.invalid();
      }
      if ((typeBytes[2] & 0x20) != 0) {
        throw const PngContainerException.invalid();
      }
      final data = Uint8List.sublistView(
        bytes,
        offset + 8,
        offset + 8 + length,
      );
      final expected = _u32(bytes, offset + 8 + length);
      final crcInput = Uint8List.sublistView(
        bytes,
        offset + 4,
        offset + 8 + length,
      );
      if (getCrc32(crcInput) != expected) {
        throw const PngContainerException.invalid();
      }
      if (type == 'IDAT') {
        if (idatEnded) throw const PngContainerException.invalid();
        sawIdat = true;
      } else if (sawIdat && type != 'IEND') {
        idatEnded = true;
      }
      if (type == 'PLTE') {
        if (sawPlte ||
            sawTrns ||
            sawIdat ||
            length == 0 ||
            length > 768 ||
            length % 3 != 0) {
          throw const PngContainerException.invalid();
        }
        sawPlte = true;
      }
      if (type == 'tRNS') {
        if (sawTrns ||
            sawIdat ||
            length == 0 ||
            ![0, 2, 3].contains(chunks.first.data[9]) ||
            (chunks.first.data[9] == 3 && !sawPlte)) {
          throw const PngContainerException.invalid();
        }
        sawTrns = true;
      }
      if (_isCritical(type) &&
          !['IHDR', 'PLTE', 'IDAT', 'IEND'].contains(type)) {
        throw const PngContainerException.invalid();
      }
      chunks.add(PngChunk(type, data));
      offset += length + 12;
      if (type == 'IEND') {
        if (length != 0 || offset != bytes.length) {
          throw const PngContainerException.invalid();
        }
        sawEnd = true;
        break;
      }
    }
    if (!sawEnd ||
        chunks.isEmpty ||
        chunks.first.type != 'IHDR' ||
        chunks.first.data.length != 13 ||
        !sawIdat) {
      throw const PngContainerException.invalid();
    }
    final result = PngContainer._(bytes, chunks);
    final ihdr = chunks.first.data;
    final w = result.width, h = result.height;
    final depth = result.bitDepth, color = result.colorType;
    final validDepth = switch (color) {
      0 => [1, 2, 4, 8, 16].contains(depth),
      2 => [8, 16].contains(depth),
      3 => [1, 2, 4, 8].contains(depth),
      4 || 6 => [8, 16].contains(depth),
      _ => false,
    };
    if (w == 0 ||
        h == 0 ||
        !validDepth ||
        ihdr[10] != 0 ||
        ihdr[11] != 0 ||
        ihdr[12] > 1) {
      throw const PngContainerException.invalid();
    }
    if (w > maxPixels || h > maxPixels || w > maxPixels ~/ h) {
      throw const PngContainerException.tooLarge();
    }
    if ((color == 3 && !sawPlte) ||
        (sawPlte && (color == 0 || color == 4)) ||
        (chunks.where((c) => c.type == 'PLTE').isNotEmpty &&
            color == 3 &&
            chunks.firstWhere((c) => c.type == 'PLTE').data.length ~/ 3 >
                (1 << depth))) {
      throw const PngContainerException.invalid();
    }
    final transparencyChunks = chunks.where((c) => c.type == 'tRNS');
    final transparency = transparencyChunks.isEmpty
        ? null
        : transparencyChunks.first;
    if (transparency != null &&
        ((color == 0 && transparency.data.length != 2) ||
            (color == 2 && transparency.data.length != 6) ||
            (color == 3 &&
                (transparency.data.length >
                    chunks.firstWhere((c) => c.type == 'PLTE').data.length ~/
                        3)))) {
      throw const PngContainerException.invalid();
    }
    return result;
  }

  Uint8List joinedIdat() {
    final idatChunks = chunks.where((c) => c.type == 'IDAT').toList();
    if (idatChunks.length == 1) return idatChunks.single.data;
    final length = idatChunks.fold<int>(0, (n, c) => n + c.data.length);
    if (length > maxBytes) throw const PngContainerException.tooLarge();
    final out = Uint8List(length);
    var offset = 0;
    for (final chunk in idatChunks) {
      out.setRange(offset, offset + chunk.data.length, chunk.data);
      offset += chunk.data.length;
    }
    return out;
  }

  Uint8List safeDecodeBytes() {
    final out = BytesBuilder(copy: false)..add(signature);
    for (final chunk in chunks) {
      if (['IHDR', 'PLTE', 'tRNS', 'IDAT', 'IEND'].contains(chunk.type)) {
        out.add(_writeChunk(chunk.type, chunk.data));
      }
    }
    return out.toBytes();
  }

  Uint8List rebuild(Uint8List compressed) {
    final out = BytesBuilder(copy: false)..add(signature);
    var inserted = false;
    for (final chunk in chunks) {
      if (chunk.type == 'IDAT') {
        if (!inserted) {
          out.add(_writeChunk('IDAT', compressed));
          inserted = true;
        }
      } else if (_keepAfterIdatChange(chunk.type)) {
        out.add(_writeChunk(chunk.type, chunk.data));
      }
    }
    return out.toBytes();
  }

  /// Returns the exact output length of [rebuild] without allocating chunks.
  int rebuiltLength(Uint8List compressed) {
    var length = signature.length;
    var inserted = false;
    for (final chunk in chunks) {
      if (chunk.type == 'IDAT') {
        if (!inserted) {
          length += 12 + compressed.length;
          inserted = true;
        }
      } else if (_keepAfterIdatChange(chunk.type)) {
        length += 12 + chunk.data.length;
      }
    }
    return length;
  }

  static Uint8List writeChunk(String type, Uint8List data) =>
      _writeChunk(type, data);

  static Uint8List _writeChunk(String type, Uint8List data) {
    final typeBytes = Uint8List.fromList(type.codeUnits);
    final out = Uint8List(12 + data.length);
    put32(out, 0, data.length);
    out.setRange(4, 8, typeBytes);
    out.setRange(8, 8 + data.length, data);
    put32(
      out,
      8 + data.length,
      getCrc32(Uint8List.sublistView(out, 4, 8 + data.length)),
    );
    return out;
  }

  static int _u32(List<int> bytes, int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
  static void put32(List<int> bytes, int offset, int value) {
    bytes[offset] = value >> 24;
    bytes[offset + 1] = value >> 16;
    bytes[offset + 2] = value >> 8;
    bytes[offset + 3] = value;
  }

  static bool _same(List<int> bytes, int offset, List<int> expected) {
    for (var i = 0; i < expected.length; i++) {
      if (bytes[offset + i] != expected[i]) return false;
    }
    return true;
  }

  static bool _isCritical(String type) => (type.codeUnitAt(0) & 0x20) == 0;
  static bool _keepAfterIdatChange(String type) {
    // Retain known rendering metadata and ancillary chunks marked safe to copy.
    if ([
      'IHDR',
      'PLTE',
      'IEND',
      'tRNS',
      'sRGB',
      'gAMA',
      'cHRM',
      'iCCP',
      'eXIf',
      'pHYs',
      'bKGD',
      'sBIT',
      'cICP',
      'mDCV',
      'cLLI',
    ].contains(type)) {
      return true;
    }
    return (type.codeUnitAt(0) & 0x20) != 0 && (type.codeUnitAt(3) & 0x20) != 0;
  }
}

class PngContainerException implements Exception {
  const PngContainerException.invalid() : tooLarge = false;
  const PngContainerException.tooLarge() : tooLarge = true;
  final bool tooLarge;
}
