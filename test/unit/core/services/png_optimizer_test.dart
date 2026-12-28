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
    PngSpeed speed = PngSpeed.fast,
  }) async {
    final input = File('${temp.path}${Platform.pathSeparator}in.png');
    await input.writeAsBytes(bytes);
    return optimizer.optimize(input.path, temp.path, quality, speed);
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

  Uint8List paletteFixture(int channels) {
    final image = img.Image(width: 128, height: 96, numChannels: channels);
    final random = Random(37);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final color = random.nextInt(64);
        image.setPixelRgba(
          x,
          y,
          color * 4,
          color * 7,
          color * 3,
          channels == 4 ? random.nextInt(4) * 85 : 255,
        );
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }

  Uint8List distinctRgbFixture(int colors, {bool highContrast = false}) {
    final width = 180, height = 120;
    final image = img.Image(width: width, height: height, numChannels: 3);
    final order = List<int>.generate(colors, (i) => i);
    final random = Random(9173);
    for (var i = order.length - 1; i > 0; i--) {
      final j = random.nextInt(i + 1);
      final value = order[i];
      order[i] = order[j];
      order[j] = value;
    }
    for (var i = 0; i < width * height; i++) {
      final color = order[i % colors];
      image.setPixelRgb(
        i % width,
        i ~/ width,
        highContrast ? color % 6 * 51 : 100 + color % 6,
        highContrast ? color ~/ 6 % 6 * 51 : 100 + color ~/ 6 % 6,
        highContrast ? color ~/ 36 * 51 : 100 + color ~/ 36,
      );
    }
    return Uint8List.fromList(img.encodePng(image));
  }

  ({double mae, double rmse, int p99, int max}) rgbMetrics(
    img.Image original,
    img.Image decoded,
  ) {
    final errors = <int>[];
    var sum = 0;
    var squares = 0;
    for (var y = 0; y < original.height; y++) {
      for (var x = 0; x < original.width; x++) {
        final a = original.getPixel(x, y), b = decoded.getPixel(x, y);
        final error = max(
          (a.r - b.r).abs().toInt(),
          max((a.g - b.g).abs().toInt(), (a.b - b.b).abs().toInt()),
        );
        errors.add(error);
        for (final delta in [
          (a.r - b.r).abs().toInt(),
          (a.g - b.g).abs().toInt(),
          (a.b - b.b).abs().toInt(),
        ]) {
          sum += delta;
          squares += delta * delta;
        }
      }
    }
    errors.sort();
    return (
      mae: sum / (original.width * original.height * 3),
      rmse: sqrt(squares / (original.width * original.height * 3)),
      p99: errors[(errors.length * 99 - 1) ~/ 100],
      max: errors.last,
    );
  }

  Uint8List addMetadata(
    Uint8List source,
    List<PngChunk> metadata, {
    bool afterIdat = false,
  }) {
    final chunks = PngContainer.parse(source).chunks;
    final builder = BytesBuilder(copy: false)..add(PngContainer.signature);
    for (final chunk in chunks) {
      if (afterIdat && chunk.type == 'IEND') {
        for (final item in metadata) {
          builder.add(PngContainer.writeChunk(item.type, item.data));
        }
      }
      builder.add(PngContainer.writeChunk(chunk.type, chunk.data));
      if (!afterIdat && chunk.type == 'IHDR') {
        for (final item in metadata) {
          builder.add(PngContainer.writeChunk(item.type, item.data));
        }
      }
    }
    return builder.toBytes();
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

  test('Smallest Thorough keeps 89–128 distinct RGB colors exact', () async {
    final source = distinctRgbFixture(111);
    final result = await run(
      source,
      quality: PngQuality.smallest,
      speed: PngSpeed.thorough,
    );
    final bytes = await File(result.path).readAsBytes();
    final parsed = PngContainer.parse(bytes);
    expect(parsed.colorType, 3);
    expect(
      parsed.chunks.singleWhere((chunk) => chunk.type == 'PLTE').data,
      hasLength(111 * 3),
    );
    expect(
      img.decodePng(bytes)!.convert(numChannels: 3).toUint8List(),
      img.decodePng(source)!.convert(numChannels: 3).toUint8List(),
    );
  });

  test(
    'Smallest Thorough 103-color neighbor palette beats 88-color baseline',
    () async {
      final sourceImage = img.Image(width: 256, height: 256, numChannels: 3);
      var state = 0x13579bdf;
      for (var y = 0; y < sourceImage.height; y++) {
        for (var x = 0; x < sourceImage.width; x++) {
          state = (state * 1664525 + 1013904223) & 0xffffffff;
          final base = ((x ~/ 8) + (y ~/ 8) * 32) % 103;
          final r = 24 + (base % 13) * 3;
          final g = 29 + (base ~/ 13 % 8) * 3;
          const b = 35;
          final neighbor = (state >> 24) % 4 == 0;
          final delta = neighbor ? ((state >> 16) % 3 - 1) : 0;
          sourceImage.setPixelRgb(x, y, r + delta, g - delta, b + delta);
        }
      }
      final source = Uint8List.fromList(img.encodePng(sourceImage));
      final result = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final output = await File(result.path).readAsBytes();
      final parsed = PngContainer.parse(output);
      final metrics = rgbMetrics(sourceImage, img.decodePng(output)!);
      // Captured from the same fixture with the old 88-entry-only encoder.
      const baselineBytes = 3020;
      const baselineMae = 57654 / (256 * 256 * 3);
      final baselineRmse = sqrt(76404 / (256 * 256 * 3));
      expect(
        parsed.chunks.singleWhere((c) => c.type == 'PLTE').data,
        hasLength(103 * 3),
      );
      expect(
        result.candidateBytes * 100,
        lessThanOrEqualTo(baselineBytes * 103),
      );
      expect(metrics.mae, lessThan(baselineMae));
      expect(metrics.rmse, lessThan(baselineRmse));
      expect(metrics.p99, lessThanOrEqualTo(2));
      expect(metrics.max, lessThanOrEqualTo(2));
    },
  );

  test(
    'Smallest Thorough bounds high-color gradient size and RGB error',
    () async {
      const width = 320, height = 320;
      final image = img.Image(width: width, height: height, numChannels: 3);
      final distinct = <int>{};
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          final noise = (x * 31 + y * 73 + x * y % 101) % 5 - 2;
          final red = (24 + x * 190 ~/ width + noise).clamp(0, 255).toInt();
          final green = (30 + y * 180 ~/ height - noise).clamp(0, 255).toInt();
          final blue = (70 + (x + y) * 110 ~/ (width + height) + noise ~/ 2)
              .clamp(0, 255)
              .toInt();
          image.setPixelRgb(x, y, red, green, blue);
          distinct.add((red << 16) | (green << 8) | blue);
        }
      }
      expect(distinct.length, greaterThan(32768));
      final source = Uint8List.fromList(img.encodePng(image));
      final fast = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.fast,
      );
      final fastBytes = await File(fast.path).readAsBytes();
      final thorough = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final thoroughBytes = await File(thorough.path).readAsBytes();
      final output = PngContainer.parse(thoroughBytes);

      expect(output.colorType, 3);
      expect(
        [128 * 3, 144 * 3],
        contains(
          output.chunks
              .singleWhere((chunk) => chunk.type == 'PLTE')
              .data
              .length,
        ),
      );
      expect(
        thoroughBytes.length * 100,
        lessThanOrEqualTo(fastBytes.length * 103),
      );
      final before = rgbMetrics(image, img.decodePng(fastBytes)!);
      final after = rgbMetrics(image, img.decodePng(thoroughBytes)!);
      expect(after.mae, lessThanOrEqualTo(before.mae));
      expect(after.rmse, lessThanOrEqualTo(before.rmse));
      expect(after.p99, lessThanOrEqualTo(before.p99));
      expect(after.max, lessThanOrEqualTo(before.max));
    },
  );

  test(
    'Smallest Thorough new palette path is deterministic and preserves alpha',
    () async {
      final image = img.Image(width: 180, height: 120, numChannels: 4);
      for (var i = 0; i < image.width * image.height; i++) {
        final color = (i * 37 + 17) % 216;
        image.setPixelRgba(
          i % image.width,
          i ~/ image.width,
          100 + color % 6,
          100 + color ~/ 6 % 6,
          100 + color ~/ 36,
          255,
        );
      }
      final source = Uint8List.fromList(img.encodePng(image));
      final first = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final firstBytes = await File(first.path).readAsBytes();
      final second = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      expect(await File(second.path).readAsBytes(), firstBytes);
      final decoded = img.decodePng(firstBytes)!.convert(numChannels: 4);
      expect(decoded.width, image.width);
      expect(decoded.height, image.height);
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          expect(
            decoded.getPixel(x, y).a.toInt(),
            image.getPixel(x, y).a.toInt(),
          );
        }
      }
      final parsed = PngContainer.parse(firstBytes);
      expect(parsed.colorType, 3);
      expect(
        parsed.chunks.singleWhere((chunk) => chunk.type == 'PLTE').data,
        hasLength(88 * 3),
      );

      final fast = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.fast,
      );
      final fastPng = PngContainer.parse(await File(fast.path).readAsBytes());
      expect(fastPng.colorType, 3);
      expect(
        fastPng.chunks.singleWhere((chunk) => chunk.type == 'PLTE').data,
        hasLength(128 * 3),
      );

      final taggedSource = addMetadata(source, [
        PngChunk('sRGB', Uint8List.fromList([0])),
      ]);
      final tagged = await run(
        taggedSource,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final taggedBytes = await File(tagged.path).readAsBytes();
      final taggedPng = PngContainer.parse(taggedBytes);
      expect(
        taggedPng.chunks.singleWhere((chunk) => chunk.type == 'sRGB').data,
        [0],
      );
      expect(tagged.candidateBytes, taggedBytes.length);
    },
  );

  test(
    'Smallest Thorough rejects high-contrast palette and falls back to 128 colors',
    () async {
      final source = distinctRgbFixture(216, highContrast: true);
      final result = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final bytes = await File(result.path).readAsBytes();
      final parsed = PngContainer.parse(bytes);
      expect(parsed.colorType, 3);
      expect(result.candidateBytes, lessThan(source.length));
      expect(
        parsed.chunks.singleWhere((chunk) => chunk.type == 'PLTE').data,
        hasLength(128 * 3),
      );
      final fast = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.fast,
      );
      final fastBytes = await File(fast.path).readAsBytes();
      final fastPng = PngContainer.parse(fastBytes);
      expect(
        ZLibDecoder().convert(parsed.joinedIdat()),
        ZLibDecoder().convert(fastPng.joinedIdat()),
        reason: '128-entry fallback must keep index rows unchanged',
      );
      final original = img.decodePng(source)!;
      final before = rgbMetrics(original, img.decodePng(fastBytes)!);
      final after = rgbMetrics(original, img.decodePng(bytes)!);
      expect(after.mae, lessThan(before.mae));
      expect(after.rmse, lessThanOrEqualTo(before.rmse));
      expect(after.max, lessThanOrEqualTo(before.max));
      final repeated = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      expect(await File(repeated.path).readAsBytes(), bytes);
    },
  );

  test(
    'Smallest Thorough preserves alpha on nonopaque high-color input',
    () async {
      final base = img.decodePng(distinctRgbFixture(512))!;
      final image = base.convert(numChannels: 4);
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          image.getPixel(x, y).a = (x + y) % 2 == 0 ? 127 : 255;
        }
      }
      final source = Uint8List.fromList(img.encodePng(image));
      final result = await run(
        source,
        quality: PngQuality.smallest,
        speed: PngSpeed.thorough,
      );
      final bytes = await File(result.path).readAsBytes();
      final output = img.decodePng(bytes)!.convert(numChannels: 4);
      final original = img.decodePng(source)!.convert(numChannels: 4);
      expect(output.width, original.width);
      expect(output.height, original.height);
      for (var y = 0; y < output.height; y++) {
        for (var x = 0; x < output.width; x++) {
          expect(
            output.getPixel(x, y).a.toInt(),
            original.getPixel(x, y).a.toInt(),
          );
        }
      }
    },
  );

  test('Balanced Fast and Thorough improve weighted color quality', () async {
    final image = img.Image(width: 320, height: 200, numChannels: 4);
    final random = Random(8191);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final i = y * image.width + x;
        final alpha = [64, 128, 192, 255][random.nextInt(4)];
        // Dense near-neutral cloud plus sparse saturated outliers.
        final outlier = i % 97 == 0;
        final r = outlier ? 255 : 112 + random.nextInt(49) - 24;
        final g = outlier
            ? (i % 2 == 0 ? 0 : 255)
            : 118 + random.nextInt(57) - 28;
        final b = outlier
            ? (i % 3 == 0 ? 0 : 255)
            : 124 + random.nextInt(41) - 20;
        image.setPixelRgba(x, y, r, g, b, alpha);
      }
    }
    final source = Uint8List.fromList(img.encodePng(image));
    for (final speed in PngSpeed.values) {
      final candidate = await run(
        source,
        quality: PngQuality.balanced,
        speed: speed,
      );
      final output = await File(candidate.path).readAsBytes();
      final parsed = PngContainer.parse(output);
      expect(
        parsed.colorType,
        3,
        reason: '${speed.name} should select indexed candidate',
      );
      final decoded = img.decodePng(output)!.convert(numChannels: 4);
      var total = 0, maxError = 0, count = 0;
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          final a = image.getPixel(x, y), b = decoded.getPixel(x, y);
          for (final d in [
            (a.r - b.r).abs(),
            (a.g - b.g).abs(),
            (a.b - b.b).abs(),
          ]) {
            total += d.toInt();
            count++;
            if (d > maxError) maxError = d.toInt();
          }
          expect(b.a.toInt(), a.a.toInt());
        }
      }
      expect(
        total / count,
        lessThanOrEqualTo(3.1),
        reason: '${speed.name} RGB MAE',
      );
      expect(
        maxError,
        lessThanOrEqualTo(20),
        reason: '${speed.name} outlier protection',
      );

      final repeated = await run(
        source,
        quality: PngQuality.balanced,
        speed: speed,
      );
      expect(
        await File(repeated.path).readAsBytes(),
        output,
        reason: '${speed.name} output should be deterministic',
      );
    }
  });

  test('tagged RGB palette loss tie returns original snapshot', () async {
    final image = img.Image(width: 2, height: 2, numChannels: 3);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        image.setPixelRgb(x, y, 80, 120, 160);
      }
    }
    final source = addMetadata(Uint8List.fromList(img.encodePng(image)), [
      PngChunk('sRGB', Uint8List.fromList([0])),
    ]);
    final candidate = await run(source, quality: PngQuality.balanced);
    expect(candidate.candidateBytes, source.length);
    expect(candidate.path, '${temp.path}${Platform.pathSeparator}in.png');
    expect(await File(candidate.path).readAsBytes(), source);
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

  test('container validates CRC and joins split IDAT data', () {
    final source = fixture(width: 24, height: 12);
    final parsed = PngContainer.parse(source);
    final single = parsed.chunks.singleWhere((chunk) => chunk.type == 'IDAT');
    expect(identical(parsed.joinedIdat(), single.data), isTrue);

    final compressed = single.data;
    final midpoint = compressed.length ~/ 2;
    final split = BytesBuilder(copy: false)..add(PngContainer.signature);
    for (final chunk in parsed.chunks) {
      if (chunk.type == 'IDAT') {
        split
          ..add(
            PngContainer.writeChunk(
              'IDAT',
              Uint8List.sublistView(compressed, 0, midpoint),
            ),
          )
          ..add(
            PngContainer.writeChunk(
              'IDAT',
              Uint8List.sublistView(compressed, midpoint),
            ),
          );
      } else {
        split.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
    }
    final splitPng = PngContainer.parse(split.toBytes());
    expect(splitPng.joinedIdat(), compressed);

    final corrupt = Uint8List.fromList(source);
    final dataOffset = single.data.offsetInBytes - source.offsetInBytes;
    corrupt[dataOffset] ^= 1;
    expect(
      () => PngContainer.parse(corrupt),
      throwsA(isA<PngContainerException>()),
    );
  });

  test(
    'Balanced keeps exact low-colour RGB and alpha; opaque RGB has no tRNS',
    () async {
      for (final channels in [3, 4]) {
        final image = img.Image(width: 160, height: 120, numChannels: channels);
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            final color = (x + y * 3) % 32;
            image.setPixelRgba(
              x,
              y,
              color * 7,
              color * 3,
              color * 11 % 256,
              channels == 4 ? [0, 85, 170, 255][color % 4] : 255,
            );
          }
        }
        final source = Uint8List.fromList(img.encodePng(image));
        final candidate = await run(source, quality: PngQuality.balanced);
        final outputBytes = await File(candidate.path).readAsBytes();
        final output = PngContainer.parse(outputBytes);
        expect(output.colorType, 3);
        if (channels == 3) {
          expect(output.chunks.any((c) => c.type == 'tRNS'), isFalse);
        }
        expect(
          img.decodePng(outputBytes)!.convert(numChannels: 4).toUint8List(),
          image.convert(numChannels: 4).toUint8List(),
        );
      }
    },
  );

  test(
    'Balanced quantizes over 160k unique limited-range RGB pixels',
    () async {
      const width = 420, height = 400;
      final image = img.Image(width: width, height: height, numChannels: 3);
      final ids = List<int>.generate(width * height, (i) => i)
        ..shuffle(Random(173));
      for (var i = 0; i < ids.length; i++) {
        final id = ids[i];
        image.setPixelRgb(
          i % width,
          i ~/ width,
          (id & 63) * 4,
          ((id >> 6) & 63) * 4,
          ((id >> 12) & 63) * 4,
        );
      }
      final source = Uint8List.fromList(img.encodePng(image));
      final candidate = await run(source, quality: PngQuality.balanced);
      final outputBytes = await File(candidate.path).readAsBytes();
      expect(PngContainer.parse(outputBytes).colorType, 3);
      final decoded = img.decodePng(outputBytes)!.convert(numChannels: 3);
      var totalError = 0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final a = image.getPixel(x, y), b = decoded.getPixel(x, y);
          totalError += (a.r - b.r).abs().toInt();
          totalError += (a.g - b.g).abs().toInt();
          totalError += (a.b - b.b).abs().toInt();
        }
      }
      expect(totalError / (width * height * 3), lessThanOrEqualTo(12));
    },
  );

  test('Balanced skips quantization above 300k unique pixels', () async {
    const width = 550, height = 550;
    final image = img.Image(width: width, height: height, numChannels: 3);
    final ids = List<int>.generate(width * height, (i) => i)
      ..shuffle(Random(311));
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      image.setPixelRgb(
        i % width,
        i ~/ width,
        (id & 127) * 2,
        ((id >> 7) & 63) * 4,
        ((id >> 13) & 63) * 4,
      );
    }
    final source = Uint8List.fromList(img.encodePng(image));
    final candidate = await run(source, quality: PngQuality.balanced);
    expect(
      PngContainer.parse(await File(candidate.path).readAsBytes()).colorType,
      2,
    );
  });

  test('Balanced falls back for severe high-alpha RGB gradients', () async {
    const width = 1024, height = 256;
    final image = img.Image(width: width, height: height, numChannels: 4);
    var state = 0x2468ace1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final r = state >> 24;
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final g = state >> 24;
        state = (state * 1664525 + 1013904223) & 0xffffffff;
        final b = state >> 24;
        image.setPixelRgba(x, y, r, g, b, y);
      }
    }
    final source = Uint8List.fromList(img.encodePng(image));
    final candidate = await run(source, quality: PngQuality.balanced);
    final outputBytes = await File(candidate.path).readAsBytes();
    expect(PngContainer.parse(outputBytes).colorType, 6);
    expect(img.decodePng(outputBytes)!.toUint8List(), image.toUint8List());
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
    for (final quality in [PngQuality.balanced, PngQuality.smallest]) {
      test('${quality.name} quantizes tagged $channels-channel PNG', () async {
        final base = paletteFixture(channels);
        final image = img.decodePng(base)!;
        final source = addMetadata(base, [
          PngChunk('gAMA', Uint8List.fromList([0, 0, 177, 143])),
          PngChunk('sRGB', Uint8List.fromList([0])),
          PngChunk(
            'pHYs',
            Uint8List.fromList([0, 0, 14, 194, 0, 0, 14, 194, 1]),
          ),
        ]);
        final candidate = await run(source, quality: quality);
        final outputBytes = await File(candidate.path).readAsBytes();
        final output = PngContainer.parse(outputBytes);
        expect(output.colorType, 3);
        final types = output.chunks.map((c) => c.type).toList();
        final paletteAt = types.indexOf('PLTE');
        expect(types, containsAll(['gAMA', 'sRGB', 'pHYs']));
        for (final metadata in ['gAMA', 'sRGB', 'pHYs']) {
          expect(types.indexOf(metadata), lessThan(paletteAt));
        }
        expect(output.chunks.singleWhere((c) => c.type == 'gAMA').data, [
          0,
          0,
          177,
          143,
        ]);
        expect(output.chunks.singleWhere((c) => c.type == 'sRGB').data, [0]);
        expect(output.chunks.singleWhere((c) => c.type == 'pHYs').data, [
          0,
          0,
          14,
          194,
          0,
          0,
          14,
          194,
          1,
        ]);
        expect(candidate.candidateBytes, outputBytes.length);
        expect(candidate.candidateBytes, lessThan(source.length));
        final decoded = img.decodePng(outputBytes)!.convert(numChannels: 4);
        if (channels == 4) {
          for (var y = 0; y < image.height; y++) {
            for (var x = 0; x < image.width; x++) {
              expect(
                decoded.getPixel(x, y).a.toInt(),
                image.getPixel(x, y).a.toInt(),
              );
            }
          }
        } else {
          expect(decoded.getPixel(0, 0).a.toInt(), 255);
        }
      });
    }
  }

  test(
    'sRGB-only source quantizes and lossless mode preserves pixels',
    () async {
      final source = addMetadata(paletteFixture(4), [
        PngChunk('sRGB', Uint8List.fromList([2])),
      ]);
      final lossless = await run(source);
      final losslessPng = PngContainer.parse(
        await File(lossless.path).readAsBytes(),
      );
      expect(losslessPng.colorType, 6);
      expect(
        img.decodePng(losslessPng.safeDecodeBytes())!.toUint8List(),
        img
            .decodePng(PngContainer.parse(source).safeDecodeBytes())!
            .toUint8List(),
      );
      final lossy = await run(source, quality: PngQuality.balanced);
      final lossyPng = PngContainer.parse(await File(lossy.path).readAsBytes());
      expect(lossyPng.colorType, 3);
      expect(lossyPng.chunks.singleWhere((c) => c.type == 'sRGB').data, [2]);
    },
  );

  test('unsupported color metadata and orientation preserve pixels', () async {
    final base = paletteFixture(4);
    final srgb = PngChunk('sRGB', Uint8List.fromList([0]));
    final gamma = PngChunk('gAMA', Uint8List.fromList([0, 0, 177, 143]));
    final phys = PngChunk(
      'pHYs',
      Uint8List.fromList([0, 0, 14, 194, 0, 0, 14, 194, 1]),
    );
    final cases = <String, List<PngChunk>>{
      'standalone gamma': [gamma],
      'invalid sRGB intent': [
        PngChunk('sRGB', Uint8List.fromList([4])),
      ],
      'malformed sRGB': [PngChunk('sRGB', Uint8List(0))],
      'conflicting gamma': [
        PngChunk('gAMA', Uint8List.fromList([0, 0, 177, 142])),
        srgb,
      ],
      'duplicate gamma': [gamma, gamma, srgb],
      'duplicate sRGB': [gamma, srgb, srgb],
      'other color profile': [
        PngChunk('iCCP', Uint8List.fromList([1, 2, 3])),
      ],
      'orientation': [
        PngChunk('eXIf', Uint8List.fromList([0])),
      ],
      'invalid pHYs': [
        PngChunk('pHYs', Uint8List.fromList([0, 0, 14, 194, 0, 0, 14, 194, 2])),
      ],
      'duplicate pHYs': [phys, phys],
    };
    Future<void> checkFallback(String label, Uint8List source) async {
      final candidate = await run(source, quality: PngQuality.balanced);
      final output = PngContainer.parse(
        await File(candidate.path).readAsBytes(),
      );
      expect(output.colorType, 6, reason: '$label must bypass palette');
      expect(
        img.decodePng(output.safeDecodeBytes())!.toUint8List(),
        img
            .decodePng(PngContainer.parse(source).safeDecodeBytes())!
            .toUint8List(),
        reason: '$label must preserve pixels',
      );
    }

    for (final entry in cases.entries) {
      await checkFallback(entry.key, addMetadata(base, entry.value));
    }
    await checkFallback(
      'late sRGB',
      addMetadata(base, [srgb], afterIdat: true),
    );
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
