import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_pipeline.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

class Source implements VideoIntervalSource {
  Source(this.frames, this.events);
  final List<TimestampedVideoFrame> frames;
  final List<String> events;
  int position = 0;
  @override
  Future<TimestampedVideoFrame?> read() async =>
      position == frames.length ? null : frames[position++];
  @override
  Future<void> close() async {
    events.add('source close');
  }
}

class Sink implements VideoEnhancementSink {
  Sink(this.events, {this.onWrite});
  final List<String> events;
  final void Function()? onWrite;
  final frames = <TimestampedVideoFrame>[];
  bool? success;
  @override
  Future<void> write(TimestampedVideoFrame frame) async {
    frames.add(frame);
    onWrite?.call();
  }

  @override
  Future<void> finish({required bool success}) async {
    this.success = success;
    events.add('finish');
  }
}

class Session implements VideoWindowSession {
  Session(this.events, {this.onRun, this.windowSize = 9});
  @override
  final int windowSize;
  final List<String> events;
  final void Function()? onRun;
  final counts = <int>[];
  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    counts.add(frames.length);
    onRun?.call();
    return frames
        .map(
          (frame) =>
              Float32List.fromList(List.generate(48, (i) => frame[i ~/ 16])),
        )
        .toList();
  }

  @override
  Future<void> close() async {
    events.add('session close');
  }
}

TimestampedVideoFrame frame(int pts, {bool startsWindow = false}) =>
    TimestampedVideoFrame(
      rgb: Uint8List.fromList([pts, 2, 3]),
      pts: pts,
      duration: pts + 1,
      startsWindow: startsWindow,
    );

void main() {
  test(
    'format boundary starts a fresh window without dropping a frame',
    () async {
      final events = <String>[];
      final session = Session(events);
      final sink = Sink(events);
      await enhanceVideoIntervals(
        width: 1,
        height: 1,
        intervals: [
          Source([frame(0), frame(1, startsWindow: true), frame(2)], events),
        ],
        sink: sink,
        openSession: () async => session,
        cancelled: () => false,
      );
      expect(session.counts, [1, 2]);
      expect(sink.frames.map((f) => f.pts), [0, 1, 2]);
    },
  );
  test('uses the full fifteen-frame window reported by the session', () async {
    final events = <String>[];
    final session = Session(events, windowSize: 15);
    final sink = Sink(events);
    await enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [Source(List.generate(17, frame), events)],
      sink: sink,
      openSession: () async => session,
      cancelled: () => false,
    );
    expect(session.counts, [15, 2]);
    expect(sink.frames, hasLength(17));
  });
  test('1080p output bounds apply in both orientations', () {
    expect(videoEnhancementOutputSupported(1920, 1080), isTrue);
    expect(videoEnhancementOutputSupported(1080, 1920), isTrue);
    expect(videoEnhancementOutputSupported(1921, 1080), isFalse);
    expect(videoEnhancementOutputSupported(1081, 1920), isFalse);
    expect(videoEnhancementOutputSupported(1920, 1081), isFalse);
  });

  test(
    'tiles stitch RGB pixels and timing across rows, edges and frames',
    () async {
      final dir = await Directory.systemTemp.createTemp('video_tiles_');
      addTearDown(() => dir.delete(recursive: true));
      final scratch = File('${dir.path}/window.rgb');
      const width = 323, height = 131;
      final events = <String>[];
      final session = _NearestNeighborSession();
      final sink = Sink(
        events,
        onWrite: () {
          expect(scratch.lengthSync(), width * height * 16 * 3 * 2);
        },
      );
      final input = [
        for (var i = 0; i < 2; i++)
          TimestampedVideoFrame(
            pts: i * 1001,
            duration: 1001,
            rgb: Uint8List.fromList(
              List.generate(width * height * 3, (j) => (j + i * 19) % 251),
            ),
          ),
      ];
      await enhanceVideoIntervals(
        width: width,
        height: height,
        intervals: [Source(input, events)],
        sink: sink,
        openSession: () async => session,
        cancelled: () => false,
        tileScratch: scratch,
      );
      expect(session.calls, 6);
      expect(sink.frames.map((f) => (f.pts, f.duration)), [
        (0, 1001),
        (1001, 1001),
      ]);
      for (var i = 0; i < input.length; i++) {
        final actual = sink.frames[i].rgb;
        final expected = Uint8List(width * height * 16 * 3);
        for (var y = 0; y < height * 4; y++) {
          for (var x = 0; x < width * 4; x++) {
            expected.setRange(
              (y * width * 4 + x) * 3,
              (y * width * 4 + x) * 3 + 3,
              input[i].rgb,
              ((y ~/ 4) * width + x ~/ 4) * 3,
            );
          }
        }
        expect(actual, expected);
      }
      expect(await scratch.exists(), isFalse);
    },
  );

  test('preserves timing and separates bounded interval windows', () async {
    final events = <String>[];
    final session = Session(events);
    final sink = Sink(events);
    await enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [
        Source(List.generate(17, frame), events),
        Source([frame(30)], events),
      ],
      sink: sink,
      openSession: () async => session,
      cancelled: () => false,
    );
    expect(session.counts, [9, 8, 1]);
    expect(sink.frames.map((f) => f.pts), [...List.generate(17, (i) => i), 30]);
    expect(sink.frames.map((f) => f.duration), [
      ...List.generate(17, (i) => i + 1),
      31,
    ]);
    expect(sink.frames.first.rgb.take(3), [0, 2, 3]);
    expect(sink.success, isTrue);
    expect(events, ['session close', 'source close', 'source close', 'finish']);
  });

  test(
    'cancellation discards output and closes session before cleanup',
    () async {
      final events = <String>[];
      var cancelled = false;
      final session = Session(events, onRun: () => cancelled = true);
      final sink = Sink(events);
      await expectLater(
        enhanceVideoIntervals(
          width: 1,
          height: 1,
          intervals: [
            Source([frame(1)], events),
          ],
          sink: sink,
          openSession: () async => session,
          cancelled: () => cancelled,
        ),
        throwsA(isA<VideoInferenceCancelled>()),
      );
      expect(sink.frames, isEmpty);
      expect(sink.success, isFalse);
      expect(events, ['session close', 'source close', 'finish']);
    },
  );
}

class _NearestNeighborSession implements VideoWindowSession {
  @override
  int get windowSize => 9;
  int calls = 0;

  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    calls++;
    final plane = width * height;
    return [
      for (final frame in frames)
        Float32List.fromList(
          List.generate(plane * 48, (i) {
            final position = i % (plane * 16);
            final y = position ~/ (width * 4);
            final x = position % (width * 4);
            return frame[(i ~/ (plane * 16)) * plane + y ~/ 4 * width + x ~/ 4];
          }),
        ),
    ];
  }

  @override
  Future<void> close() async {}
}
