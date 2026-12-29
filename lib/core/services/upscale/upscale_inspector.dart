import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:image/image.dart' as img;

import '../../../features/upscale_image/model/upscale_models.dart';

/// Limits applied before allocating decoded pixels. Scratch estimates include
/// source, destination, and (for model runs) the native 4x image.
final class UpscaleInspection {
  const UpscaleInspection({
    required this.decoded,
    required this.size,
    required this.extension,
    required this.hasAlpha,
    required this.reducedDepth,
  });

  // Header-only skipped items never allocate a pixel buffer.
  final img.Image? decoded;
  img.Image get image => decoded!;
  final ImageSize size;
  final String extension;
  final bool hasAlpha;
  final bool reducedDepth;
}

abstract final class UpscaleInspector {
  static const maxInputBytes = maxImageInputBytes;
  static const maxSide = 16384;

  static const previewPixelLimit = 12 * 1024 * 1024;
  static const previewSideLimit = 4096;

  static int previewBudgetBytes({bool android = false}) =>
      (android ? 256 : 512) * 1024 * 1024;

  /// Conservative peak working-set estimate for the comparison route.
  static int estimatePreviewBytes({
    required ImageSize source,
    required ImageSize target,
    required bool model,
  }) {
    final sourcePixels = source.width * source.height;
    final targetPixels = target.width * target.height;
    final raw4x = model ? sourcePixels * 16 * 4 : 0;
    return sourcePixels * 8 +
        targetPixels * 24 +
        raw4x +
        (model ? 128 * 1024 * 1024 : 0);
  }

  static Future<UpscaleInspection> inspect(
    String path, {
    bool model = false,
    UpscaleSize size = const KeepOriginal(),
    bool preview = false,
    int? previewBudgetOverrideBytes,
  }) async {
    final file = File(path);
    final length = await file.length();
    if (length == 0) throw UpscaleInspectionFailure.invalid;
    if (length > maxInputBytes) throw UpscaleInspectionFailure.tooLarge;
    final free = await _freeSpace(file.parent.path);
    return Isolate.run(() {
      final bytes = file.readAsBytesSync();
      try {
        return _inspect(
          bytes,
          size,
          model,
          free,
          preview,
          previewBudgetOverrideBytes,
        );
      } on UpscaleInspectionFailure {
        rethrow;
      } on UpscaleProblem {
        rethrow;
      } catch (_) {
        throw UpscaleInspectionFailure.invalid;
      }
    });
  }

