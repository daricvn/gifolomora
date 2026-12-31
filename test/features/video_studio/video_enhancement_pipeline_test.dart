import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_eligibility.dart';
import 'package:gifolomora/core/services/upscale/video_enhancement_pipeline.dart';
import 'package:gifolomora/core/services/upscale/video_execution_policy.dart';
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

class _FailingSource extends Source {
  _FailingSource(super.frames, super.events);
  @override
  Future<TimestampedVideoFrame?> read() async {
    if (position == 1) throw StateError('replay failed');
    return super.read();
  }
}

class _BlockedSink extends Sink {
  _BlockedSink(super.events);
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> write(TimestampedVideoFrame frame) async {
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
    await super.write(frame);
  }
}

class _CancellationAwareSession extends Session {
  _CancellationAwareSession(super.events) : super(windowSize: 1);
  final started = Completer<void>();
  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    started.complete();
    while (!cancelled()) {
      await Future<void>.delayed(Duration.zero);
    }
    throw const VideoInferenceCancelled();
  }
}

class _BlockedSession extends Session {
  _BlockedSession(super.events) : super(windowSize: 1);
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<List<Float32List>> enhanceWindow({
    required int width,
    required int height,
    required List<Float32List> frames,
    required bool Function() cancelled,
  }) async {
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
    return super.enhanceWindow(
      width: width,
      height: height,
      frames: frames,
      cancelled: cancelled,
    );
  }
}

VideoExecutionPolicy _lookaheadPolicy({bool twoSessions = false}) {
  final key = (
    modelHash: 'model',
    runtimeHash: 'runtime',
    device: VideoModelDevice.cpu,
    gpuDriver: '',
    width: 1,
    height: 1,
    hardware: (cpuClass: 'test', physicalCores: 8, logicalCores: 8),
    intraOpThreads: twoSessions ? 3 : 0,
    sessions: twoSessions ? 2 : 1,
    lookahead: true,
  );
  return VideoExecutionPolicy.qualify(
    key: key,
    profiles: [
      VideoExecutionProfile(
        key: key,
        peakCommitBytes: 10,
        remainingDemandBytes: 10,
        gpuDemandBytes: 0,
        timeRatioToBestSerial: 0.5,
      ),
    ],
    headroom: () =>
        (availableRam: 1000, remainingCommit: 1000, batterySaver: false),
  );
}

