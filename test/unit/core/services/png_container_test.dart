import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/png/png_container.dart';
import 'package:image/image.dart' as img;

void main() {
  test('rebuiltLength matches rebuild for split IDAT and ancillary chunks', () {
    final image = img.Image(width: 3, height: 2, numChannels: 3);
    image.setPixelRgb(0, 0, 12, 80, 150);
    image.setPixelRgb(1, 0, 20, 90, 160);
    image.setPixelRgb(2, 0, 30, 100, 170);
    final parsed = PngContainer.parse(Uint8List.fromList(img.encodePng(image)));
    final originalIdat = parsed.joinedIdat();
    final midpoint = originalIdat.length ~/ 2;
    final split = BytesBuilder(copy: false)..add(PngContainer.signature);
    for (final chunk in parsed.chunks) {
      if (chunk.type == 'IDAT') {
        split
          ..add(PngContainer.writeChunk('vpAg', Uint8List.fromList([1, 2, 3])))
          ..add(
            PngContainer.writeChunk(
              'IDAT',
              Uint8List.sublistView(originalIdat, 0, midpoint),
            ),
          )
          ..add(
            PngContainer.writeChunk(
              'IDAT',
              Uint8List.sublistView(originalIdat, midpoint),
            ),
          );
      } else if (chunk.type == 'IEND') {
        split
          ..add(PngContainer.writeChunk('vpAG', Uint8List.fromList([4, 5])))
          ..add(PngContainer.writeChunk(chunk.type, chunk.data));
      } else {
        split.add(PngContainer.writeChunk(chunk.type, chunk.data));
      }
    }
    final container = PngContainer.parse(split.toBytes());
    final compressed = Uint8List.fromList([9, 8, 7, 6, 5, 4]);

    final rebuilt = container.rebuild(compressed);
    expect(container.rebuiltLength(compressed), rebuilt.length);
    final rebuiltChunks = PngContainer.parse(rebuilt).chunks;
    expect(rebuiltChunks.where((chunk) => chunk.type == 'IDAT'), hasLength(1));
    expect(rebuiltChunks.any((chunk) => chunk.type == 'vpAg'), isTrue);
    expect(rebuiltChunks.any((chunk) => chunk.type == 'vpAG'), isFalse);
  });
}