  static UpscaleInspection _inspect(
    Uint8List bytes,
    UpscaleSize size,
    bool model,
    int? free,
    bool preview,
    int? previewBudgetOverrideBytes,
  ) {
    final format = _format(bytes);
    if (format == null) throw UpscaleInspectionFailure.unsupported;
    final exif = _containerOrientation(bytes, format);
    final header = _headerSize(bytes, format);
    if (header == null || header.width <= 0 || header.height <= 0) {
      throw UpscaleInspectionFailure.invalid;
    }
    final orientation = format == 'jpg'
        ? img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1
        : exif;
    final display = orientation >= 5 && orientation <= 8
        ? ImageSize(header.height, header.width)
        : header;
    final plan = resolveUpscale(display, size);
    if (plan.skipped) {
      return UpscaleInspection(
        decoded: null,
        size: display,
        extension: format,
        hasAlpha: false,
        reducedDepth: false,
      );
    }
    if (display.longest > maxSide || (model && display.longest * 4 > 32768)) {
      throw UpscaleInspectionFailure.tooLarge;
    }

    final pixels = display.width * display.height;
    final outPixels = plan.target.width * plan.target.height;
    final depth = format == 'png' && bytes[24] == 16 ? 8 : 4;
    // Decode, orientation, PNG staging, FFmpeg planes, verification. Model
    // tiles use a fixed allowance. FFmpeg also reads a native 4x frame.
    const mib = 1024 * 1024;
    final raw4x = model ? pixels * 16 * 4 : 0;
    final working =
        bytes.length * 2 +
        pixels * (depth * 3 + 12) +
        outPixels * 12 +
        raw4x * 3 +
        (model ? 128 * mib : 0);
    final previewWorking = estimatePreviewBytes(
      source: display,
      target: plan.target,
      model: model,
    );
    final scratch =
        16 * mib + pixels * (depth + (model ? 4 : 0)) + outPixels * 5 + raw4x;
    final budget = (Platform.isAndroid ? 512 : 1536) * mib;
    if (working > budget || scratch > 1024 * mib) {
      throw UpscaleInspectionFailure.tooLarge;
    }
    if (preview &&
        (display.longest > previewSideLimit ||
            plan.target.longest > previewSideLimit ||
            outPixels > previewPixelLimit ||
            previewWorking >
                (previewBudgetOverrideBytes ??
                    previewBudgetBytes(android: Platform.isAndroid)))) {
      throw UpscaleInspectionFailure.previewTooLarge;
    }
    if (free != null && free < scratch) throw UpscaleProblem.space;

    // The JPEG decoder applies all eight transforms and clears orientation.
    // PNG eXIf and WebP EXIF need an explicit transform.
    final decoded = switch (format) {
      'jpg' => img.decodeJpg(bytes),
      'png' => img.decodePng(bytes),
      'webp' => img.decodeWebP(bytes),
      'bmp' => img.decodeBmp(bytes),
      _ => null,
    };
    if (decoded == null || decoded.numFrames != 1) {
      throw UpscaleInspectionFailure.invalid;
    }
    var oriented = decoded;
    if (format != 'jpg' && orientation >= 2 && orientation <= 8) {
      decoded.exif.imageIfd.orientation = orientation;
      oriented = img.bakeOrientation(decoded);
    }
    if (oriented.width != display.width || oriented.height != display.height) {
      throw UpscaleInspectionFailure.invalid;
    }
    oriented.exif = img.ExifData();
    final reducedDepth = oriented.bitsPerChannel > 8;
    if (reducedDepth || oriented.hasPalette || oriented.bitsPerChannel < 8) {
      oriented = oriented.convert(
        format: img.Format.uint8,
        numChannels: oriented.hasAlpha ? 4 : 3,
      );
    }
    return UpscaleInspection(
      decoded: oriented,
      size: display,
      extension: format,
      hasAlpha: oriented.hasAlpha && oriented.any((pixel) => pixel.a < 255),
      reducedDepth: reducedDepth,
    );
  }

  static Future<int?> _freeSpace(String directory) async {
    if (Platform.isAndroid) {
      return const MethodChannel(
        'gifolomora/png_documents',
      ).invokeMethod<int>('availableBytes', {'path': directory});
    }
    if (!Platform.isWindows) return null;
    final query = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetDiskFreeSpaceExW');
    return using((arena) {
      final free = arena<Uint64>();
      if (query(
            directory.toNativeUtf16(allocator: arena),
            free,
            nullptr,
            nullptr,
          ) ==
          0) {
        throw UpscaleProblem.access;
      }
      return free.value;
    });
  }

  static String? _format(List<int> b) {
    if (b.length >= 8 && b[0] == 0x89 && _ascii(b, 1, 3) == 'PNG') return 'png';
    if (b.length >= 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) {
      return 'jpg';
    }
    if (b.length >= 12 &&
        _ascii(b, 0, 4) == 'RIFF' &&
        _ascii(b, 8, 4) == 'WEBP') {
      return 'webp';
    }
    if (b.length >= 2 && b[0] == 0x42 && b[1] == 0x4d) return 'bmp';
    return null;
  }

