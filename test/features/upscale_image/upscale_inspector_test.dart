import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/upscale_inspector.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';
import 'package:image/image.dart' as img;

void main() {
  late File file;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('upscale-inspection');
    file = File('${dir.path}/source.png');
    addTearDown(() => dir.delete(recursive: true));
  });

  test('JPEG orientation 1–8 handles mirrors once before sizing', () async {
    final source = img.Image(width: 48, height: 32);
    for (final pixel in source) {
      final value = 30 + (pixel.x < 24 ? 0 : 50) + (pixel.y < 16 ? 0 : 100);
      pixel.setRgb(value, value, value);
    }
    for (var orientation = 1; orientation <= 8; orientation++) {
      source.exif.imageIfd.orientation = orientation;
      await file.writeAsBytes(img.encodeJpg(source, quality: 100));
      final result = await UpscaleInspector.inspect(file.path);
      expect(result.extension, 'jpg');
      expect(
        result.size,
        orientation < 5 ? const ImageSize(48, 32) : const ImageSize(32, 48),
      );
      expect(result.image.exif.imageIfd.hasOrientation, isFalse);
      final corners = [
        for (final y in [3, result.size.height - 4])
          for (final x in [3, result.size.width - 4])
            ((result.image.getPixel(x, y).r - 30) / 50).round(),
      ];
      expect(
        corners,
        const [
          [0, 1, 2, 3],
          [1, 0, 3, 2],
          [3, 2, 1, 0],
          [2, 3, 0, 1],
          [0, 2, 1, 3],
          [2, 0, 3, 1],
          [3, 1, 2, 0],
          [1, 3, 0, 2],
        ][orientation - 1],
        reason: 'orientation $orientation',
      );
    }
  });

  test(
    'rejects disguised GIF and every WebP animation marker before decode',
    () async {
      await file.writeAsBytes(img.encodeGif(img.Image(width: 1, height: 1)));
      await expectLater(
        UpscaleInspector.inspect(file.path),
        throwsA(UpscaleInspectionFailure.unsupported),
      );
      for (final tag in ['VP8X', 'ANIM', 'ANMF']) {
        await file.writeAsBytes([
          ...'RIFF'.codeUnits,
          22,
          0,
          0,
          0,
          ...'WEBP$tag'.codeUnits,
          10,
          0,
          0,
          0,
          2,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        await expectLater(
          UpscaleInspector.inspect(file.path),
          throwsA(UpscaleInspectionFailure.animated),
        );
      }
    },
  );

  test(
    'oversized header rejected before allocating, truncated PNG rejected',
    () async {
      final bytes = img.encodePng(img.Image(width: 9, height: 5));
      await file.writeAsBytes(bytes.sublist(0, bytes.length - 2));
      await expectLater(
        UpscaleInspector.inspect(file.path),
        throwsA(UpscaleInspectionFailure.invalid),
      );
      ByteData.sublistView(bytes).setUint32(16, 0xffffffff);
      await file.writeAsBytes(bytes);
      await expectLater(
        UpscaleInspector.inspect(file.path),
        throwsA(UpscaleInspectionFailure.tooLarge),
      );
    },
  );

  test(
    '16-bit RGBA reduces depth explicitly and preserves normalized alpha',
    () async {
      final source = img.Image(
        width: 11,
        height: 7,
        numChannels: 4,
        format: img.Format.uint16,
      );
      source.getPixel(2, 1).setRgba(65535, 0, 32768, 32896);
      await file.writeAsBytes(img.encodePng(source));
      final result = await UpscaleInspector.inspect(file.path);
      expect(result.reducedDepth, isTrue);
      expect(result.image.bitsPerChannel, 8);
      expect(result.image.getPixel(2, 1).a, 128);
    },
  );

  test(
    'oversized enlargement skips without decoding or model scratch',
    () async {
      await file.writeAsBytes(
        img.encodePng(img.Image(width: 2049, height: 11)),
      );
      final skipped = await UpscaleInspector.inspect(
        file.path,
        model: true,
        size: const Multiply(4),
      );
      expect(skipped.decoded, isNull);
      final kept = await UpscaleInspector.inspect(file.path);
      expect(kept.image.width, 2049);
    },
  );

  test(
    'preview-only budget rejection keeps direct preflight available',
    () async {
      await file.writeAsBytes(img.encodePng(img.Image(width: 48, height: 32)));
      await expectLater(
        UpscaleInspector.inspect(
          file.path,
          preview: true,
          previewBudgetOverrideBytes: 1,
        ),
        throwsA(UpscaleInspectionFailure.previewTooLarge),
      );
      final direct = await UpscaleInspector.inspect(file.path);
      expect(direct.size, const ImageSize(48, 32));
    },
  );
}
