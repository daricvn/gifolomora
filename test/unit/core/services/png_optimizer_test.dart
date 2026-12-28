import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/png/png_container.dart';
import 'package:gifolomora/core/services/png_optimizer.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory temp;
  late PngOptimizer optimizer;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('png-opt-test-');
    optimizer = const PngOptimizer();
  });
  tearDown(() => temp.delete(recursive: true));

  Future<PngCandidate> run(
    Uint8List bytes, {
    PngQuality quality = PngQuality.lossless,
  }) async {
    final input = File('${temp.path}${Platform.pathSeparator}in.png');
    await input.writeAsBytes(bytes);
    return optimizer.optimize(input.path, temp.path, quality, PngSpeed.fast);
  }

  Uint8List fixture({
    int width = 160,
    int height = 120,
    bool gradient = false,
    bool alphaRamp = false,
    int alphaLevels = 8,
    bool noisy = false,
    int level = 1,
    img.PngFilter filter = img.PngFilter.paeth,
  }) {
    final image = img.Image(width: width, height: height, numChannels: 4);
    var state = 0x13579bdf;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final r = noisy ? (state >> 24) : (gradient ? (x * 255 ~/ width) : 25);
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final g = noisy ? (state >> 24) : 80;
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final b = noisy ? (state >> 24) : 125;
        final alpha = alphaRamp
            ? (x % alphaLevels) * 255 ~/ (alphaLevels - 1)
            : (x % 7 == 0 ? 128 : 255);
        image.setPixelRgba(x, y, r, g, b, alpha);
      }
    }
    return Uint8List.fromList(
      img.encodePng(image, level: level, filter: filter),
    );
  }

  test(
    'lossless candidate preserves decoded pixels and reduces compressible input',
    () async {
      final source = fixture();
      final candidate = await run(source);
      final output = await File(candidate.path).readAsBytes();
      expect(candidate.candidateBytes, lessThan(source.length));
      expect(
        img.decodePng(output)!.toUint8List(),
        img.decodePng(source)!.toUint8List(),
      );
    },
  );

  test('deterministic tie returns original snapshot byte-for-byte', () async {
    final source = fixture(
      gradient: true,
      level: 6,
      filter: img.PngFilter.none,
    );
    final candidate = await run(source);
    expect(candidate.path, '${temp.path}${Platform.pathSeparator}in.png');
    expect(await File(candidate.path).readAsBytes(), source);
    expect(candidate.candidateBytes, source.length);
  });

  test('larger fast candidate reports growth and copies original', () async {
    const width = 512, height = 256;
    Uint8List? source;
    for (var seed = 1; seed <= 50 && source == null; seed++) {
      var state = seed;
      int next() {
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        return state;
      }

      final phrases = <Uint8List>[];
      for (var p = 0; p < 120; p++) {
        final phrase = Uint8List(4 + next() % 125);
        for (var i = 0; i < phrase.length; i++) {
          phrase[i] = next() >> 24;
        }
        phrases.add(phrase);
      }
      final raw = BytesBuilder(copy: false);
      for (var y = 0; y < height; y++) {
        raw.addByte(0);
        var x = 0;
        while (x < width) {
          final phrase = phrases[next() % phrases.length];
          final n = (width - x).clamp(0, phrase.length);
          raw.add(Uint8List.sublistView(phrase, 0, n));
          x += n;
        }
      }
      final rawBytes = raw.toBytes();
      final fastSize = ZLibEncoder(level: 6).convert(rawBytes).length;
      final thorough = Uint8List.fromList(
        ZLibEncoder(level: 9).convert(rawBytes),
      );
      if (fastSize > thorough.length) {
        final ihdr = Uint8List(13);
        PngContainer.put32(ihdr, 0, width);
        PngContainer.put32(ihdr, 4, height);
        ihdr[8] = 8;
        ihdr[9] = 0;
        source =
            (BytesBuilder(copy: false)
                  ..add(PngContainer.signature)
                  ..add(PngContainer.writeChunk('IHDR', ihdr))
                  ..add(PngContainer.writeChunk('IDAT', thorough))
                  ..add(PngContainer.writeChunk('IEND', Uint8List(0))))
                .toBytes();
      }
    }
    expect(source, isNotNull, reason: 'test data should expose level 6 growth');
    final candidate = await run(source!);
    expect(candidate.candidateBytes, greaterThan(source.length));
    expect(candidate.path, '${temp.path}${Platform.pathSeparator}in.png');
    expect(await File(candidate.path).readAsBytes(), source);
  });

  test('truncated and corrupt chunks are rejected', () async {
    expect(
      () => run(Uint8List.fromList([137, 80, 78, 71])),
      throwsA(PngProblem.invalid),
    );
    final broken = fixture()..[30] ^= 0xff;
    expect(() => run(broken), throwsA(PngProblem.invalid));
  });

  test(
    'container rejects malformed first header, reserved bit, and palette order',
    () {
      final valid = PngContainer.parse(fixture());
      final notFirstHeader =
          (BytesBuilder(copy: false)
                ..add(PngContainer.signature)
                ..add(PngContainer.writeChunk('tRNS', Uint8List(2)))
                ..add(PngContainer.writeChunk('IHDR', Uint8List(13))))
              .toBytes();
      expect(
        () => PngContainer.parse(notFirstHeader),
        throwsA(isA<PngContainerException>()),
      );

      final shortHeader =
          (BytesBuilder(copy: false)
                ..add(PngContainer.signature)
                ..add(PngContainer.writeChunk('IHDR', Uint8List(12))))
              .toBytes();
      expect(
        () => PngContainer.parse(shortHeader),
        throwsA(isA<PngContainerException>()),
      );

      final reserved = BytesBuilder(copy: false)..add(PngContainer.signature);
      for (final chunk in valid.chunks) {
        if (chunk.type == 'IDAT') {
          reserved.add(PngContainer.writeChunk('abca', Uint8List(0)));
        }
        reserved.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
      expect(
        () => PngContainer.parse(reserved.toBytes()),
        throwsA(isA<PngContainerException>()),
      );

      final gray = img.Image(width: 2, height: 2, numChannels: 1);
      final grayChunks = PngContainer.parse(
        Uint8List.fromList(img.encodePng(gray)),
      ).chunks;
      final paletteInGray = BytesBuilder(copy: false)
        ..add(PngContainer.signature);
      for (final chunk in grayChunks) {
        if (chunk.type == 'IDAT') {
          paletteInGray.add(
            PngContainer.writeChunk('PLTE', Uint8List.fromList([0, 0, 0])),
          );
        }
        paletteInGray.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
      expect(
        () => PngContainer.parse(paletteInGray.toBytes()),
        throwsA(isA<PngContainerException>()),
      );

      final rgbHeader = Uint8List.fromList(grayChunks.first.data)..[9] = 2;
      final paletteAfterTransparency = BytesBuilder(copy: false)
        ..add(PngContainer.signature)
        ..add(PngContainer.writeChunk('IHDR', rgbHeader))
        ..add(PngContainer.writeChunk('tRNS', Uint8List(6)))
        ..add(PngContainer.writeChunk('PLTE', Uint8List.fromList([0, 0, 0])))
        ..add(
          PngContainer.writeChunk(
            'IDAT',
            PngContainer.parse(
              Uint8List.fromList(img.encodePng(gray)),
            ).joinedIdat(),
          ),
        )
        ..add(PngContainer.writeChunk('IEND', Uint8List(0)));
      expect(
        () => PngContainer.parse(paletteAfterTransparency.toBytes()),
        throwsA(isA<PngContainerException>()),
      );
    },
  );

  test('APNG animation control is rejected before decoding', () async {
    final source = fixture();
    final chunks = PngContainer.parse(source).chunks;
    final output = BytesBuilder(copy: false)..add(PngContainer.signature);
    var inserted = false;
    for (final chunk in chunks) {
      if (chunk.type == 'IDAT' && !inserted) {
        output.add(PngContainer.writeChunk('acTL', Uint8List(8)));
        inserted = true;
      }
      output.add(PngContainer.writeChunk(chunk.type, chunk.data));
    }
    expect(() => run(output.toBytes()), throwsA(PngProblem.animated));
  });

  test('narrow Adam7 image with empty-width passes remains valid', () async {
    const passStarts = [(0, 0), (4, 0), (0, 4), (2, 0), (0, 2), (1, 0), (0, 1)];
    const passSteps = [(8, 8), (8, 8), (4, 8), (4, 4), (2, 4), (2, 2), (1, 2)];
    final raw = BytesBuilder(copy: false);
    const width = 1, height = 17;
    for (var i = 0; i < passStarts.length; i++) {
      final (x, y) = passStarts[i];
      final (dx, dy) = passSteps[i];
      final w = width <= x ? 0 : (width - x + dx - 1) ~/ dx;
      final h = height <= y ? 0 : (height - y + dy - 1) ~/ dy;
      if (w == 0 || h == 0) continue;
      for (var row = 0; row < h; row++) {
        raw
          ..addByte(0)
          ..addByte(90);
      }
    }
    final ihdr = Uint8List(13);
    PngContainer.put32(ihdr, 0, width);
    PngContainer.put32(ihdr, 4, height);
    ihdr[8] = 8;
    ihdr[9] = 0;
    ihdr[12] = 1;
    final png = BytesBuilder(copy: false)
      ..add(PngContainer.signature)
      ..add(PngContainer.writeChunk('IHDR', ihdr))
      ..add(
        PngContainer.writeChunk(
          'IDAT',
          Uint8List.fromList(ZLibEncoder(level: 6).convert(raw.toBytes())),
        ),
      )
      ..add(PngContainer.writeChunk('IEND', Uint8List(0)));
    final source = png.toBytes();
    for (final quality in PngQuality.values) {
      final candidate = await run(source, quality: quality);
      final output = PngContainer.parse(
        await File(candidate.path).readAsBytes(),
      );
      expect(output.width, width);
      expect(output.height, height);
      expect(ZLibDecoder().convert(output.joinedIdat()), raw.toBytes());
    }
  });

  test(
    'Smallest falls back when 129 exact alpha groups exceed palette budget',
    () async {
      final source = fixture(
        width: 140,
        height: 100,
        noisy: true,
        alphaRamp: true,
        alphaLevels: 140,
      );
      final candidate = await run(source, quality: PngQuality.smallest);
      final output = await File(candidate.path).readAsBytes();
      expect(PngContainer.parse(output).colorType, 6);
    },
  );

  test('indexed alpha candidate remains decodable with transparency', () async {
    final candidate = await run(
      fixture(gradient: true, noisy: true),
      quality: PngQuality.smallest,
    );
    final output = await File(candidate.path).readAsBytes();
    final decoded = img.decodePng(output)!;
    expect(decoded.width, 160);
    expect(decoded.getPixel(0, 0).a.toInt(), 128);
    expect(PngContainer.parse(output).colorType, 3);
  });

  for (final channels in [3, 4]) {
    for (final filter in img.PngFilter.values) {
      test(
        'indexed conversion reverses ${filter.name} for $channels channels',
        () async {
          final image = img.Image(
            width: 127,
            height: 83,
            numChannels: channels,
          );
          final random = Random(37);
          for (var y = 0; y < image.height; y++) {
            for (var x = 0; x < image.width; x++) {
              final color = random.nextInt(32);
              image.setPixelRgba(
                x,
                y,
                (color * 31) & 255,
                (color * 79) & 255,
                (color * 167) & 255,
                color % 4 * 85,
              );
            }
          }
          final candidate = await run(
            img.encodePng(image, filter: filter),
            quality: PngQuality.smallest,
          );
          final output = await File(candidate.path).readAsBytes();
          expect(PngContainer.parse(output).colorType, 3);
          expect(
            img.decodePng(output)!.convert(numChannels: 4).toUint8List(),
            image.convert(numChannels: 4).toUint8List(),
          );
        },
      );
    }
  }

  test('indexed alpha ramp keeps exact alpha values and dimensions', () async {
    final candidate = await run(
      fixture(gradient: true, noisy: true, alphaRamp: true),
      quality: PngQuality.smallest,
    );
    final output = await File(candidate.path).readAsBytes();
    final decoded = img.decodePng(output)!;
    expect(PngContainer.parse(output).colorType, 3);
    expect(decoded.width, 160);
    for (var x = 0; x < 8; x++) {
      expect(decoded.getPixel(x, 0).a.toInt(), x * 255 ~/ 7);
    }
  });

  test('grayscale and 16-bit PNGs take validated lossless path', () async {
    final gray = img.Image(width: 32, height: 16, numChannels: 1);
    for (var y = 0; y < gray.height; y++) {
      for (var x = 0; x < gray.width; x++) {
        gray.setPixelR(x, y, (x * 17 + y) & 255);
      }
    }
    final grayBytes = Uint8List.fromList(img.encodePng(gray));
    final grayResult = await run(grayBytes, quality: PngQuality.balanced);
    expect(
      PngContainer.parse(await File(grayResult.path).readAsBytes()).colorType,
      0,
    );

    final high = img.Image(
      width: 8,
      height: 8,
      format: img.Format.uint16,
      numChannels: 1,
    );
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        high.setPixelR(x, y, x * 8000 + y * 1000);
      }
    }
    final highBytes = Uint8List.fromList(img.encodePng(high));
    final highCandidate = await run(highBytes, quality: PngQuality.smallest);
    final highOutput = await File(highCandidate.path).readAsBytes();
    expect(PngContainer.parse(highOutput).bitDepth, 16);
    expect(img.decodePng(highOutput), isNotNull);
  });

  test(
    'color rendering metadata survives while indexed conversion is skipped',
    () async {
      final source = fixture(gradient: true);
      final chunks = PngContainer.parse(source).chunks;
      final out = BytesBuilder(copy: false)..add(PngContainer.signature);
      for (final chunk in chunks) {
        if (chunk.type == 'IDAT') {
          out.add(PngContainer.writeChunk('sRGB', Uint8List.fromList([0])));
        }
        out.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
      final candidate = await run(out.toBytes(), quality: PngQuality.smallest);
      final encoded = await File(candidate.path).readAsBytes();
      expect(
        PngContainer.parse(encoded).chunks.any((c) => c.type == 'sRGB'),
        isTrue,
      );
    },
  );

  test('excessive dimensions are classified too large', () async {
    final source = fixture();
    final chunks = PngContainer.parse(source).chunks;
    final out = BytesBuilder(copy: false)..add(PngContainer.signature);
    for (final chunk in chunks) {
      if (chunk.type == 'IHDR') {
        final data = Uint8List.fromList(chunk.data);
        PngContainer.put32(data, 0, PngContainer.maxPixels + 1);
        out.add(PngContainer.writeChunk('IHDR', data));
      } else {
        out.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
    }
    expect(() => run(out.toBytes()), throwsA(PngProblem.tooLarge));
  });
}
