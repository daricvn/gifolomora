import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_command.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_dll_backend.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_service.dart';
import 'package:gifolomora/core/services/ffmpeg/video_enhancement_audio_copy.dart';
import 'package:gifolomora/core/services/ffmpeg/video_enhancement_pcm.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:image/image.dart' show ChannelOrder, GifDecoder, Image;
import 'package:path/path.dart' as p;

void main() {
  late Directory scratch;
  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('enhancement_encoding_');
  });
  tearDown(() => scratch.delete(recursive: true));

  test('GIF palette and render share sharpened Spline filters', () {
    final commands = FfmpegCommand.videoEditToGif(
      inputPath: 'input.mov',
      outputPath: 'output.gif',
      palettePath: 'palette.bmp',
      rotationQuarterTurns: 1,
      scaleW: 320,
      enhanceSpline: true,
    );
    const filters =
        'transpose=clock,unsharp=5:5:0.25:5:5:0,fps=15,scale=320:-2:flags=spline';
    expect(
      commands.palettePass,
      contains('$filters,palettegen=stats_mode=diff'),
    );
    expect(
      commands.renderPass[commands.renderPass.indexOf('-filter_complex') + 1],
      contains(filters),
    );
  });

  test('GIF replay skips sampling in both passes', () {
    final commands = FfmpegCommand.videoEditToGif(
      inputPath: 'replay.mov',
      outputPath: 'output.gif',
      palettePath: 'palette.bmp',
      alreadySampled: true,
      speedFactor: 1.5,
    );
    expect(commands.palettePass.join(' '), contains('setpts=0.666667*PTS'));
    expect(commands.renderPass.join(' '), contains('setpts=0.666667*PTS'));
    expect(commands.palettePass.join(' '), isNot(contains('fps=')));
    expect(commands.renderPass.join(' '), isNot(contains('fps=')));
  });

  test(
    'PCM joins round cumulatively and fill absent slices with silence',
    () async {
      final source = File(p.join(scratch.path, 'source.pcm'));
      final target = File(p.join(scratch.path, 'retained.pcm'));
      final pcm = Int16List.fromList(List.generate(10000, (i) => i + 1));
      await source.writeAsBytes(pcm.buffer.asUint8List());
      final complete = await joinEnhancementPcm(
        input: source,
        output: target,
        spans: [
          (sourceStart: 0, sourceEnd: 1602, outputStart: 0, outputEnd: 1602),
          (
            sourceStart: 8008,
            sourceEnd: 9610,
            outputStart: 1602,
            outputEnd: 3203,
          ),
          (
            sourceStart: 16016,
            sourceEnd: 17618,
            outputStart: 3203,
            outputEnd: 4805,
          ),
        ],
        channels: 1,
        cancelled: () => false,
      );
      expect(complete, isTrue);
      final samples = (await target.readAsBytes()).buffer.asInt16List();
      expect(samples.length, 4805);
      expect(samples.sublist(0, 1602), orderedEquals(pcm.sublist(0, 1602)));
      expect(
        samples.sublist(1602, 3203),
        orderedEquals(pcm.sublist(8008, 9609)),
      );
      expect(samples.sublist(3203), everyElement(0));
    },
  );

  final ffmpeg = File('assets/bin/windows/ffmpeg.exe').absolute;
  final nativeAvailable = Platform.isWindows && ffmpeg.existsSync();
  final shim = Platform.environment['GM_SHIM_DLL_PATH'];
  test(
    'staged audio preparation rejects an external concat reference',
    () async {
      final backend = FfmpegDllBackend(dllPath: shim!);
      addTearDown(backend.dispose);
      final clip = File(p.join(scratch.path, 'clip.wav'));
      final playlist = File(p.join(scratch.path, 'playlist.media'));
      final output = File(p.join(scratch.path, 'output.pcm'));
      final built = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=duration=0.1',
        clip.path,
      ], clip.path);
      expect(built.isOk, isTrue);
      await playlist.writeAsString("ffconcat version 1.0\nfile 'clip.wav'\n");
      final args = [
        '-y',
        '-i',
        playlist.path,
        '-map',
        '0:a:0',
        '-f',
        's16le',
        output.path,
      ];
      expect((await backend.run(args, output.path)).isOk, isTrue);
      await output.delete();
      final staged = await backend.run([
        '-gm-staged-inputs',
        ...args,
      ], output.path);
      expect(staged.isErr, isTrue);
      expect(await output.exists(), isFalse);
    },
    skip: !nativeAvailable || shim == null,
  );
  test(
    'packet copy preserves ALAC payload and rejects a sub-packet cut',
    () async {
      final backend = FfmpegDllBackend(dllPath: shim!);
      addTearDown(backend.dispose);
      final service = FfmpegService(backend, TempFileService());
      final source = File(p.join(scratch.path, 'source.mp4'));
      final silent = File(p.join(scratch.path, 'video.mp4'));
      final output = File(p.join(scratch.path, 'output.mp4'));
      final built = await backend.run([
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=size=64x64:rate=25',
        '-f',
        'lavfi',
        '-i',
        'sine=sample_rate=48000',
        '-t',
        '1',
        '-c:v',
        'libx264',
        '-c:a',
        'alac',
        source.path,
      ], source.path);
      expect(
        built.isOk,
        isTrue,
        reason: built.isErr ? built.error.stderr : null,
      );
      final video = await backend.run([
        '-y',
        '-i',
        source.path,
        '-map',
        '0:v:0',
        '-c:v',
        'copy',
        silent.path,
      ], silent.path);
      expect(video.isOk, isTrue);
      Future<EnhancementAudioCopy?> manifest(
        File file,
        int sampleCount, {
        bool exact = false,
        List<AudioCopySpan>? selection,
      }) => service.inspectEnhancementAudioCopy(
        input: file,
        scratchPath: p.join(scratch.path, 'packets.txt'),
        stream: 'a:0',
        sampleCount: sampleCount,
        webm: false,
        cancelled: () => false,
        exact: exact,
        selection: selection,
      );
      final sourcePackets = await manifest(source, 48000);
      expect(sourcePackets, isNotNull);
      expect(await manifest(source, 47999), isNull);
      final muxed = await service.remuxEnhancementAudio(
        video: silent,
        audio: source,
        outputPath: output.path,
        webm: false,
        sampleCount: 48000,
        streamIndex: 1,
      );
      expect(
        muxed.isOk,
        isTrue,
        reason: muxed.isErr ? muxed.error.stderr : null,
      );
      final resultPackets = await manifest(output, 48000, exact: true);
      expect(resultPackets, isNotNull);
      expect(sourcePackets!.matches(resultPackets!), isTrue);
      expect((await service.probe(output))?.durationMs, 1000);
      for (final spans in [
        [(start: 4096, end: 12288, outputStart: 0)],
        [
          (start: 4096, end: 8192, outputStart: 0),
          (start: 12288, end: 16384, outputStart: 4096),
        ],
      ]) {
        final selected = await manifest(source, 8192, selection: spans);
        expect(selected, isNotNull);
        final cut = await service.remuxEnhancementAudio(
          video: silent,
          audio: source,
          outputPath: output.path,
          webm: false,
          sampleCount: 8192,
          streamIndex: 1,
          copySelection: selected,
        );
        expect(cut.isOk, isTrue, reason: cut.isErr ? cut.error.stderr : null);
        final actual = await manifest(output, 8192, exact: true);
        expect(actual, isNotNull);
        expect(selected!.matches(actual!), isTrue);
      }
      expect(
        await manifest(
          source,
          4096,
          selection: [(start: 4097, end: 8193, outputStart: 0)],
        ),
        isNull,
      );
    },
    skip: !nativeAvailable || shim == null,
  );
  Future<void> runFfmpeg(List<String> args) async {
    final result = await Process.run(ffmpeg.path, ['-v', 'error', ...args]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  test(
    'normalized PCM follows a nonzero video origin, late starts, and empty spans',
    () async {
      final input = p.join(scratch.path, 'source.mov');
      for (final delay in [2.2, 3.2]) {
        await runFfmpeg([
          '-y',
          '-f',
          'lavfi',
          '-itsoffset',
          '2',
          '-i',
          'color=s=32x24:r=30000/1001:d=1',
          '-f',
          'lavfi',
          '-itsoffset',
          '$delay',
          '-i',
          'sine=frequency=440:sample_rate=48000:duration=0.25',
          '-c:v',
          'libx264',
          '-c:a',
          'pcm_s16le',
          input,
        ]);
        final output = p.join(scratch.path, 'audio.pcm');
        await runFfmpeg(
          FfmpegCommand.enhancementSourceAudio(
            inputPath: input,
            outputPath: output,
            streamIndex: 1,
            channels: 1,
            originTicks: 60000,
            timeBaseNumerator: 1,
            timeBaseDenominator: 30000,
            endSample: 48048,
          ),
        );
        final data = (await File(output).readAsBytes()).buffer.asInt16List();
        if (delay == 2.2) {
          expect(data.length, 21600);
          expect(data.take(9600), everyElement(0));
          expect(data.skip(9600).any((sample) => sample.abs() > 100), isTrue);
        } else {
          expect(data, isEmpty);
        }
      }
    },
    skip: !nativeAvailable,
  );

  for (final webm in [false, true]) {
    test(
      'fractional CFR ${webm ? 'WebM' : 'MP4'} keeps decoded audio and flash in sync',
      () async {
        const width = 33;
        const height = 25;
        const frameBytes = width * height * 3;
        const count = 30;
        const flash = 12;
        final frames = Uint8List(frameBytes * count)
          ..fillRange(frameBytes * flash, frameBytes * (flash + 1), 235);
        final raw = File(p.join(scratch.path, 'frames.rgb'));
        await raw.writeAsBytes(frames);
        final pulse = enhancementSamplesAtFrame(flash, 1001, 30000);
        final pcm = Int16List(48048 * 2)
          ..fillRange(pulse * 2, (pulse + 128) * 2, 16000);
        final audio = File(p.join(scratch.path, 'audio.pcm'));
        await audio.writeAsBytes(pcm.buffer.asUint8List());
        final output = p.join(
          scratch.path,
          webm ? 'output.webm' : 'output.mp4',
        );
        final args = FfmpegCommand.streamVideoEnhancement(
          outputPath: output,
          width: width,
          height: height,
          frameRateNumerator: 30000,
          frameRateDenominator: 1001,
          webm: webm,
          audioPath: audio.path,
          audioChannels: 2,
          audioSampleCount: 48048,
        );
        // Exercise the exact codec/filter command independently of the worker
        // transport. The input data is identical to what the pipe delivers.
        args[args.indexOf('pipe:0')] = raw.path;
        await runFfmpeg(args);
        final decodedVideo = p.join(scratch.path, 'decoded.rgb');
        final decodedAudio = p.join(scratch.path, 'decoded.pcm');
        await runFfmpeg([
          '-i',
          output,
          '-map',
          '0:v:0',
          '-fps_mode',
          'passthrough',
          '-pix_fmt',
          'rgb24',
          '-f',
          'rawvideo',
          decodedVideo,
          '-map',
          '0:a:0',
          '-c:a',
          'pcm_s16le',
          '-f',
          's16le',
          decodedAudio,
        ]);
        final decoded = await File(decodedVideo).readAsBytes();
        expect(decoded.length, frames.length);
        expect(decoded[flash * frameBytes], greaterThan(200));
        expect(decoded[(flash - 1) * frameBytes], lessThan(10));
        final samples = (await File(
          decodedAudio,
        ).readAsBytes()).buffer.asInt16List();
        final firstPulse =
            samples.indexWhere((sample) => sample.abs() > 1000) ~/ 2;
        expect(firstPulse, greaterThan(0));
        expect((firstPulse - pulse).abs(), lessThan(1602));
        // AAC can return the padded tail of its last full packet. Opus
        // carries discard padding so its decoded count is exact.
        final sampleCount = samples.length ~/ 2;
        expect(sampleCount, webm ? 48048 : inInclusiveRange(48048, 49071));
      },
      skip: !nativeAvailable,
    );
  }

  test(
    'a one-frame cut at double speed retains a decodable audio track',
    () async {
      final raw = File(p.join(scratch.path, 'frame.rgb'));
      await raw.writeAsBytes(Uint8List(16 * 16 * 3));
      final pcm = Int16List(1602)..fillRange(100, 300, 16000);
      final audio = File(p.join(scratch.path, 'input.pcm'));
      await audio.writeAsBytes(pcm.buffer.asUint8List());
      final output = p.join(scratch.path, 'output.webm');
      final args = FfmpegCommand.streamVideoEnhancement(
        outputPath: output,
        width: 16,
        height: 16,
        frameRateNumerator: 30000,
        frameRateDenominator: 1001,
        speedNumerator: 2,
        webm: true,
        audioPath: audio.path,
        audioChannels: 1,
        audioSampleCount: 801,
      );
      args[args.indexOf('pipe:0')] = raw.path;
      await runFfmpeg(args);
      final decoded = p.join(scratch.path, 'decoded.pcm');
      await runFfmpeg([
        '-i',
        output,
        '-map',
        '0:a:0',
        '-c:a',
        'pcm_s16le',
        '-f',
        's16le',
        decoded,
      ]);
      final data = (await File(decoded).readAsBytes()).buffer.asInt16List();
      expect(data.length, 801);
      expect(data.any((sample) => sample.abs() > 1000), isTrue);
    },
    skip: !nativeAvailable,
  );

  test(
    'lossless GIF replay selects the same frames as ordinary FPS before speed',
    () async {
      const width = 32;
      const height = 24;
      const count = 60;
      const bytesPerFrame = width * height * 3;
      final frames = Uint8List(bytesPerFrame * count);
      for (var frame = 0; frame < count; frame++) {
        frames.fillRange(
          bytesPerFrame * frame,
          bytesPerFrame * (frame + 1),
          frame * 4,
        );
      }
      final raw = File(p.join(scratch.path, 'source.rgb'));
      await raw.writeAsBytes(frames);
      for (final (numerator, denominator, fps, speed) in [
        (24, 1, 15, 1.0),
        (30000, 1001, 21, 1.5),
        (60, 1, 21, 0.5),
      ]) {
        final source = p.join(scratch.path, 'source.mov');
        final replay = p.join(scratch.path, 'replay.mov');
        await runFfmpeg([
          '-y',
          '-f',
          'rawvideo',
          '-pixel_format',
          'rgb24',
          '-video_size',
          '${width}x$height',
          '-framerate',
          '$numerator/$denominator',
          '-i',
          raw.path,
          '-c:v',
          'png',
          '-pix_fmt',
          'rgb24',
          '-video_track_timescale',
          '$numerator',
          source,
        ]);
        final replayArgs = FfmpegCommand.streamVideoEnhancement(
          outputPath: replay,
          width: width,
          height: height,
          frameRateNumerator: numerator,
          frameRateDenominator: denominator,
          replayFps: fps,
        );
        replayArgs[replayArgs.indexOf('pipe:0')] = raw.path;
        await runFfmpeg(replayArgs);
        Future<Image> render(String input, bool alreadySampled) async {
          final output = p.join(scratch.path, 'result.gif');
          final command = FfmpegCommand.videoEditToGif(
            inputPath: input,
            outputPath: output,
            palettePath: p.join(scratch.path, 'palette.bmp'),
            fps: fps,
            speedFactor: speed,
            alreadySampled: alreadySampled,
          );
          await runFfmpeg(command.palettePass);
          await runFfmpeg(command.renderPass);
          return GifDecoder().decode(await File(output).readAsBytes())!;
        }

        final actual = await render(replay, true);
        final expected = await render(source, false);
        final context = '$numerator/$denominator fps → $fps fps at ${speed}x';
        expect(
          actual.frames.map((frame) => frame.frameDuration),
          orderedEquals(expected.frames.map((frame) => frame.frameDuration)),
          reason: context,
        );
        for (var i = 0; i < actual.frames.length; i++) {
          expect(
            actual.frames[i].getBytes(order: ChannelOrder.rgb),
            orderedEquals(expected.frames[i].getBytes(order: ChannelOrder.rgb)),
            reason: '$context, frame $i',
          );
        }
      }
    },
    skip: !nativeAvailable,
  );
}