void main() {
  test(
    'cancel during inference settles prefetched read and discards output',
    () async {
      final events = <String>[];
      final source = Source(List.generate(4, frame), events);
      final session = _BlockedSession(events);
      final sink = Sink(events);
      var cancelled = false;
      final run = enhanceVideoIntervals(
        width: 1,
        height: 1,
        intervals: [source],
        sink: sink,
        openSession: () async => session,
        cancelled: () => cancelled,
        executionPolicy: _lookaheadPolicy(),
      );
      await session.started.future;
      cancelled = true;
      session.release.complete();
      await expectLater(run, throwsA(isA<VideoInferenceCancelled>()));
      expect(sink.success, isFalse);
      expect(events, ['session close', 'source close', 'finish']);
    },
  );

  test('prefetch error survives cancellation of in-flight inference', () async {
    final events = <String>[];
    final session = _CancellationAwareSession(events);
    final sink = Sink(events);
    final run = enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [_FailingSource(List.generate(2, frame), events)],
      sink: sink,
      openSession: () async => session,
      cancelled: () => false,
      executionPolicy: _lookaheadPolicy(),
    );
    await session.started.future;
    await expectLater(
      run,
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'replay failed'),
      ),
    );
    expect(sink.success, isFalse);
  });

  test('prefetch failure stops dispatch and discards output', () async {
    final events = <String>[];
    final first = _BlockedSession(events);
    final second = Session(events, windowSize: 1);
    final sink = Sink(events);
    var opened = 0;
    final run = enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [_FailingSource(List.generate(3, frame), events)],
      sink: sink,
      openSession: () async => opened++ == 0 ? first : second,
      cancelled: () => false,
      executionPolicy: _lookaheadPolicy(twoSessions: true),
    );
    await first.started.future;
    await Future<void>.delayed(Duration.zero);
    first.release.complete();
    await expectLater(
      run,
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'replay failed'),
      ),
    );
    expect(second.counts, isEmpty);
    expect(sink.success, isFalse);
  });

  test('blocked output keeps prefetch bounded', () async {
    final events = <String>[];
    final source = Source(List.generate(4, frame), events);
    final sink = _BlockedSink(events);
    final first = Session(events, windowSize: 1);
    final second = Session(events, windowSize: 1);
    var opened = 0;
    final run = enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [source],
      sink: sink,
      openSession: () async => opened++ == 0 ? first : second,
      cancelled: () => false,
      executionPolicy: _lookaheadPolicy(twoSessions: true),
    );
    await sink.started.future;
    await Future<void>.delayed(Duration.zero);
    expect(source.position, 2);
    sink.release.complete();
    await run;
    expect(sink.frames.map((f) => f.pts), [0, 1, 2, 3]);
  });

  test('reversed window completion waits for oldest output', () async {
    final events = <String>[];
    final first = _BlockedSession(events);
    final second = Session(events, windowSize: 1);
    final sink = Sink(events);
    var opened = 0;
    final admissions = <int>[];
    final run = enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [Source(List.generate(2, frame), events)],
      sink: sink,
      openSession: () async => opened++ == 0 ? first : second,
      cancelled: () => false,
      executionPolicy: _lookaheadPolicy(twoSessions: true),
      onWindowReady: (workers, memory) => admissions.add(workers),
    );
    await first.started.future;
    await Future<void>.delayed(Duration.zero);
    expect(second.counts, [1]);
    expect(sink.frames, isEmpty);
    first.release.complete();
    await run;
    expect(sink.frames.map((f) => f.pts), [0, 1]);
    expect(sink.success, isTrue);
    expect(admissions, [2, 2]);
  });

  test('prefetch is bounded and keeps output ordered', () async {
    final events = <String>[];
    final source = Source(List.generate(4, frame), events);
    final session = _BlockedSession(events);
    final sink = Sink(events);
    final run = enhanceVideoIntervals(
      width: 1,
      height: 1,
      intervals: [source],
      sink: sink,
      openSession: () async => session,
      cancelled: () => false,
      executionPolicy: _lookaheadPolicy(),
    );
    await session.started.future;
    await Future<void>.delayed(Duration.zero);
    expect(source.position, 2);
    session.release.complete();
    await run;
    expect(sink.frames.map((f) => f.pts), [0, 1, 2, 3]);
    expect(sink.success, isTrue);
  });

  test('write failure cancels a prefetched inference before cleanup', () async {
    final events = <String>[];
    final first = _BlockedSession(events);
    final next = _CancellationAwareSession(events);
    final sink = Sink(events, onWrite: () => throw StateError('write failed'));
    var opened = 0;
    final failure = expectLater(
      enhanceVideoIntervals(
        width: 1,
        height: 1,
        intervals: [
          Source([frame(0), frame(1)], events),
        ],
        sink: sink,
        openSession: () async => opened++ == 0 ? first : next,
        cancelled: () => false,
        executionPolicy: _lookaheadPolicy(twoSessions: true),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'write failed',
        ),
      ),
    );
    await next.started.future;
    first.release.complete();
    await failure;
    expect(sink.success, isFalse);
    expect(events, [
      'session close',
      'session close',
      'source close',
      'finish',
    ]);
  });

  test('tile descriptors preserve clipped margins and partial edges', () {
    final bands = videoTileBands(323, 131);
    expect(bands.map((b) => b.length), [3, 3]);
    final first = bands.first.first;
    expect(
      [
        first.x,
        first.y,
        first.endX,
        first.endY,
        first.left,
        first.top,
        first.right,
        first.bottom,
      ],
      [0, 0, 128, 128, 0, 0, 160, 131],
    );
    final last = bands.last.last;
    expect(
      [
        last.x,
        last.y,
        last.endX,
        last.endY,
        last.left,
        last.top,
        last.right,
        last.bottom,
      ],
      [256, 128, 323, 131, 224, 96, 323, 131],
    );
  });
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