  static ImageSize? _headerSize(List<int> b, String format) {
    if (format == 'png') {
      if (b.length < 33 ||
          _u32be(b, 4) != 0x0d0a1a0a ||
          _u32be(b, 8) != 13 ||
          _ascii(b, 12, 4) != 'IHDR') {
        return null;
      }
      return ImageSize(_u32be(b, 16), _u32be(b, 20));
    }
    if (format == 'bmp') {
      if (b.length < 26) return null;
      final height = _u32(b, 22);
      return ImageSize(
        _u32(b, 18),
        height > 0x7fffffff ? 0x100000000 - height : height,
      );
    }
    if (format == 'webp') {
      if (b.length < 30) return null;
      final kind = _ascii(b, 12, 4);
      if (kind == 'VP8X') {
        return ImageSize(
          1 + b[24] + (b[25] << 8) + (b[26] << 16),
          1 + b[27] + (b[28] << 8) + (b[29] << 16),
        );
      }
      if (kind == 'VP8 ' && b.length >= 30) {
        return ImageSize((_u16le(b, 26) & 0x3fff), (_u16le(b, 28) & 0x3fff));
      }
      if (kind == 'VP8L' && b.length >= 25 && b[20] == 0x2f) {
        final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
        return ImageSize((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
      }
      return null;
    }
    if (format == 'jpg') {
      var at = 2;
      while (at + 4 <= b.length) {
        while (at < b.length && b[at] != 0xff) {
          at++;
        }
        while (at < b.length && b[at] == 0xff) {
          at++;
        }
        if (at >= b.length) return null;
        final marker = b[at++];
        if (marker == 0xd8 ||
            marker == 0xd9 ||
            (marker >= 0xd0 && marker <= 0xd7)) {
          continue;
        }
        if (at + 2 > b.length) return null;
        final length = (b[at] << 8) | b[at + 1];
        if (length < 2 || at + length > b.length) return null;
        if ((marker >= 0xc0 && marker <= 0xc3) ||
            (marker >= 0xc5 && marker <= 0xc7) ||
            (marker >= 0xc9 && marker <= 0xcb) ||
            (marker >= 0xcd && marker <= 0xcf)) {
          if (length < 7) return null;
          return ImageSize(
            (b[at + 5] << 8) | b[at + 6],
            (b[at + 3] << 8) | b[at + 4],
          );
        }
        at += length;
      }
    }
    return null;
  }

  static int _containerOrientation(Uint8List b, String format) {
    var orientation = 1;
    void readExif(int offset, int length) {
      if (length < 8 || length > 1024 * 1024) {
        throw UpscaleInspectionFailure.invalid;
      }
      final start = _ascii(b, offset, 6) == 'Exif\x00\x00'
          ? offset + 6
          : offset;
      final block = Uint8List.sublistView(b, start, offset + length);
      orientation =
          img.ExifData.fromInputBuffer(
            img.InputBuffer(block),
          ).imageIfd.orientation ??
          1;
    }

    if (format == 'png') {
      var at = 8;
      while (at + 12 <= b.length) {
        final size = _u32be(b, at);
        if (size < 0 || at + 12 + size > b.length) {
          throw UpscaleInspectionFailure.invalid;
        }
        final kind = _ascii(b, at + 4, 4);
        if (kind == 'acTL') throw UpscaleInspectionFailure.animated;
        if (kind == 'eXIf') readExif(at + 8, size);
        at += 12 + size;
        if (kind == 'IEND') return orientation;
      }
      throw UpscaleInspectionFailure.invalid;
    } else if (format == 'webp') {
      if (_u32(b, 4) + 8 != b.length) throw UpscaleInspectionFailure.invalid;
      var at = 12;
      while (at + 8 <= b.length) {
        final kind = _ascii(b, at, 4);
        final size = _u32(b, at + 4);
        if (size < 0 || at + 8 + size > b.length) {
          throw UpscaleInspectionFailure.invalid;
        }
        if (kind == 'ANIM' || kind == 'ANMF') {
          throw UpscaleInspectionFailure.animated;
        }
        if (kind == 'VP8X' && size >= 1 && (b[at + 8] & 0x02) != 0) {
          throw UpscaleInspectionFailure.animated;
        }
        if (kind == 'EXIF') readExif(at + 8, size);
        at += 8 + size + (size & 1);
      }
      if (at != b.length) throw UpscaleInspectionFailure.invalid;
    }
    return orientation;
  }

  static int _u32(List<int> b, int at) =>
      b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24);
  static int _u32be(List<int> b, int at) =>
      (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];
  static int _u16le(List<int> b, int at) => b[at] | (b[at + 1] << 8);
  static String _ascii(List<int> b, int at, int length) =>
      String.fromCharCodes(b.skip(at).take(length));
}

enum UpscaleInspectionFailure {
  animated,
  unsupported,
  invalid,
  tooLarge,
  previewTooLarge,
}
