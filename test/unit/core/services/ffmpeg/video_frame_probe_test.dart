import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_probe.dart';
import 'package:path/path.dart' as p;

void main() {
  final dll = Platform.environment['GM_FRAME_PROBE_DLL'];
  final ffmpeg = Platform.environment['GM_FRAME_PROBE_FFMPEG'];
  final enabled = Platform.isWindows && dll != null && ffmpeg != null;
  test(
    'isolated decoder reads frames and closes during a request',
    () async {
      final dir = await Directory.systemTemp.createTemp('frame_probe_test_');
      addTearDown(() => dir.delete(recursive: true));
      final video = p.join(dir.path, 'fixture.mkv');
      final result = await Process.run(ffmpeg!, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=17x13:rate=10:duration=0.4',
        '-c:v',
        'ffv1',
        video,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final probe = await VideoFrameProbe.open(dll!, video);
      expect((probe.width, probe.height), (17, 13));
      final first = await probe.next();
      expect(first!.rgb.length, 17 * 13 * 3);
      expect(first.pts, 0);
      expect(probe.timeBaseNumerator, greaterThan(0));
      expect(probe.timeBaseDenominator, greaterThan(0));
      final read = probe.next();
      final close = probe.close();
      expect(await read, isNotNull);
      await close;
      await expectLater(probe.next(), throwsStateError);
    },
    skip: enabled ? false : 'Native probe and FFmpeg paths not set',
  );
}
