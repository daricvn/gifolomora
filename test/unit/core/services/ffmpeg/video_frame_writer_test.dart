import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_probe.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_writer.dart';
import 'package:path/path.dart' as p;

void main() {
  final dll = Platform.environment['GM_FRAME_PROBE_DLL'];
  test(
    'writer finishes in-flight frame and preserves RGB',
    () async {
      final dir = await Directory.systemTemp.createTemp('frame_writer_test_');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'output.mov');
      final writer = await VideoFrameWriter.open(dll!, path, 17, 13, 1, 10);
      final pixels = Uint8List.fromList(
        List.generate(17 * 13 * 3, (i) => i % 256),
      );
      final write = writer.write(pixels, 0, 1);
      final finish = writer.finish();
      await write;
      await finish;
      await expectLater(writer.write(pixels, 1, 1), throwsStateError);
      final probe = await VideoFrameProbe.open(dll, path);
      final frame = await probe.next();
      expect(frame!.rgb, pixels);
      expect(frame.pts, 0);
      expect(await probe.next(), isNull);
      await probe.close();
    },
    skip: Platform.isWindows && dll != null
        ? false
        : 'Native probe path not set',
  );
}
