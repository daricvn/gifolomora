import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/video_frame_writer.dart';
import 'package:gifolomora/core/services/upscale/prepared_video_inference.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_timeline.dart';

void main() {
  NormalizationPlan normalize(
    List<int> pts, {
    required int lastDuration,
    int playbackZeroUs = 0,
    VideoRate? guessedRate,
    List<({int startMs, int endMs})>? keepRanges,
    int? cap,
    double speed = 1,
  }) => NormalizationPlan.fromDecoded(
    source: SourceDescriptor(
      video: (index: 3, id: 21),
      audio: (index: 1, id: 19),
      audioChannels: 2,
      audioTrackCount: 2,
      playbackZeroUs: playbackZeroUs,
      firstDisplayedPts: pts.first,
      timeBaseNumerator: 1,
      timeBaseDenominator: 1000,
      codedWidth: 1280,
      codedHeight: 720,
    ),
    sourcePts: Int64List.fromList(pts),
    lastDecodedDuration: lastDuration,
    guessedRate: guessedRate,
    speed: VideoRate.speed(speed),
    keepRanges: keepRanges,
    retainedSecondsCap: cap,
  );

  test('quantized 29.97 WebM keeps each frame exactly once', () {
    int pts(int i) => (i * 1001 + 15) ~/ 30;
    final frozen = normalize(
      List.generate(1800, pts),
      lastDuration: pts(1800) - pts(1799),
      guessedRate: VideoRate(30000, 1001),
    );
    expect(frozen.quantizedCfr, isTrue);
    expect(frozen.exactCfr, isFalse);
    expect(
      (frozen.outputRate.numerator, frozen.outputRate.denominator),
      (30000, 1001),
    );
    expect(frozen.frameIdentities, List.generate(1800, (i) => i));
  });

  test('VFR uses median interval and holds across long display gaps', () {
    final frozen = normalize([0, 33, 66, 500, 534], lastDuration: 33);
    expect(frozen.quantizedCfr, isFalse);
    expect(
      (frozen.outputRate.numerator, frozen.outputRate.denominator),
      (30000, 1001),
    );
    expect(frozen.frameCount, 17);
    expect(frozen.frameIdentities, [0, 1, ...List.filled(13, 2), 3, 4]);
    expect(frozen.spans.single.outputEndSample, 27216);
  });

  test('Studio time zero includes leading audio and a sub-frame selection', () {
    final frozen = normalize(
      [1100, 1140, 1180, 1220],
      lastDuration: 40,
      playbackZeroUs: 1000000,
      keepRanges: [(startMs: 102, endMs: 103)],
    );
    expect(frozen.frameIdentities, [0]);
    final span = frozen.spans.single;
    expect(span.sourceStartTicks.round(), 1102);
    expect(span.sourceEndTicks.round(), 1103);
    expect(span.sourceStartSample, 96);
    expect(span.sourceEndSample, 144);
    expect(span.outputEndSample, 48);
  });

  test('cumulative rounding picks slots inside each retained span', () {
    final frozen = normalize(
      [0, 40, 80, 120, 160],
      lastDuration: 40,
      keepRanges: [
        (startMs: 2, endMs: 24),
        (startMs: 82, endMs: 104),
        (startMs: 122, endMs: 144),
      ],
      speed: 1.25,
    );
    expect(frozen.frameIdentities, [0, 3]);
    expect(frozen.spans.map((span) => span.slotEnd), [1, 1, 2]);
    expect(frozen.spans.map((span) => span.outputEndSample), [
      1056,
      2112,
      3168,
    ]);
    expect(
      (frozen.outputRate.numerator, frozen.outputRate.denominator),
      (125, 4),
    );
  });

  test('retained duration allows a short trim of a long clip', () {
    final pts = List.generate(18000, (i) => i * 40);
    expect(
      () => normalize(pts, lastDuration: 40),
      throwsA(
        isA<PreparedVideoInvalid>().having(
          (error) => error.issue,
          'issue',
          VideoEnhancementInputIssue.duration,
        ),
      ),
    );
    final frozen = normalize(
      pts,
      lastDuration: 40,
      keepRanges: [(startMs: 690000, endMs: 700000)],
    );
    expect(frozen.frameCount, 250);
    expect(frozen.frameIdentities.first, 17250);
    expect(frozen.frameIdentities.last, 17499);
  });

  test('late trim keeps verified source cadence across a discarded hour', () {
    const prefixFrames = 100000;
    const lateStart = 4000000;
    final frozen = normalize(
      [
        for (var i = 0; i < prefixFrames; i++) i * 40,
        for (var i = 0; i < 300; i++) lateStart + i * 20,
      ],
      lastDuration: 20,
      guessedRate: VideoRate(50, 1),
      keepRanges: [(startMs: lateStart + 1000, endMs: lateStart + 2000)],
    );

    expect(frozen.exactCfr || frozen.quantizedCfr, isFalse);
    expect(
      (frozen.sourceRate.numerator, frozen.sourceRate.denominator),
      (25, 1),
    );
    expect(frozen.frameCount, 25);
    expect(frozen.frameIdentities.first, prefixFrames + 51);
    expect(frozen.frameIdentities.last, prefixFrames + 99);
    expect(frozen.spans.single.sourceStartSample, 192048000);
    expect(frozen.spans.single.outputEndSample, 48000);
  });

  test(
    'verified cadence fills an unknown final duration and rejects missing PTS',
    () {
      final frozen = normalize([-120, -80, -40], lastDuration: 0);
      expect(frozen.exactCfr, isTrue);
      expect(frozen.frameCount, 3);
      expect(frozen.spans.single.sourceEndTicks.round(), 0);
      expect(
        () => normalize([0, -0x8000000000000000], lastDuration: 40),
        throwsA(
          isA<PreparedVideoInvalid>().having(
            (error) => error.issue,
            'issue',
            VideoEnhancementInputIssue.timing,
          ),
        ),
      );
      expect(
        () => normalize([0, 40, 120], lastDuration: 0),
        throwsA(
          isA<PreparedVideoInvalid>().having(
            (error) => error.issue,
            'issue',
            VideoEnhancementInputIssue.timing,
          ),
        ),
      );
    },
  );

  test('GIF caps selected source duration before speed', () {
    final frozen = normalize(
      List.generate(1500, (i) => i * 40),
      lastDuration: 40,
      cap: 40,
      speed: 2,
    );
    expect(frozen.frameCount, 1000);
    expect(frozen.spans.single.sourceEndTicks.round(), 40000);
    expect(frozen.outputRate.numerator, 50);
  });

  test('source tier checks unrounded dimensions and duration', () {
    const cpu = VideoEnhancementTier.cpu;
    const gpu = VideoEnhancementTier.gpu;
    expect(cpu.accepts(width: 853, height: 479, durationMs: 600000), isTrue);
    expect(
      cpu.accepts(width: 480, height: 854, durationMs: 600000.001),
      isFalse,
    );
    expect(cpu.accepts(width: 480, height: 855, durationMs: 1), isFalse);
    expect(gpu.accepts(width: 720, height: 1280, durationMs: 600000), isTrue);
    expect(gpu.accepts(width: 1280, height: 721, durationMs: 1), isFalse);
  });

  VideoEnhancementTimeline timeline(
    List<({int startMs, int endMs})>? ranges, {
    int? cap,
  }) => VideoEnhancementTimeline(
    videoStreamIndex: 0,
    audioStreamIndex: 2,
    audioChannels: 2,
    ambiguousAudio: false,
    firstPts: 60000,
    timeBaseNumerator: 1,
    timeBaseDenominator: 30000,
    frameDurationTicks: 1001,
    sourceFrameCount: 18000,
    speedFactor: 1.25,
    keepRanges: ranges,
    retainedSecondsCap: cap,
  );

  test(
    'half-open frame starts, touching ranges and cut at window boundary',
    () {
      final frozen = timeline([
        (startMs: 0, endMs: 101),
        (startMs: 102, endMs: 300),
        (startMs: 401, endMs: 530),
      ]);
      expect(frozen.ranges, [(start: 0, end: 9), (start: 13, end: 16)]);
      expect(frozen.retainedFrameCount, 12);
      expect(frozen.firstPts, 60000);
      expect(frozen.samplesAtFrame(9), 14414);
      expect(frozen.outputSampleCount, 15375);
      expect(
        (frozen.outputRate.numerator, frozen.outputRate.denominator),
        (37500, 1001),
      );
    },
  );

  test('GIF cap retains whole frames and precedes speed', () {
    final frozen = timeline(null, cap: 40);
    expect(frozen.retainedFrameCount, 1198);
    expect(frozen.outputDurationMs, 31979);
  });

  test('sub-frame selection without a frame start fails', () {
    expect(
      () => timeline([(startMs: 2, endMs: 30)]),
      throwsA(isA<PreparedVideoInvalid>()),
    );
  });

  final probe = Platform.environment['GM_FRAME_PROBE_DLL'];
  final ffmpeg = Platform.environment['GM_FFMPEG_EXE'];
  test(
    '854x398 resize accepts aspect rounding and identifies anamorphic video',
    () async {
      final directory = await Directory.systemTemp.createTemp('timeline_sar_');
      addTearDown(() => directory.delete(recursive: true));
      for (final anamorphic in [false, true]) {
        final input = '${directory.path}/$anamorphic.mp4';
        final result = await Process.run(ffmpeg!, [
          '-v',
          'error',
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=1258x587:rate=30',
          '-vf',
          anamorphic ? 'scale=854:-2,setsar=4/3' : 'scale=854:-2',
          '-frames:v',
          '3',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          input,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final scan = scanVideoEnhancementTimeline(
          libraryPath: probe!,
          inputPath: input,
          tier: VideoEnhancementTier.cpu,
          width: 854,
          height: 398,
          speed: 1,
          cancelled: () => false,
        );
        if (anamorphic) {
          await expectLater(
            scan,
            throwsA(
              isA<PreparedVideoInvalid>().having(
                (error) => error.issue,
                'issue',
                VideoEnhancementInputIssue.pixelAspect,
              ),
            ),
          );
        } else {
          final timeline = await scan;
          expect(timeline.retainedFrameCount, 3);
          expect(timeline.sourceRate.numerator, 30);
          expect(timeline.sourceRate.denominator, 1);
        }
      }
    },
    skip: !Platform.isWindows || probe == null || ffmpeg == null,
  );
  test(
    'strict scan checks ten minutes in rational ticks',
    () async {
      final directory = await Directory.systemTemp.createTemp('timeline_');
      addTearDown(() => directory.delete(recursive: true));
      for (final ticks in [600000, 600001]) {
        final input = '${directory.path}/$ticks.mov';
        final writer = await VideoFrameWriter.open(
          probe!,
          input,
          3,
          5,
          1,
          1000,
        );
        await writer.write(Uint8List(45), 0, ticks);
        await writer.finish();
        final scan = scanVideoEnhancementTimeline(
          libraryPath: probe,
          inputPath: input,
          tier: VideoEnhancementTier.cpu,
          width: 3,
          height: 5,
          speed: 1,
          cancelled: () => false,
        );
        if (ticks == 600000) {
          expect((await scan).frameDurationTicks, ticks);
        } else {
          await expectLater(scan, throwsA(isA<PreparedVideoInvalid>()));
        }
      }
    },
    skip: !Platform.isWindows || probe == null,
  );
}
