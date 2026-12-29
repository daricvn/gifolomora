import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/ffmpeg/ffmpeg_command.dart';

void main() {
  group('FfmpegCommand.stillImage', () {
    test('keeps caller paths and explicit single-frame orientation policy', () {
      final args = FfmpegCommand.stillImage(
        inputPath: '/job/input.png',
        outputPath: '/job/out.webp',
        filter: 'format=rgba,scale=3:5:flags=spline',
        encoder: 'libwebp',
        format: 'webp',
      );
      expect(
        args,
        containsAll(['-noautorotate', '-frames:v', '1', '-map_metadata', '-1']),
      );
      expect(
        args,
        containsAll(['-lossless', '1', '-c:v', 'libwebp', '-f', 'webp']),
      );
      expect(args.last, '/job/out.webp');
      expect(args.join(' '), contains('scale=3:5:flags=spline'));
    });

    test('uses high quality jpeg encoding', () {
      final args = FfmpegCommand.stillImage(
        inputPath: 'in.png',
        outputPath: 'out.jpg',
        filter: 'null',
        encoder: 'mjpeg',
        format: 'image2',
      );
      expect(args, containsAll(['-q:v', '2', '-pix_fmt', 'yuvj444p']));
    });
  });

  group('StillImageEncoding', () {
    test('maps JPEG quality endpoints to FFmpeg quantizer', () {
      final low = FfmpegCommand.stillImage(
        inputPath: 'in.png',
        outputPath: 'low.jpg',
        filter: 'null',
        encoding: StillImageEncoding.jpeg(70),
      );
      final high = FfmpegCommand.stillImage(
        inputPath: 'in.png',
        outputPath: 'high.jpg',
        filter: 'null',
        encoding: StillImageEncoding.jpeg(100),
      );
      expect(low, containsAll(['-q:v', '7', '-pix_fmt', 'yuvj444p']));
      expect(high, containsAll(['-q:v', '1', '-pix_fmt', 'yuvj444p']));
    });

    test('WebP lossy quality and lossless policies remain distinct', () {
      final lossy = FfmpegCommand.stillImage(
        inputPath: 'in.png',
        outputPath: 'lossy.webp',
        filter: 'null',
        encoding: StillImageEncoding.webp(lossless: false, quality: 37),
      );
      final lossless = FfmpegCommand.stillImage(
        inputPath: 'in.png',
        outputPath: 'lossless.webp',
        filter: 'null',
        encoding: StillImageEncoding.webp(lossless: true),
      );
      expect(lossy, containsAll(['-lossless', '0', '-quality', '37']));
      expect(lossless, containsAll(['-lossless', '1']));
      expect(lossless, isNot(contains('-quality')));
      expect(
        () => StillImageEncoding.webp(lossless: true, quality: 101),
        returnsNormally,
      );
    });

    test('raw model path uses same typed policy', () {
      final args = FfmpegCommand.stillImageRawRgba(
        rawPath: 'model.rgba',
        alphaPath: 'oriented.png',
        outputPath: 'quality.jpg',
        rawWidth: 8,
        rawHeight: 8,
        outputWidth: 2,
        outputHeight: 2,
        encoding: StillImageEncoding.jpeg(80),
        exactSourceAlpha: false,
      );
      expect(args, containsAll(['-q:v', '5', '-pix_fmt', 'yuvj444p']));
      expect(args.join(' '), contains('scale=2:2:flags=lanczos'));
    });
  });

  group('FfmpegCommand.imagesToGif', () {
    test('includes concat demuxer flags and paths', () {
      final args = FfmpegCommand.imagesToGif(
        concatFilePath: '/job/concat.txt',
        outputPath: '/job/output.gif',
      );
      expect(
        args,
        containsAll([
          '-f',
          'concat',
          '-safe',
          '0',
          '-i',
          '/job/concat.txt',
          '/job/output.gif',
        ]),
      );
    });

    test('no scale= prefix when width is null', () {
      final args = FfmpegCommand.imagesToGif(
        concatFilePath: '/job/concat.txt',
        outputPath: '/job/output.gif',
      );
      final filter = args.firstWhere((a) => a.contains('split'));
      expect(filter, isNot(startsWith('scale=')));
    });

    test('scale= injected when width given', () {
      final args = FfmpegCommand.imagesToGif(
        concatFilePath: '/job/concat.txt',
        outputPath: '/job/output.gif',
        width: 320,
      );
      final filter = args.firstWhere((a) => a.contains('scale'));
      expect(filter, contains('scale=320'));
    });

    test('filter contains palettegen and paletteuse', () {
      final args = FfmpegCommand.imagesToGif(
        concatFilePath: '/x',
        outputPath: '/y',
      );
      final filter = args.firstWhere((a) => a.contains('palettegen'));
      expect(filter, contains('paletteuse'));
    });

    test('-loop 0 (infinite loop)', () {
      final args = FfmpegCommand.imagesToGif(
        concatFilePath: '/x',
        outputPath: '/y',
      );
      final loopIdx = args.indexOf('-loop');
      expect(loopIdx, isNot(-1));
      expect(args[loopIdx + 1], equals('0'));
    });
  });

  group('FfmpegCommand.videoToGif', () {
    test('no seek flags when start/duration null', () {
      final args = FfmpegCommand.videoToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
      );
      expect(args, isNot(contains('-ss')));
      expect(args, isNot(contains('-t')));
    });

    test('-ss added when start provided', () {
      final args = FfmpegCommand.videoToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        start: const Duration(seconds: 2),
      );
      expect(args, contains('-ss'));
      expect(args, contains('2.000'));
    });

    test('-t added when duration provided', () {
      final args = FfmpegCommand.videoToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        duration: const Duration(milliseconds: 1500),
      );
      expect(args, contains('-t'));
      expect(args, contains('1.500'));
    });

    test('fps embedded in filter', () {
      final args = FfmpegCommand.videoToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        fps: 20,
      );
      final filter = args.firstWhere((a) => a.contains('fps='));
      expect(filter, contains('fps=20'));
    });

    test('scale= in filter when width given', () {
      final args = FfmpegCommand.videoToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        width: 480,
      );
      final filter = args.firstWhere((a) => a.contains('scale='));
      expect(filter, contains('scale=480'));
    });
  });

  group('FfmpegCommand.cropGif', () {
    test('filter contains crop dimensions in WxH:X:Y order', () {
      final args = FfmpegCommand.cropGif(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        x: 10,
        y: 20,
        cropWidth: 100,
        cropHeight: 80,
      );
      final filter = args.firstWhere((a) => a.contains('crop='));
      expect(filter, contains('crop=100:80:10:20'));
    });
  });

  group('FfmpegCommand.resize', () {
    test('width only → height=-1', () {
      final args = FfmpegCommand.resize(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        width: 320,
      );
      final filter = args.firstWhere((a) => a.contains('scale='));
      expect(filter, contains('scale=320:-1'));
    });

    test('both null → scale=-1:-1', () {
      final args = FfmpegCommand.resize(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
      );
      final filter = args.firstWhere((a) => a.contains('scale='));
      expect(filter, contains('scale=-1:-1'));
    });

    test('height only → width=-1', () {
      final args = FfmpegCommand.resize(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        height: 240,
      );
      final filter = args.firstWhere((a) => a.contains('scale='));
      expect(filter, contains('scale=-1:240'));
    });
  });

  group('FfmpegCommand.changeSpeed', () {
    test('2x speed → setpts=0.500000*PTS', () {
      final args = FfmpegCommand.changeSpeed(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        factor: 2.0,
      );
      final filter = args.firstWhere((a) => a.contains('setpts='));
      expect(filter, contains('setpts=0.500000'));
    });

    test('0.5x speed → setpts=2.000000*PTS', () {
      final args = FfmpegCommand.changeSpeed(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        factor: 0.5,
      );
      final filter = args.firstWhere((a) => a.contains('setpts='));
      expect(filter, contains('setpts=2.000000'));
    });
  });

  group('FfmpegCommand.reverseGif', () {
    test('filter contains reverse keyword', () {
      final args = FfmpegCommand.reverseGif(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
      );
      final filter = args.firstWhere((a) => a.contains('reverse'));
      expect(filter, contains('reverse'));
    });
  });

  group('FfmpegCommand.textOverlay', () {
    test('drawtext includes text, fontsize, fontcolor', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'Hello',
        fontFile: '/fonts/arial.ttf',
        fontSize: 48,
        fontColor: 'yellow',
        position: 'top',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains("text='Hello'"));
      expect(filter, contains('fontsize=48'));
      expect(filter, contains('fontcolor=yellow'));
    });

    test('colon in text is escaped', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'A:B',
        fontFile: '/f.ttf',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains(r'A\:B'));
    });

    test('apostrophe in text is single-quote-escaped (not bare backslash)', () {
      // Regression: ffmpeg treats `\` as literal inside '...', so `\'` leaves
      // the quote open and the trailing ,split gets swallowed → EINVAL (-22).
      // The literal apostrophe must be emitted as '\'' (close/escape/reopen).
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: "it's",
        fontFile: '/f.ttf',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains("text='it'\\''s'"));
      expect(filter, isNot(contains("\\'s'")));
    });

    test('top position: y=fontSize', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'Hi',
        fontFile: '/f.ttf',
        fontSize: 36,
        position: 'top',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains('y=36'));
    });

    test('bottom position: y=h-text_h-fontSize', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'Hi',
        fontFile: '/f.ttf',
        fontSize: 36,
        position: 'bottom',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains('y=h-text_h-36'));
    });

    test('center position: y=(h-text_h)/2', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'Hi',
        fontFile: '/f.ttf',
        position: 'center',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains('y=(h-text_h)/2'));
    });

    test('Windows font path backslashes converted and drive colon escaped', () {
      final args = FfmpegCommand.textOverlay(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        text: 'Hi',
        fontFile: r'C:\Windows\Fonts\arial.ttf',
      );
      final filter = args.firstWhere((a) => a.contains('drawtext='));
      expect(filter, contains(r'C\:/Windows/Fonts/arial.ttf'));
    });
  });

  group('FfmpegCommand.videoEdit textSpecs', () {
    test('drawtext bakes before crop/scale so text scales with content', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        cropX: 10,
        cropY: 20,
        cropW: 100,
        cropH: 80,
        textSpecs: const [
          DrawTextSpec(
            text: 'Hi',
            fontFile: '/f.ttf',
            x: 5,
            y: 6,
            fontSize: 30,
            fontColorHex: 'FFFFFF',
            strokeColorHex: '000000',
            strokeWidth: 0,
          ),
        ],
      );
      final vf = args[args.indexOf('-vf') + 1];
      expect(vf, contains('drawtext='));
      expect(vf.indexOf('drawtext='), lessThan(vf.indexOf('crop=')));
    });

    test('no drawtext when textSpecs null', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
      );
      final vf = args[args.indexOf('-vf') + 1];
      expect(vf, isNot(contains('drawtext=')));
    });
  });

  group('FfmpegCommand rotation', () {
    test('normalizes turns and maps clockwise quarter-turn filters', () {
      expect(FfmpegCommand.normalizeRotationQuarterTurns(-1), 3);
      expect(FfmpegCommand.normalizeRotationQuarterTurns(8), 0);
      final filters = <int, String>{
        1: 'transpose=clock',
        2: 'hflip,vflip',
        3: 'transpose=cclock',
      };
      for (final entry in filters.entries) {
        final args = FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          cropX: 10,
          cropY: 20,
          cropW: 100,
          cropH: 80,
          rotationQuarterTurns: entry.key,
        );
        final vf = args[args.indexOf('-vf') + 1];
        expect(vf, contains(entry.value));
        expect(vf.indexOf('crop='), lessThan(vf.indexOf(entry.value)));
        expect(vf.indexOf(entry.value), lessThan(vf.indexOf('scale=')));
      }
    });

    test(
      'video GIF palette and render passes share text, crop, turn, scale order',
      () {
        const specs = [
          DrawTextSpec(
            text: 'Hi',
            fontFile: '/f.ttf',
            x: 10,
            y: 12,
            fontSize: 20,
            fontColorHex: 'FFFFFF',
            strokeColorHex: '000000',
            strokeWidth: 1,
          ),
        ];
        final cmds = FfmpegCommand.videoEditToGif(
          inputPath: '/in.mp4',
          outputPath: '/out.gif',
          palettePath: '/p.bmp',
          cropX: 1,
          cropY: 2,
          cropW: 80,
          cropH: 60,
          scaleW: 320,
          rotationQuarterTurns: 1,
          textSpecs: specs,
        );
        final palette = cmds.palettePass[cmds.palettePass.indexOf('-vf') + 1];
        final render =
            cmds.renderPass[cmds.renderPass.indexOf('-filter_complex') + 1];
        for (final chain in [palette, render]) {
          expect(chain.indexOf('drawtext='), lessThan(chain.indexOf('crop=')));
          expect(
            chain.indexOf('crop='),
            lessThan(chain.indexOf('transpose=clock')),
          );
          expect(
            chain.indexOf('transpose=clock'),
            lessThan(chain.indexOf('fps=')),
          );
          expect(chain.indexOf('fps='), lessThan(chain.indexOf('scale=')));
        }
        expect(render, contains('transpose=clock'));
      },
    );

    test('GIF edit places crop before rotation and rotation before scale', () {
      final args = FfmpegCommand.gifEdit(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        cropX: 1,
        cropY: 2,
        cropW: 80,
        cropH: 60,
        scaleW: 320,
        rotationQuarterTurns: 2,
      );
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph.indexOf('crop='), lessThan(graph.indexOf('hflip,vflip')));
      expect(graph.indexOf('hflip,vflip'), lessThan(graph.indexOf('scale=')));
    });
  });

  group('FfmpegCommand.videoEdit volume', () {
    test('volume filter added to -af when changed and audio present', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        hasAudio: true,
        volume: 1.5,
      );
      final af = args[args.indexOf('-af') + 1];
      expect(af, contains('volume=1.500'));
    });

    test('volume chains after atempo when speed also changed', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        hasAudio: true,
        speedFactor: 2.0,
        volume: 0.5,
      );
      final af = args[args.indexOf('-af') + 1];
      expect(af.indexOf('atempo'), lessThan(af.indexOf('volume=')));
    });

    test('no -af when volume unchanged and no speed change', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        hasAudio: true,
      );
      expect(args.contains('-af'), isFalse);
    });

    test('volume ignored when no audio (-an)', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        volume: 2.0,
      );
      expect(args.contains('-an'), isTrue);
      expect(args.contains('-af'), isFalse);
    });
  });

  group('FfmpegCommand.videoEdit with keepRanges (cuts)', () {
    const twoRanges = <CutSegment>[
      (startMs: 0, endMs: 3000),
      (startMs: 5000, endMs: 10000),
    ];

    test('select+setpts prepended to -vf, no -ss/-t', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        keepRanges: twoRanges,
        startMs: 0,
        durationMs: 10000,
      );
      final vf = args[args.indexOf('-vf') + 1];
      expect(
        vf,
        contains(
          "select='between(t,0.000,3.000)+between(t,5.000,10.000)',setpts=N/FRAME_RATE/TB",
        ),
      );
      expect(args, isNot(contains('-ss')));
      expect(args, isNot(contains('-t')));
    });

    test('hasAudio → aselect+asetpts first in -af', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        hasAudio: true,
        keepRanges: twoRanges,
      );
      final af = args[args.indexOf('-af') + 1];
      expect(
        af,
        contains(
          "aselect='between(t,0.000,3.000)+between(t,5.000,10.000)',asetpts=N/SR/TB",
        ),
      );
    });

    test('videoEditToGif: select first in filtergraph, before fps', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.png',
        keepRanges: twoRanges,
      );
      final args = cmds.renderPass;
      final fc = args[args.indexOf('-filter_complex') + 1];
      expect(fc.indexOf('select='), lessThan(fc.indexOf('fps=')));
      expect(args, isNot(contains('-ss')));
      // Decode stops at the last keep range end (input-side -t).
      expect(args.indexOf('-t'), lessThan(args.indexOf('-i')));
      expect(args[args.indexOf('-t') + 1], equals('10.000'));
    });

    test('videoEditToGif: two passes share input opts and chain', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.png',
        startMs: 1000,
        durationMs: 5000,
        fps: 12,
        scaleW: 800,
      );
      final pal = cmds.palettePass;
      final ren = cmds.renderPass;
      // -ss/-t are input-side (before -i) on both passes.
      for (final args in [pal, ren]) {
        expect(args.indexOf('-ss'), lessThan(args.indexOf('-i')));
        expect(args[args.indexOf('-ss') + 1], equals('1.000'));
        expect(args.indexOf('-t'), lessThan(args.indexOf('-i')));
        expect(args[args.indexOf('-t') + 1], equals('5.000'));
      }
      // Palette pass: single chain into palettegen, writes the palette.
      expect(pal.last, equals('/palette.png'));
      final vf = pal[pal.indexOf('-vf') + 1];
      expect(vf, contains('fps=12,scale=800:-2'));
      expect(vf, contains('palettegen=stats_mode=diff'));
      expect(vf, isNot(contains('split')));
      // Render pass: palette is the second input, no split/palettegen.
      expect(ren.last, equals('/out.gif'));
      expect(ren.where((a) => a == '-i').length, equals(2));
      expect(ren[ren.lastIndexOf('-i') + 1], equals('/palette.png'));
      final fc = ren[ren.indexOf('-filter_complex') + 1];
      expect(fc, contains('fps=12,scale=800:-2'));
      expect(fc, contains('[1:v] paletteuse'));
      expect(fc, isNot(contains('palettegen')));
    });

    test('videoEditToGif: palette pass encodes bmp explicitly, never png '
        '(regression guard -- png routes the palette through zlib1.dll deflate, '
        'the one third-party compressor in the video->GIF path and a suspect '
        'for the STATUS_HEAP_CORRUPTION aborts seen mid-render. Also keeps the '
        'pass off the --enable-zlib build-config dependency entirely.)', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.bmp',
      );
      final pal = cmds.palettePass;
      expect(pal[pal.indexOf('-c:v') + 1], equals('bmp'));
      expect(pal.last, equals('/palette.bmp'));
      // The encoder must be an *output* option — before the path, after -i.
      expect(pal.indexOf('-c:v'), greaterThan(pal.indexOf('-i')));
    });

    test('videoEditToGif: scaled dimensions stay even', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.bmp',
        scaleW: 641, // odd width from the resize panel
      );
      final vf = cmds.palettePass[cmds.palettePass.indexOf('-vf') + 1];
      expect(vf, contains('scale=640:-2'));
      expect(vf, isNot(contains(':-1')));
    });

    test('videoEditToGif: one-pixel scale does not become source width', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.bmp',
        scaleW: 1,
      );
      final vf = cmds.palettePass[cmds.palettePass.indexOf('-vf') + 1];
      expect(vf, contains('scale=1:-2'));
    });

    test('videoEditToGif: both passes pin decode + filter threads '
        '(regression guard -- gm_shim.c\'s crash guard is per-thread, so a '
        'fault on an ffmpeg worker thread kills the process instead of '
        'returning GM_ERR_CRASH)', () {
      final cmds = FfmpegCommand.videoEditToGif(
        inputPath: '/in.mp4',
        outputPath: '/out.gif',
        palettePath: '/palette.png',
      );
      final pal = cmds.palettePass;
      final ren = cmds.renderPass;

      // Decoder threads: `-threads 1` must sit before its `-i` to bind to the
      // input (after `-i` it would configure the encoder instead).
      expect(pal.indexOf('-threads'), lessThan(pal.indexOf('-i')));
      expect(pal[pal.indexOf('-threads') + 1], equals('1'));
      expect(ren.indexOf('-threads'), lessThan(ren.indexOf('-i')));
      expect(ren[ren.indexOf('-threads') + 1], equals('1'));
      // Render pass has two inputs; both decoders pinned.
      expect(ren.where((a) => a == '-threads').length, equals(2));
      expect(ren.lastIndexOf('-threads'), lessThan(ren.lastIndexOf('-i')));

      // Filter threads: global option, matched to each pass's filter flavour.
      expect(pal[pal.indexOf('-filter_threads') + 1], equals('1'));
      expect(ren[ren.indexOf('-filter_complex_threads') + 1], equals('1'));
    });

    test('null keepRanges → -ss/-t path unchanged (regression guard)', () {
      final without = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        startMs: 1000,
        durationMs: 5000,
      );
      final withNull = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        startMs: 1000,
        durationMs: 5000,
        keepRanges: null,
      );
      expect(without, equals(withNull));
      expect(withNull, contains('-ss'));
      expect(withNull, contains('-t'));
    });
  });

  group('FfmpegCommand.toWebm', () {
    test('vp9 default: libvpx-vp9, crf/b:v 0, row-mt/tile-columns, -an', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.mp4',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 4,
      );
      expect(
        args,
        containsAll([
          '-c:v',
          'libvpx-vp9',
          '-crf',
          '32',
          '-b:v',
          '0',
          '-cpu-used',
          '4',
          '-deadline',
          'good',
          '-row-mt',
          '1',
          '-tile-columns',
          '2',
        ]),
      );
      expect(args, contains('-an'));
      expect(args, isNot(contains('libopus')));
    });

    test('keepAudio true → libopus 128k, no -an', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.mp4',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 4,
        keepAudio: true,
      );
      expect(args, containsAll(['-c:a', 'libopus', '-b:a', '128k']));
      expect(args, isNot(contains('-an')));
    });

    test('av1 true → libaom-av1, no -deadline flag', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.mp4',
        outputPath: '/out.webm',
        crf: 28,
        cpuUsed: 6,
        av1: true,
      );
      expect(args, contains('libaom-av1'));
      expect(args, isNot(contains('-deadline')));
    });

    test('no maxWidth → even-clamp scale of source dims', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.mp4',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 4,
      );
      final vf = args[args.indexOf('-vf') + 1];
      expect(vf, equals('scale=trunc(iw/2)*2:trunc(ih/2)*2'));
    });

    test('maxWidth caps to smaller of (cap, source), never upscales', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.mp4',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 4,
        maxWidth: 1080,
      );
      final vf = args[args.indexOf('-vf') + 1];
      expect(vf, equals("scale='trunc(min(1080,iw)/2)*2':-2"));
    });

    test('alpha on (vp9) → yuva420p + -auto-alt-ref 0', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.gif',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 4,
        alpha: true,
      );
      expect(args, containsAll(['-pix_fmt', 'yuva420p', '-auto-alt-ref', '0']));
    });

    test('alpha ignored when av1 (forced opaque, no auto-alt-ref)', () {
      final args = FfmpegCommand.toWebm(
        inputPath: '/in.gif',
        outputPath: '/out.webm',
        crf: 32,
        cpuUsed: 6,
        av1: true,
        alpha: true,
      );
      expect(args, containsAll(['-pix_fmt', 'yuv420p']));
      expect(args, isNot(contains('-auto-alt-ref')));
    });
  });

  group('FfmpegCommand.videoEdit webm', () {
    test(
      'webm true swaps encoder block to vp9 + opus, no encoder required',
      () {
        final args = FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.webm',
          webm: true,
          webmCrf: 30,
          webmCpuUsed: 5,
          hasAudio: true,
        );
        expect(
          args,
          containsAll(['-c:v', 'libvpx-vp9', '-crf', '30', '-cpu-used', '5']),
        );
        expect(args, containsAll(['-c:a', 'libopus', '-b:a', '128k']));
        expect(args, isNot(contains('libx264')));
        expect(args, containsAll(['-pix_fmt', 'yuv420p']));
      },
    );

    test('webm false (default) keeps h264/aac path', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        hasAudio: true,
      );
      expect(args, contains('libx264'));
      expect(args, isNot(contains('libvpx-vp9')));
    });
  });

  group('FfmpegCommand.videoEdit — smoothLoop', () {
    test(
      'smoothLoop true emits filter_complex with split=3/xfade/concat, maps [vout]',
      () {
        final args = FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          smoothLoop: true,
          loopDurationMs: 8000,
        );
        expect(args.contains('-vf'), isFalse);
        final filter = args[args.indexOf('-filter_complex') + 1];
        expect(filter, contains('split=3'));
        expect(filter, contains('xfade=transition=fade:duration=1.000'));
        expect(filter, contains('concat=n=2:v=1:a=0[vout]'));
        expect(args, containsAll(['-map', '[vout]']));
        // split/trim/xfade/concat renegotiates pix_fmt (can land on yuv444p,
        // which many decoders render as black) — must be forced back to
        // yuv420p even on the non-webm (h264/mp4) path.
        expect(args, containsAll(['-pix_fmt', 'yuv420p']));
      },
    );

    test('default (no smoothLoop) uses plain -vf, no filter_complex', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
      );
      expect(args.contains('-filter_complex'), isFalse);
      expect(args.contains('-vf'), isTrue);
    });

    test(
      'trim boundary math: loopDurationMs=8000, speedFactor=2.0 → D=4.0',
      () {
        final args = FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          speedFactor: 2.0,
          smoothLoop: true,
          loopDurationMs: 8000,
        );
        final filter = args[args.indexOf('-filter_complex') + 1];
        expect(filter, contains('trim=3.000:4.000')); // tail
        expect(filter, contains('trim=1.000:3.000')); // mid stops before tail
      },
    );

    test('crossfadeMs=500 → 0.500s xfade/trim boundaries', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        smoothLoop: true,
        loopDurationMs: 8000,
        crossfadeMs: 500,
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('xfade=transition=fade:duration=0.500'));
      expect(filter, contains('trim=0:0.500')); // head
      expect(filter, contains('trim=7.500:8.000')); // tail
      expect(filter, contains('trim=0.500:7.500')); // mid
    });

    test(
      'hasAudio true adds acrossfade graph and maps [aout] with audio codec',
      () {
        final args = FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          hasAudio: true,
          smoothLoop: true,
          loopDurationMs: 8000,
        );
        final filter = args[args.indexOf('-filter_complex') + 1];
        expect(filter, contains('acrossfade=d=1.000:c1=tri:c2=tri'));
        expect(filter, contains('concat=n=2:v=0:a=1[aout]'));
        expect(
          args,
          containsAll(['-map', '[aout]', '-c:a', 'aac', '-b:a', '160k']),
        );
        expect(args.contains('-an'), isFalse);
      },
    );

    test('hasAudio false → -an, no audio graph', () {
      final args = FfmpegCommand.videoEdit(
        inputPath: '/in.mp4',
        outputPath: '/out.mp4',
        encoder: 'libx264',
        smoothLoop: true,
        loopDurationMs: 8000,
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, isNot(contains('acrossfade')));
      expect(args.contains('-an'), isTrue);
    });

    test('throws when smoothLoop and loopDurationMs is null', () {
      expect(
        () => FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          smoothLoop: true,
        ),
        throwsArgumentError,
      );
    });

    test('throws when post-speed duration too short for crossfade', () {
      expect(
        () => FfmpegCommand.videoEdit(
          inputPath: '/in.mp4',
          outputPath: '/out.mp4',
          encoder: 'libx264',
          smoothLoop: true,
          loopDurationMs: 1000, // D=1.0s <= 2*1.0+0.1
        ),
        throwsArgumentError,
      );
    });
  });

  group('FfmpegCommand.buildConcatFileContent', () {
    test('15fps → duration 0.066667 per frame', () {
      final content = FfmpegCommand.buildConcatFileContent([
        '/a.png',
        '/b.png',
      ], 15);
      expect(content, contains('duration 0.066667'));
    });

    test(
      'non-last frame appears once, last frame repeated for duration fix',
      () {
        final content = FfmpegCommand.buildConcatFileContent([
          '/a.png',
          '/b.png',
        ], 10);
        expect("file '/a.png'".allMatches(content).length, equals(1));
        expect("file '/b.png'".allMatches(content).length, equals(2));
      },
    );

    test('last frame sentinel has no trailing duration', () {
      final content = FfmpegCommand.buildConcatFileContent([
        '/a.png',
        '/b.png',
      ], 10);
      final lines = content.trimRight().split('\n');
      // sentinel is last line; preceding line is the real frame's duration
      expect(lines.last, equals("file '/b.png'"));
      expect(lines[lines.length - 2], startsWith('duration'));
    });

    test('backslash in path converted to forward slash', () {
      final content = FfmpegCommand.buildConcatFileContent([
        r'C:\frames\a.png',
      ], 10);
      expect(content, contains("file 'C:/frames/a.png'"));
    });

    test('10fps → duration 0.100000 per frame', () {
      final content = FfmpegCommand.buildConcatFileContent(['/x.png'], 10);
      expect(content, contains('duration 0.100000'));
    });
  });

  group('FfmpegCommand.gifEdit — smoothLoop', () {
    test('smoothLoop true emits trim/xfade/concat/split=3 graph', () {
      final args = FfmpegCommand.gifEdit(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        durationMs: 8000,
        fps: 15,
        smoothLoop: true,
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('split=3'));
      expect(filter, contains('xfade=transition=fade:duration=1.000'));
      expect(filter, contains('concat=n=2:v=1'));
    });

    test('default (no smoothLoop) has none of the smoothLoop graph pieces', () {
      final args = FfmpegCommand.gifEdit(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, isNot(contains('xfade')));
      expect(filter, isNot(contains('split=3')));
    });

    test('trim boundary math: durationMs=8000, speedFactor=2.0 → D=4.0', () {
      final args = FfmpegCommand.gifEdit(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        durationMs: 8000,
        speedFactor: 2.0,
        fps: 15,
        smoothLoop: true,
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('trim=3.000:4.000')); // tail
      expect(filter, contains('trim=1.000:3.000')); // mid stops before tail
    });

    test('crossfadeMs=500 → 0.500s xfade/trim boundaries', () {
      final args = FfmpegCommand.gifEdit(
        inputPath: '/in.gif',
        outputPath: '/out.gif',
        durationMs: 8000,
        fps: 15,
        smoothLoop: true,
        crossfadeMs: 500,
      );
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('xfade=transition=fade:duration=0.500'));
      expect(filter, contains('trim=0:0.500')); // head
      expect(filter, contains('trim=7.500:8.000')); // tail
      expect(filter, contains('trim=0.500:7.500')); // mid
    });

    test('throws when post-speed duration too short for crossfadeMs=500', () {
      expect(
        () => FfmpegCommand.gifEdit(
          inputPath: '/in.gif',
          outputPath: '/out.gif',
          durationMs: 1000, // D=1.0s <= 2*0.5+0.1
          fps: 15,
          smoothLoop: true,
          crossfadeMs: 500,
        ),
        throwsArgumentError,
      );
    });

    test('throws when smoothLoop combined with boomerang', () {
      expect(
        () => FfmpegCommand.gifEdit(
          inputPath: '/in.gif',
          outputPath: '/out.gif',
          durationMs: 8000,
          fps: 15,
          smoothLoop: true,
          boomerang: true,
        ),
        throwsArgumentError,
      );
    });

    test('throws when smoothLoop and durationMs is null', () {
      expect(
        () => FfmpegCommand.gifEdit(
          inputPath: '/in.gif',
          outputPath: '/out.gif',
          fps: 15,
          smoothLoop: true,
        ),
        throwsArgumentError,
      );
    });

    test('throws when smoothLoop and fps is null', () {
      expect(
        () => FfmpegCommand.gifEdit(
          inputPath: '/in.gif',
          outputPath: '/out.gif',
          durationMs: 8000,
          smoothLoop: true,
        ),
        throwsArgumentError,
      );
    });

    test('throws when post-speed duration too short (D <= 2.1s)', () {
      expect(
        () => FfmpegCommand.gifEdit(
          inputPath: '/in.gif',
          outputPath: '/out.gif',
          durationMs: 2000,
          fps: 15,
          smoothLoop: true,
        ),
        throwsArgumentError,
      );
    });
  });
}
