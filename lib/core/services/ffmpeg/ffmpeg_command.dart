import 'dart:io' show Platform;

import 'video_enhancement_audio_copy.dart' show AudioCopySpan;

/// A span (absolute source ms) marked for removal from the output. start < end.
typedef CutSegment = ({int startMs, int endMs});

/// Explicit output policy shared by both still-image FFmpeg input paths.
final class StillImageEncoding {
  const StillImageEncoding._({
    required this.extension,
    required this.format,
    required this.encoder,
    this.jpegQuantizer,
    this.webpLossless,
    this.webpQuality,
  });

  final String extension;
  final String format;
  final String encoder;
  final int? jpegQuantizer;
  final bool? webpLossless;
  final int? webpQuality;

  static const png = StillImageEncoding._(
    extension: 'png',
    format: 'image2',
    encoder: 'png',
  );
  static const bmp = StillImageEncoding._(
    extension: 'bmp',
    format: 'image2',
    encoder: 'bmp',
  );
  static const originalJpeg = StillImageEncoding._(
    extension: 'jpg',
    format: 'image2',
    encoder: 'mjpeg',
    jpegQuantizer: 2,
  );

  factory StillImageEncoding.jpeg(int quality) {
    if (quality < 70 || quality > 100 || quality % 5 != 0) {
      throw ArgumentError.value(quality, 'quality', 'Expected 70 to 100 by 5');
    }
    final quantizer = switch (quality) {
      70 => 7,
      75 => 6,
      80 => 5,
      85 => 4,
      90 => 3,
      95 => 2,
      100 => 1,
      _ => throw ArgumentError.value(quality, 'quality'),
    };
    return StillImageEncoding._(
      extension: 'jpg',
      format: 'image2',
      encoder: 'mjpeg',
      jpegQuantizer: quantizer,
    );
  }

  factory StillImageEncoding.webp({required bool lossless, int quality = 90}) {
    if (!lossless && (quality < 0 || quality > 100)) {
      throw ArgumentError.value(quality, 'quality', 'Expected 0 to 100');
    }
    return StillImageEncoding._(
      extension: 'webp',
      format: 'webp',
      encoder: 'libwebp',
      webpLossless: lossless,
      webpQuality: lossless ? 90 : quality,
    );
  }
}

class DrawTextSpec {
  const DrawTextSpec({
    required this.text,
    required this.fontFile,
    required this.x,
    required this.y,
    required this.fontSize,
    required this.fontColorHex,
    required this.strokeColorHex,
    required this.strokeWidth,
  });

  final String text;
  final String fontFile;
  final int x;
  final int y;
  final int fontSize;
  final String fontColorHex; // RRGGBB
  final String strokeColorHex; // RRGGBB
  final int strokeWidth; // 0 = none
}

abstract final class FfmpegCommand {
  static List<String> _encodeStill(
    StillImageEncoding encoding,
    String outputPath,
  ) => [
    '-frames:v',
    '1',
    '-map_metadata',
    '-1',
    '-metadata:s:v:0',
    'rotate=0',
    '-c:v',
    encoding.encoder,
    if (encoding.encoder == 'mjpeg') ...[
      '-q:v',
      '${encoding.jpegQuantizer ?? 2}',
      '-pix_fmt',
      'yuvj444p',
    ],
    if (encoding.encoder == 'png') ...[
      '-compression_level',
      '6',
      '-pred',
      'mixed',
    ],
    if (encoding.encoder == 'libwebp') ...[
      '-lossless',
      encoding.webpLossless == true ? '1' : '0',
      if (encoding.webpLossless != true) ...[
        '-quality',
        '${encoding.webpQuality ?? 90}',
      ],
      '-compression_level',
      '6',
    ],
    '-f',
    encoding.format,
    '-progress',
    'pipe:1',
    outputPath,
  ];

  /// Builds a single still-image filter/encode pass. Paths belong to caller;
  /// this command does not imply temp-job ownership or alter FFmpeg state.
  static List<String> stillImage({
    required String inputPath,
    required String outputPath,
    required String filter,
    String? encoder,
    String? format,
    StillImageEncoding? encoding,
  }) {
    final policy = encoding ?? _legacyEncoding(encoder!, format!);
    final complex = filter.contains(';');
    return [
      '-y',
      '-noautorotate',
      '-i',
      inputPath,
      if (complex) ...[
        '-filter_complex',
        filter,
        '-map',
        '[out]',
      ] else ...[
        '-vf',
        '$filter,setsar=1',
      ],
      ..._encodeStill(policy, outputPath),
    ];
  }

  /// Encode model-produced raw RGBA through FFmpeg without copying its native
  /// 4x intermediate into a Dart image. The source stream supplies final alpha.
  static List<String> stillImageRawRgba({
    required String rawPath,
    required String alphaPath,
    required String outputPath,
    required int rawWidth,
    required int rawHeight,
    required int outputWidth,
    required int outputHeight,
    String? encoder,
    String? format,
    StillImageEncoding? encoding,
    required bool exactSourceAlpha,
  }) {
    final policy = encoding ?? _legacyEncoding(encoder!, format!);
    final alphaFilter = exactSourceAlpha
        ? ''
        : ',scale=$outputWidth:$outputHeight:flags=lanczos';
    final graph =
        '[0:v]format=rgba,premultiply=inplace=1,'
        'scale=$outputWidth:$outputHeight:flags=lanczos,unpremultiply=inplace=1[color];'
        '[1:v]format=rgba,alphaextract$alphaFilter[alpha];'
        '[color][alpha]alphamerge,setsar=1[out]';
    return [
      '-y',
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgba',
      '-video_size',
      '${rawWidth}x$rawHeight',
      '-i',
      rawPath,
      '-noautorotate',
      '-i',
      alphaPath,
      '-filter_complex',
      graph,
      '-map',
      '[out]',
      ..._encodeStill(policy, outputPath),
    ];
  }

  static StillImageEncoding _legacyEncoding(String encoder, String format) =>
      switch ((encoder, format)) {
        ('png', _) => StillImageEncoding.png,
        ('bmp', _) => StillImageEncoding.bmp,
        ('mjpeg', _) => StillImageEncoding.originalJpeg,
        ('libwebp', _) => StillImageEncoding.webp(lossless: true),
        _ => throw ArgumentError('Unsupported still image encoding: $encoder'),
      };

  /// Quarter-turns clockwise, normalized to 0–3.
  static int normalizeRotationQuarterTurns(int value) => value % 4;

  static String? _rotationFilter(int quarterTurns) =>
      switch (normalizeRotationQuarterTurns(quarterTurns)) {
        0 => null,
        1 => 'transpose=clock',
        2 => 'hflip,vflip',
        3 => 'transpose=cclock',
        _ => null,
      };

  static List<String> imagesToGif({
    required String concatFilePath,
    required String outputPath,
    int? width,
  }) {
    final scale = width != null ? 'scale=$width:-1:flags=lanczos,' : '';
    return [
      '-y',
      '-f',
      'concat',
      '-safe',
      '0',
      '-i',
      concatFilePath,
      '-filter_complex',
      '${scale}split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  static List<String> videoToGif({
    required String inputPath,
    required String outputPath,
    int fps = 15,
    int? width,
    Duration? start,
    Duration? duration,
  }) {
    final args = <String>['-y'];
    if (start != null) {
      args.addAll(['-ss', (start.inMilliseconds / 1000).toStringAsFixed(3)]);
    }
    if (duration != null) {
      args.addAll(['-t', (duration.inMilliseconds / 1000).toStringAsFixed(3)]);
    }
    args.add('-i');
    args.add(inputPath);
    final scale = width != null ? 'scale=$width:-1:flags=lanczos,' : '';
    args.addAll([
      '-filter_complex',
      '[0:v] fps=$fps,${scale}split [a][b];[a] palettegen=stats_mode=diff [p];[b][p] paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ]);
    return args;
  }

  static List<String> resize({
    required String inputPath,
    required String outputPath,
    int? width,
    int? height,
  }) {
    final w = width?.toString() ?? '-1';
    final h = height?.toString() ?? '-1';
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      'scale=$w:$h:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  static List<String> cropGif({
    required String inputPath,
    required String outputPath,
    required int x,
    required int y,
    required int cropWidth,
    required int cropHeight,
  }) {
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      'crop=$cropWidth:$cropHeight:$x:$y,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  // drawtext text is wrapped in filtergraph single quotes by every caller.
  // Inside '...', ffmpeg treats backslash as literal, so a `'` cannot be
  // backslash-escaped — it must close the quote, emit an escaped quote, and
  // reopen: ' -> '\''. (`\'` instead leaves the quote open and the rest of the
  // filtergraph, including the trailing ,split, gets swallowed → EINVAL.)
  // `%` is escaped so drawtext does not treat it as a `%{...}` expansion.
  static String _escapeText(String text) => text
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll(':', r'\:')
      .replaceAll("'", "'\\''");

  static List<String> textOverlay({
    required String inputPath,
    required String outputPath,
    required String text,
    required String fontFile,
    int fontSize = 36,
    String fontColor = 'white',
    String position = 'center',
  }) {
    final escapedText = _escapeText(text);
    final escapedFont = _escapeFontPath(fontFile);
    final (x, y) = _textPosition(position, fontSize);
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      "drawtext=fontfile='$escapedFont':text='$escapedText':x=$x:y=$y:fontsize=$fontSize:fontcolor=$fontColor:borderw=2:bordercolor=black@0.6,split[a][b];[a]palettegen[p];[b][p]paletteuse",
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  /// Builds one drawtext filter segment for [s] (absolute px position, per-item
  /// color + stroke). Shared by the GIF [textOverlayMulti] bake and the video
  /// [videoEdit] bake so escaping/quoting lives in one place.
  static String _sanitizeHex(String hex) =>
      RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(hex) ? hex : 'FFFFFF';

  static String _drawTextPart(DrawTextSpec s) {
    final t = _escapeText(s.text);
    final f = _escapeFontPath(s.fontFile);
    final fc = _sanitizeHex(s.fontColorHex);
    final sc = _sanitizeHex(s.strokeColorHex);
    final stroke = s.strokeWidth > 0
        ? ':borderw=${s.strokeWidth}:bordercolor=0x$sc'
        : ':borderw=0';
    return "drawtext=fontfile='$f':text='$t':x=${s.x}:y=${s.y}:fontsize=${s.fontSize}:fontcolor=0x$fc$stroke";
  }

  static List<String> textOverlayMulti({
    required String inputPath,
    required String outputPath,
    required List<DrawTextSpec> specs,
  }) {
    assert(
      specs.isNotEmpty,
      'textOverlayMulti requires at least one DrawTextSpec',
    );
    final parts = specs.map(_drawTextPart).join(',');
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      '$parts,split[a][b];[a]palettegen[p];[b][p]paletteuse',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  static String _escapeFontPath(String path) {
    // Convert backslashes to forward slashes, escape Windows drive colon
    var p = path.replaceAll(r'\', '/');
    p = p.replaceAllMapped(RegExp(r'^([A-Za-z]):/'), (m) => '${m[1]}\\:/');
    return p;
  }

  static (String, String) _textPosition(String position, int fontSize) =>
      switch (position) {
        'top' => ('(w-text_w)/2', '$fontSize'),
        'bottom' => ('(w-text_w)/2', 'h-text_h-$fontSize'),
        _ => ('(w-text_w)/2', '(h-text_h)/2'),
      };

  static String? _legacyDrawText(
    String? text,
    String? font,
    int size,
    String color,
    String position,
  ) {
    if (text == null || text.isEmpty || font == null) return null;
    final (x, y) = _textPosition(position, size);
    return "drawtext=fontfile='${_escapeFontPath(font)}':text='${_escapeText(text)}':x=$x:y=$y:fontsize=$size:fontcolor=$color:borderw=2:bordercolor=black@0.6";
  }

  static List<String> reverseGif({
    required String inputPath,
    required String outputPath,
  }) {
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      'reverse,split[a][b];[a]palettegen[p];[b][p]paletteuse',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  static List<String> changeSpeed({
    required String inputPath,
    required String outputPath,
    required double factor,
  }) {
    final pts = (1.0 / factor).toStringAsFixed(6);
    return [
      '-y',
      '-i',
      inputPath,
      '-filter_complex',
      'setpts=$pts*PTS,split[a][b];[a]palettegen[p];[b][p]paletteuse',
      '-loop',
      '0',
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  /// Builds the `between(t,s,e)+...` expression used by select/aselect filters.
  static String _selectKeepExpr(List<CutSegment> ranges) {
    return ranges
        .map((r) {
          final s = (r.startMs / 1000).toStringAsFixed(3);
          final e = (r.endMs / 1000).toStringAsFixed(3);
          return 'between(t,$s,$e)';
        })
        .join('+');
  }

  static List<String> videoEdit({
    required String inputPath,
    required String outputPath,
    int? cropX,
    int? cropY,
    int? cropW,
    int? cropH,
    int? scaleW,
    int? scaleH,
    bool enhanceSpline = false,
    double speedFactor = 1.0,
    String? encoder, // h264 candidate; required unless webm is true
    bool hasAudio = false,
    double volume = 1.0,
    int? startMs,
    int? durationMs,
    List<DrawTextSpec>? textSpecs,
    String? drawText,
    String? drawTextFont,
    int drawTextSize = 36,
    String drawTextColor = 'white',
    String drawTextPosition = 'center',
    List<CutSegment>? keepRanges,
    int rotationQuarterTurns = 0,
    // Loop crossfade (video stage): dissolves the tail into the head so
    // export loops seamlessly — same idea as gifEdit's smoothLoop, extended
    // to also crossfade audio (acrossfade) when the source has a track.
    // [loopDurationMs] is the pre-speed effective window (post trim/cut,
    // matching what [startMs]/[durationMs]/[keepRanges] already select) —
    // required so the graph knows where head/tail/mid land.
    bool smoothLoop = false,
    int crossfadeMs = 1000,
    int? loopDurationMs,
    // WebM export (§8 of PLAN.md) — same filter graph, VP9 encoder block
    // (shared with toWebm) instead of h264, Opus instead of AAC.
    bool webm = false,
    int webmCrf = 32,
    int webmCpuUsed = 4,
    int webmThreads = 0,
  }) {
    assert(webm || encoder != null, 'encoder required when webm is false');
    if (smoothLoop && (loopDurationMs == null || loopDurationMs <= 0)) {
      throw ArgumentError('smoothLoop requires a positive loopDurationMs');
    }
    final hasCut = keepRanges != null && keepRanges.isNotEmpty;
    final vf = <String>[];

    // When cuts present: select/setpts owns the window (no -ss/-t).
    if (hasCut) {
      final expr = _selectKeepExpr(keepRanges);
      vf.add("select='$expr',setpts=N/FRAME_RATE/TB");
    }

    // Multi-item text (specs carry source-px positions) bakes first, before
    // crop/scale, so the texted frames transform with the content — matching
    // the GIF text pipeline and the live preview (text positioned over the
    // full source frame).
    if (textSpecs != null && textSpecs.isNotEmpty) {
      vf.addAll(textSpecs.map(_drawTextPart));
    }
    final rotation = _rotationFilter(rotationQuarterTurns);
    final legacyText = _legacyDrawText(
      drawText,
      drawTextFont,
      drawTextSize,
      drawTextColor,
      drawTextPosition,
    );
    if (rotation != null && legacyText != null) vf.add(legacyText);

    if (cropX != null && cropY != null && cropW != null && cropH != null) {
      final exact = rotation == null ? '' : ':exact=1';
      vf.add('crop=$cropW:$cropH:$cropX:$cropY$exact');
    }

    if (rotation != null) vf.add(rotation);

    if (enhanceSpline) vf.add(_lightSharpen);
    final scaler = enhanceSpline ? 'spline' : 'lanczos';
    if (scaleW != null) {
      final w = (scaleW ~/ 2) * 2;
      if (scaleH != null) {
        final h = (scaleH ~/ 2) * 2;
        vf.add('scale=$w:$h:flags=$scaler');
      } else {
        vf.add('scale=$w:-2:flags=$scaler');
      }
    } else {
      final flags = enhanceSpline ? ':flags=spline' : '';
      vf.add('scale=trunc(iw/2)*2:trunc(ih/2)*2$flags');
    }

    final speedChanged = (speedFactor - 1.0).abs() > 0.001;
    if (speedChanged) {
      final pts = (1.0 / speedFactor).toStringAsFixed(6);
      vf.add('setpts=$pts*PTS');
    }

    if (rotation == null && legacyText != null) vf.add(legacyText);

    final af = <String>[];
    if (hasAudio) {
      // When cuts present: aselect/asetpts must come first in the audio chain.
      if (hasCut) {
        final expr = _selectKeepExpr(keepRanges);
        af.add("aselect='$expr',asetpts=N/SR/TB");
      }
      if (speedChanged) af.add(_atempoChain(speedFactor));
      if ((volume - 1.0).abs() > 0.001) {
        af.add('volume=${volume.toStringAsFixed(3)}');
      }
    }

    final args = ['-y'];
    if (!hasCut && startMs != null && startMs > 0) {
      args.addAll(['-ss', (startMs / 1000).toStringAsFixed(3)]);
    }
    args.addAll(['-i', inputPath]);
    if (!hasCut && durationMs != null && durationMs > 0) {
      args.addAll(['-t', (durationMs / 1000).toStringAsFixed(3)]);
    }

    if (smoothLoop) {
      final cf = crossfadeMs / 1000;
      final d = (loopDurationMs! / 1000) / speedFactor;
      if (d <= 2 * cf + 0.1) {
        throw ArgumentError(
          'smoothLoop: post-speed duration ${d}s too short for a ${cf}s crossfade',
        );
      }
      String f(double v) => v.toStringAsFixed(3);
      final vchain = vf.join(',');
      var filterComplex =
          '[0:v]$vchain,split=3[vp0][vp1][vp2];'
          '[vp0]trim=0:${f(cf)},setpts=PTS-STARTPTS[vhead];'
          '[vp1]trim=${f(d - cf)}:${f(d)},setpts=PTS-STARTPTS[vtail];'
          '[vp2]trim=${f(cf)}:${f(d - cf)},setpts=PTS-STARTPTS[vmid];'
          '[vtail][vhead]xfade=transition=fade:duration=${f(cf)}:offset=0[vblend];'
          '[vmid][vblend]concat=n=2:v=1:a=0[vout]';
      if (hasAudio) {
        final achain = af.isEmpty ? 'anull' : af.join(',');
        filterComplex +=
            ';[0:a]$achain,asplit=3[ap0][ap1][ap2];'
            '[ap0]atrim=0:${f(cf)},asetpts=PTS-STARTPTS[ahead];'
            '[ap1]atrim=${f(d - cf)}:${f(d)},asetpts=PTS-STARTPTS[atail];'
            '[ap2]atrim=${f(cf)}:${f(d - cf)},asetpts=PTS-STARTPTS[amid];'
            '[atail][ahead]acrossfade=d=${f(cf)}:c1=tri:c2=tri[ablend];'
            '[amid][ablend]concat=n=2:v=0:a=1[aout]';
      }
      args.addAll(['-filter_complex', filterComplex, '-map', '[vout]']);
      // split/trim/xfade/concat leaves the negotiated pix_fmt to the filter
      // graph, which can land on yuv444p (High 4:4:4 Predictive) instead of
      // the source's yuv420p — many hardware decoders/players can't handle
      // that profile and render black. Force it explicitly (the non-
      // smoothLoop -vf path never triggers this: simple filters keep the
      // source format, only this split/concat graph renegotiates it).
      args.addAll(['-pix_fmt', 'yuv420p']);
      if (hasAudio) {
        args.addAll(['-map', '[aout]']);
        args.addAll(
          webm
              ? ['-c:a', 'libopus', '-b:a', '128k']
              : ['-c:a', 'aac', '-b:a', '160k'],
        );
      } else {
        args.add('-an');
      }
    } else {
      args.addAll(['-vf', vf.join(',')]);
      if (webm) args.addAll(['-pix_fmt', 'yuv420p']);
      if (hasAudio) {
        if (af.isNotEmpty) args.addAll(['-af', af.join(',')]);
        args.addAll(
          webm
              ? ['-c:a', 'libopus', '-b:a', '128k']
              : ['-c:a', 'aac', '-b:a', '160k'],
        );
      } else {
        args.add('-an');
      }
    }

    args.addAll(
      webm
          ? _webmEncoderArgs(
              crf: webmCrf,
              cpuUsed: webmCpuUsed,
              av1: false,
              threads: webmThreads,
            )
          : _encoderArgs(encoder!),
    );
    args.addAll(['-progress', 'pipe:1', outputPath]);
    return args;
  }

  static List<String> videoStreamCopy({
    required String inputPath,
    required String outputPath,
  }) => ['-y', '-i', inputPath, '-c', 'copy', outputPath];

  static const _lightSharpen = 'unsharp=5:5:0.25:5:5:0';

  /// Retains the input timestamps until they can be aligned to the video
  /// clock. Timestamp discontinuities become silence in the normalized PCM.
  static List<String> enhancementSourceAudio({
    required String inputPath,
    required String outputPath,
    required int streamIndex,
    required int channels,
    required int originTicks,
    required int timeBaseNumerator,
    required int timeBaseDenominator,
    required int endSample,
    int startSample = 0,
    bool stagedInputs = false,
  }) {
    final origin =
        originTicks * timeBaseNumerator / timeBaseDenominator +
        startSample / 48000;
    final sampleCount = endSample - startSample;
    final end = sampleCount / 48000;
    // Decode from the nearest seek point with time for codec preroll and the
    // last audio packet. Cut against the original audio timestamps.
    final seek = origin - 1;
    final endWithPreroll = end + 1.1;
    final chain =
        'asetpts=PTS-round(($originTicks*$timeBaseNumerator/'
        '$timeBaseDenominator+$startSample/48000)/TB),'
        'atrim=start=0:end=${end.toStringAsFixed(9)},'
        'aresample=48000:async=1:min_hard_comp=0.0000208333333333333:first_pts=0,'
        'atrim=end_sample=$sampleCount';
    return [
      if (stagedInputs) '-gm-staged-inputs',
      '-y',
      '-nostdin',
      '-xerror',
      '-copyts',
      '-seek_timestamp',
      '1',
      '-ss',
      seek.toStringAsFixed(9),
      '-noaccurate_seek',
      '-t',
      endWithPreroll.toStringAsFixed(9),
      '-i',
      inputPath,
      '-map',
      '0:$streamIndex',
      '-af',
      chain,
      '-c:a',
      'pcm_s16le',
      '-ac',
      '$channels',
      '-f',
      's16le',
      outputPath,
    ];
  }

  static List<String> enhancementAudioManifest({
    required String inputPath,
    required String outputPath,
    required String stream,
    required int limitSamples,
  }) => [
    '-gm-staged-inputs',
    '-y',
    '-nostdin',
    '-xerror',
    '-copyts',
    '-i',
    inputPath,
    '-map',
    '0:$stream',
    '-copyinkf',
    '-c:a',
    'copy',
    '-avoid_negative_ts',
    'disabled',
    '-t',
    (limitSamples / 48000).toStringAsFixed(9),
    '-fs',
    '16777216',
    '-f',
    'framehash',
    outputPath,
  ];

  static List<String> remuxEnhancementAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    required bool webm,
    required int sampleCount,
    int? copyStreamIndex,
    List<AudioCopySpan>? copySpans,
    int? channels,
    int speedNumerator = 1,
    int speedDenominator = 1,
    double volume = 1,
    bool stagedInputs = true,
  }) => [
    if (stagedInputs) '-gm-staged-inputs',
    '-y',
    '-nostdin',
    '-xerror',
    if (copyStreamIndex != null) '-copyts',
    '-i',
    videoPath,
    if (copyStreamIndex == null) ...[
      '-f',
      's16le',
      '-ar',
      '48000',
      '-ac',
      '$channels',
    ] else ...[
      '-t',
      ((copySpans?.last.end ?? sampleCount) / 48000).toStringAsFixed(9),
    ],
    '-i',
    audioPath,
    '-map',
    '0:v:0',
    '-map',
    '1:${copyStreamIndex ?? 'a:0'}',
    '-c:v',
    'copy',
    if (copyStreamIndex == null)
      ..._enhancementAudioEncode(
        webm,
        sampleCount,
        speedNumerator,
        speedDenominator,
        volume,
      )
    else ...[
      '-c:a',
      'copy',
      if (copySpans != null &&
          (copySpans.length > 1 || copySpans.first.start != 0)) ...[
        '-bsf:a',
        _copyEnhancementPackets(copySpans),
      ],
      '-avoid_negative_ts',
      'disabled',
    ],
    '-map_metadata',
    '-1',
    '-map_chapters',
    '-1',
    outputPath,
  ];

  static String _copyEnhancementPackets(List<AudioCopySpan> spans) {
    // Packet boundaries have already passed integer sample checks. Compare at
    // half-sample offsets to tolerate rounding in FFmpeg's expression VM.
    final retained = [
      for (final span in spans)
        'between(pts*tb*48000,${span.start - .5},${span.end - .5})',
    ].join('+');
    var shift = 0;
    final offsets = <String>[];
    for (final span in spans) {
      final nextShift = span.start - span.outputStart;
      offsets.add('${nextShift - shift}*gte(TS*TB*48000,${span.start - .5})');
      shift = nextShift;
    }
    // Amount zero copies packet payload unchanged. Rebase only timestamps.
    return "noise=amount=0:drop='not($retained)',"
        "setts=ts='TS-(${offsets.join('+')})/(48000*TB)'";
  }

  static List<String> _enhancementAudioEncode(
    bool webm,
    int sampleCount,
    int speedNumerator,
    int speedDenominator,
    double volume,
  ) {
    final speed = speedNumerator / speedDenominator;
    return [
      '-af',
      [
        if (volume != 1) 'volume=$volume',
        if (speedNumerator != speedDenominator) ...[
          // Short clips can be smaller than atempo's analysis window.
          'apad=pad_len=${(4096 * speed.clamp(1.0, 10.0)).ceil()}',
          _atempoChain(speed, digits: 12),
        ],
        'apad=whole_len=$sampleCount',
        'atrim=end_sample=$sampleCount',
        'asetpts=N/SR/TB',
      ].join(','),
      '-c:a',
      webm ? 'libopus' : 'aac',
      '-b:a',
      webm ? '128k' : '160k',
    ];
  }

  /// Feeds a single RGB stream and optionally the joined, pre-speed PCM
  /// track. Frame index is the output clock; the rawvideo header rate supplies
  /// the last frame's duration as well as the inter-frame period.
  static List<String> streamVideoEnhancement({
    required String outputPath,
    required int width,
    required int height,
    required int frameRateNumerator,
    required int frameRateDenominator,
    int? replayFps,
    int speedNumerator = 1,
    int speedDenominator = 1,
    bool webm = false,
    String? audioPath,
    int? audioChannels,
    int? audioSampleCount,
    double volume = 1.0,
    bool tagBt709 = false,
  }) {
    final replay = replayFps != null;
    final rateNum = replayFps ?? frameRateNumerator * speedNumerator;
    final rateDen = replay ? 1 : frameRateDenominator * speedDenominator;
    final divisor = rateNum.gcd(rateDen);
    final timeBase = '${rateDen ~/ divisor}/${rateNum ~/ divisor}';
    final sourceDivisor = frameRateNumerator.gcd(frameRateDenominator);
    final inputRate = replay
        ? '${frameRateNumerator ~/ sourceDivisor}/'
              '${frameRateDenominator ~/ sourceDivisor}'
        : '${rateNum ~/ divisor}/${rateDen ~/ divisor}';
    final filters = [
      if (replay) 'fps=$replayFps',
      'settb=expr=$timeBase',
      'setpts=N',
      'setsar=1',
      if (tagBt709 && !replay) 'scale=out_color_matrix=bt709',
    ];
    final audible = !replay && audioPath != null;
    // libx264 requires even dimensions for 4:2:0. Keep odd Original Size
    // exports at their actual geometry using its 4:4:4 profile.
    final pixelFormat = !webm && (width.isOdd || height.isOdd)
        ? 'yuv444p'
        : 'yuv420p';
    return [
      '-y',
      '-nostdin',
      '-xerror',
      '-filter_threads',
      '1',
      '-thread_queue_size',
      '1',
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgb24',
      '-video_size',
      '${width}x$height',
      '-framerate',
      inputRate,
      '-i',
      'pipe:0',
      if (audible) ...[
        '-f',
        's16le',
        '-ar',
        '48000',
        '-ac',
        '$audioChannels',
        '-i',
        audioPath,
      ],
      '-map',
      '0:v:0',
      '-vf',
      filters.join(','),
      if (replay) ...[
        '-c:v',
        'png',
        '-pix_fmt',
        'rgb24',
        '-threads',
        '1',
      ] else if (webm)
        ..._webmEncoderArgs(crf: 32, cpuUsed: 4, av1: false, threads: 4)
      else ...[
        ..._encoderArgs('libx264'),
        '-threads',
        '4',
      ],
      if (!replay) ...['-pix_fmt', pixelFormat],
      if (tagBt709 && !replay) ...[
        '-colorspace',
        'bt709',
        '-color_primaries',
        'bt709',
        '-color_trc',
        'bt709',
        '-color_range',
        'tv',
      ],
      if (audible) ...[
        '-map',
        '1:a:0',
        ..._enhancementAudioEncode(
          webm,
          audioSampleCount!,
          speedNumerator,
          speedDenominator,
          volume,
        ),
      ] else
        '-an',
      '-fps_mode',
      'passthrough',
      '-enc_time_base:v',
      timeBase,
      if (replay || !webm) ...[
        '-video_track_timescale',
        '${rateNum ~/ divisor}',
      ],
      '-progress',
      'pipe:1',
      outputPath,
    ];
  }

  /// Bakes the video layers (crop · resize · speed · trim · cut) into a GIF in
  /// two passes sharing one filter chain: the palette pass writes palettegen's
  /// output to [palettePath], the render pass maps frames through it. Two
  /// passes decode the window twice but stream frame-by-frame — the one-pass
  /// split/palettegen graph FIFO-buffers every frame in RAM until EOF (~2.7 GB
  /// for 40 s of HD), which dwarfs the second decode.
  /// When keepRanges present: select/setpts first (before crop/fps).
  /// Otherwise: crop → fps → scale → setpts.
  static ({List<String> palettePass, List<String> renderPass}) videoEditToGif({
    required String inputPath,
    required String outputPath,
    required String palettePath,
    int? cropX,
    int? cropY,
    int? cropW,
    int? cropH,
    int? scaleW,
    bool enhanceSpline = false,
    double speedFactor = 1.0,
    int fps = 15,
    bool alreadySampled = false,
    int? startMs,
    int? durationMs,
    List<CutSegment>? keepRanges,
    int rotationQuarterTurns = 0,
    List<DrawTextSpec>? textSpecs,
  }) {
    final hasCut = keepRanges != null && keepRanges.isNotEmpty;
    final pre = <String>[];
    // When cuts present: select/setpts must come first (before crop/fps).
    if (hasCut) {
      final expr = _selectKeepExpr(keepRanges);
      pre.add("select='$expr',setpts=N/FRAME_RATE/TB");
    }
    if (textSpecs != null && textSpecs.isNotEmpty) {
      pre.addAll(textSpecs.map(_drawTextPart));
    }
    final rotation = _rotationFilter(rotationQuarterTurns);
    if (cropX != null && cropY != null && cropW != null && cropH != null) {
      final exact = rotation == null ? '' : ':exact=1';
      pre.add('crop=$cropW:$cropH:$cropX:$cropY$exact');
    }
    if (rotation != null) pre.add(rotation);
    if (enhanceSpline) pre.add(_lightSharpen);
    if (!alreadySampled) pre.add('fps=$fps');
    // -2, not -1, and an even width: keeps both scaled dimensions divisible
    // by 2 (same idiom screenCapture already uses). GIF itself is happy with
    // odd dimensions, but swscale's SIMD kernels are the part of this chain
    // most likely to write past a row, and odd/unaligned strides are where
    // that class of bug lives. Costs at most one pixel of output.
    if (scaleW != null) {
      final evenWidth = (scaleW ~/ 2) * 2;
      final scaler = enhanceSpline ? 'spline' : 'lanczos';
      pre.add('scale=${evenWidth < 1 ? 1 : evenWidth}:-2:flags=$scaler');
    }
    if ((speedFactor - 1.0).abs() > 0.001) {
      pre.add('setpts=${(1.0 / speedFactor).toStringAsFixed(6)}*PTS');
    }
    final chain = pre.isEmpty ? 'null' : pre.join(',');

    final inputOpts = <String>[];
    if (!hasCut && startMs != null && startMs > 0) {
      inputOpts.addAll(['-ss', (startMs / 1000).toStringAsFixed(3)]);
    }
    // -t input-side: limits the decode, not the written stream. With cuts the
    // select filter would otherwise decode to source EOF (keepRanges is sorted,
    // so .last.endMs is where useful frames stop); with speed < 1 an
    // output-side -t would truncate the slowed result.
    if (hasCut) {
      inputOpts.addAll([
        '-t',
        (keepRanges.last.endMs / 1000).toStringAsFixed(3),
      ]);
    } else if (durationMs != null && durationMs > 0) {
      inputOpts.addAll(['-t', (durationMs / 1000).toStringAsFixed(3)]);
    }

    // Single-threaded decode + filtering, same reason as screenCapture's
    // `-threads 1`: gm_shim's crash guard is a per-thread setjmp/longjmp
    // (gm_shim.c) that only covers the thread calling gm_execute. Decoder
    // frame-threads and the filter thread pool are OS threads the guard never
    // sees, so a fault in either kills the whole app instead of returning
    // GM_ERR_CRASH. Their count is `nproc`-derived, which is why the same
    // build can survive one machine and die on another. Cost is small here —
    // the GIF passes are capped at 1280px / 21fps (maxGifWidthFor /
    // maxGifFpsFor) and the gif encoder is single-threaded anyway.
    const guardThreads = ['-threads', '1'];
    return (
      palettePass: [
        '-y', '-filter_threads', '1',
        ...guardThreads, ...inputOpts, '-i', inputPath,
        '-vf', '$chain,palettegen=stats_mode=diff',
        // Explicit bmp, not the extension-inferred png encoder. png means
        // deflate, which means zlib1.dll, and that is the only third-party
        // compressor anywhere in the video->GIF path — nothing else in this
        // app's export flow touches it. A heap overrun there would be
        // detected late (the abort lands during the render pass that follows)
        // and would be specific to GIF conversion, which matches the reported
        // symptom exactly. The palette is a 16x16 image, so bmp costs nothing.
        // This also restores the arrangement that shipped before --enable-zlib
        // was added to the FFmpeg build; see docs/architecture/ffmpeg.md's
        // build-config-gaps note.
        '-c:v', 'bmp',
        palettePath,
      ],
      renderPass: [
        '-y',
        '-filter_complex_threads',
        '1',
        ...guardThreads,
        ...inputOpts,
        '-i',
        inputPath,
        ...guardThreads,
        '-i',
        palettePath,
        '-filter_complex',
        '[0:v] $chain [x];[x][1:v] paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle',
        '-loop',
        '0',
        '-progress',
        'pipe:1',
        outputPath,
      ],
    );
  }

  /// Applies crop · resize · speed · text to an existing GIF in one pass.
  /// Caller must guard the no-op case (copy instead of re-encode).
  static List<String> gifEdit({
    required String inputPath,
    required String outputPath,
    int? cropX,
    int? cropY,
    int? cropW,
    int? cropH,
    int? scaleW,
    double speedFactor = 1.0,
    int? startMs,
    int? durationMs,
    String? drawText,
    String? drawTextFont,
    int drawTextSize = 36,
    String drawTextColor = 'white',
    String drawTextPosition = 'center',
    int? fps,
    int loopCount = 0,
    bool boomerang = false,
    bool smoothLoop = false,
    int crossfadeMs = 1000,
    int rotationQuarterTurns = 0,
    List<DrawTextSpec>? textSpecs,
    int? finalDelayCs,
  }) {
    if (smoothLoop && boomerang) {
      throw ArgumentError('smoothLoop and boomerang are mutually exclusive');
    }
    if (smoothLoop && (durationMs == null || durationMs <= 0)) {
      throw ArgumentError('smoothLoop requires a positive durationMs');
    }
    if (smoothLoop && fps == null) {
      throw ArgumentError('smoothLoop requires fps (xfade needs CFR input)');
    }
    final pre = <String>[];
    if (textSpecs != null && textSpecs.isNotEmpty) {
      pre.addAll(textSpecs.map(_drawTextPart));
    }
    final rotation = _rotationFilter(rotationQuarterTurns);
    final legacyText = _legacyDrawText(
      drawText,
      drawTextFont,
      drawTextSize,
      drawTextColor,
      drawTextPosition,
    );
    if (rotation != null && legacyText != null) pre.add(legacyText);
    if (cropX != null && cropY != null && cropW != null && cropH != null) {
      final exact = rotation == null ? '' : ':exact=1';
      pre.add('crop=$cropW:$cropH:$cropX:$cropY$exact');
    }
    if (rotation != null) pre.add(rotation);
    if (fps != null) pre.add('fps=$fps');
    if (scaleW != null) pre.add('scale=$scaleW:-1:flags=lanczos');
    if ((speedFactor - 1.0).abs() > 0.001) {
      pre.add('setpts=${(1.0 / speedFactor).toStringAsFixed(6)}*PTS');
    }
    if (rotation == null && legacyText != null) pre.add(legacyText);
    final chain = pre.isEmpty ? 'null' : pre.join(',');
    String body;
    if (smoothLoop) {
      final cf = crossfadeMs / 1000;
      final d = durationMs! / 1000 / speedFactor;
      if (d <= 2 * cf + 0.1) {
        throw ArgumentError(
          'smoothLoop: post-speed duration ${d}s too short for a ${cf}s crossfade',
        );
      }
      String f(double v) => v.toStringAsFixed(3);
      body =
          '$chain,split=3[p0][p1][p2];'
          '[p0]trim=0:${f(cf)},setpts=PTS-STARTPTS[head];'
          '[p1]trim=${f(d - cf)}:${f(d)},setpts=PTS-STARTPTS[tail];'
          '[p2]trim=${f(cf)}:${f(d - cf)},setpts=PTS-STARTPTS[mid];'
          '[tail][head]xfade=transition=fade:duration=${f(cf)}:offset=0[blend];'
          '[mid][blend]concat=n=2:v=1[a0];'
          '[a0]split[a][b]';
    } else if (boomerang) {
      // Boomerang: append a reversed copy of the (edited) stream so the GIF
      // plays forward then backward → seamless ping-pong loop.
      body =
          '$chain,split[fwd][r0];[r0]reverse[rev];[fwd][rev]concat=n=2:v=1,split[a][b]';
    } else {
      body = '$chain,split[a][b]';
    }
    final args = ['-y'];
    if (startMs != null && startMs > 0) {
      args.addAll(['-ss', (startMs / 1000).toStringAsFixed(3)]);
    }
    // -t must stay an input option (before -i): placed after -i it binds to
    // the output instead and truncates the written stream, not the source
    // read — invisible for a plain trim but cuts boomerang's reversed half
    // off entirely, since the write stops mid-forward-segment.
    if (durationMs != null && durationMs > 0) {
      args.addAll(['-t', (durationMs / 1000).toStringAsFixed(3)]);
    }
    args.addAll(['-i', inputPath]);
    // Scan all pixels so moving colors over transparency enter the palette.
    final paletteStats = rotation == null ? 'diff' : 'full';
    args.addAll([
      '-filter_complex',
      '$body;[a]palettegen=stats_mode=$paletteStats[p];[b][p]paletteuse=dither=bayer:bayer_scale=5',
      '-loop',
      '$loopCount',
      if (finalDelayCs != null) ...[
        '-fps_mode',
        'passthrough',
        '-enc_time_base',
        '1/100',
        '-final_delay',
        '$finalDelayCs',
      ],
      '-progress',
      'pipe:1',
      outputPath,
    ]);
    return args;
  }

  static String _atempoChain(double factor, {int digits = 4}) {
    final filters = <String>[];
    var f = factor;
    while (f > 2.0) {
      filters.add('atempo=2.0');
      f /= 2.0;
    }
    while (f < 0.5) {
      filters.add('atempo=0.5');
      f /= 0.5;
    }
    filters.add('atempo=${f.toStringAsFixed(digits)}');
    return filters.join(',');
  }

  /// Shared VP9/AV1 encoder arg block — used by [toWebm] and the WebM branch
  /// of [videoEdit] so the speed/quality flags live in exactly one place.
  static List<String> _webmEncoderArgs({
    required int crf,
    required int cpuUsed,
    required bool av1,
    required int threads,
  }) {
    final t = threads > 0 ? threads : Platform.numberOfProcessors;
    return av1
        ? [
            '-c:v',
            'libaom-av1',
            '-crf',
            '$crf',
            '-b:v',
            '0',
            '-cpu-used',
            '$cpuUsed',
            '-row-mt',
            '1',
            '-tile-columns',
            '2',
            '-threads',
            '$t',
          ]
        : [
            '-c:v',
            'libvpx-vp9',
            '-crf',
            '$crf',
            '-b:v',
            '0',
            '-cpu-used',
            '$cpuUsed',
            '-deadline',
            'good',
            '-row-mt',
            '1',
            '-tile-columns',
            '2',
            '-threads',
            '$t',
          ];
  }

  /// yuv420p (and gifs generally) require even dimensions. No cap: clamp
  /// source dims down to even. With a cap: clamp the smaller of (cap, source
  /// width) down to even; `-2` keeps height even and proportional. Never
  /// upscales.
  static String _webmScaleFilter(int? maxWidth) => maxWidth == null
      ? 'scale=trunc(iw/2)*2:trunc(ih/2)*2'
      : "scale='trunc(min($maxWidth,iw)/2)*2':-2";

  /// Convert video or GIF to WebM (VP9 by default, AV1 opt-in). [alpha]
  /// (yuva420p, VP9 only — caller forces `av1=false` when alpha is wanted)
  /// preserves GIF transparency. [keepAudio] should be caller-supplied
  /// `MediaInfo.hasAudio` (false for GIF input).
  static List<String> toWebm({
    required String inputPath,
    required String outputPath,
    required int crf,
    required int cpuUsed,
    bool av1 = false,
    int? maxWidth,
    bool keepAudio = false,
    bool alpha = false,
    int threads = 0,
  }) {
    final args = ['-y', '-i', inputPath, '-vf', _webmScaleFilter(maxWidth)];
    final wantAlpha = alpha && !av1;
    args.addAll(['-pix_fmt', wantAlpha ? 'yuva420p' : 'yuv420p']);
    if (wantAlpha) args.addAll(['-auto-alt-ref', '0']);
    args.addAll(
      _webmEncoderArgs(crf: crf, cpuUsed: cpuUsed, av1: av1, threads: threads),
    );
    if (keepAudio) {
      args.addAll(['-c:a', 'libopus', '-b:a', '128k']);
    } else {
      args.add('-an');
    }
    args.addAll(['-progress', 'pipe:1', outputPath]);
    return args;
  }

  static List<String> _encoderArgs(String encoder) => switch (encoder) {
    'h264_nvenc' => ['-c:v', 'h264_nvenc', '-cq', '23'],
    'h264_qsv' => ['-c:v', 'h264_qsv', '-global_quality', '23'],
    'h264_amf' => ['-c:v', 'h264_amf', '-qp_i', '23', '-qp_p', '23'],
    'h264_mediacodec' => ['-c:v', 'h264_mediacodec', '-b:v', '4M'],
    _ => ['-c:v', 'libx264', '-preset', 'fast', '-crf', '20'],
  };

  /// Screen Record: gdigrab capture of one monitor (physical px offset/size),
  /// optional mic input muxed in the same process (in-process, no sync step).
  /// [width]/[height] are clamped down to even — yuv420p requires it.
  /// [targetHeight], if given and smaller than the captured [height], adds a
  /// `-vf scale=-2:targetHeight` downscale (encoded directly here, not a
  /// later pass — concat/finalize stays `-c copy`). Never upscales.
  static List<String> screenCapture({
    required String outputPath,
    required int offsetX,
    required int offsetY,
    required int width,
    required int height,
    int framerate = 30,
    required int durationSeconds,
    String? micDeviceName,
    int? targetHeight,
  }) {
    final w = (width ~/ 2) * 2;
    final h = (height ~/ 2) * 2;
    final args = [
      '-y',
      '-nostats',
      '-loglevel',
      'warning',
      '-f',
      'gdigrab',
      '-framerate',
      '$framerate',
      '-offset_x',
      '$offsetX',
      '-offset_y',
      '$offsetY',
      '-video_size',
      '${w}x$h',
      '-draw_mouse',
      '1',
      '-i',
      'desktop',
    ];
    if (micDeviceName != null) {
      args.addAll(['-f', 'dshow', '-i', 'audio=$micDeviceName']);
    }
    if (targetHeight != null && targetHeight < h) {
      args.addAll(['-vf', 'scale=-2:$targetHeight']);
    }
    // -threads 1: gm_shim's crash guard (setjmp/longjmp) only covers the
    // thread that calls gm_execute -- libx264's default auto-threaded
    // encoder pool runs on OS threads the guard never sees, so a fault
    // there (e.g. a bad frame from a monitor-topology change mid-capture)
    // takes down the whole process uncaught. Single-threaded x264 stays
    // inside the guarded thread; -preset ultrafast barely benefits from
    // multi-threading at capture resolutions anyway.
    args.addAll([
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-threads',
      '1',
      '-crf',
      '23',
      '-pix_fmt',
      'yuv420p',
    ]);
    if (micDeviceName != null) {
      args.addAll(['-c:a', 'aac', '-b:a', '160k']);
    }
    args.addAll(['-t', '$durationSeconds', outputPath]);
    return args;
  }

  /// Lists DirectShow devices; caller parses device names from stderr.
  static List<String> listDshowDevicesArgs() => [
    '-list_devices',
    'true',
    '-f',
    'dshow',
    '-i',
    'dummy',
  ];

  /// Builds a concat demuxer list file (no per-entry duration — segments
  /// already carry their own timing) for [segmentPaths].
  static String buildSegmentConcatListContent(List<String> segmentPaths) {
    final buf = StringBuffer();
    for (final path in segmentPaths) {
      final escaped = path.replaceAll('\\', '/').replaceAll("'", r"\'");
      buf.writeln("file '$escaped'");
    }
    return buf.toString();
  }

  /// Stream-copy concat of recording segments (video, or audio wavs) via the
  /// concat demuxer — lossless, near-instant.
  static List<String> concatSegments({
    required String listFilePath,
    required String outputPath,
  }) => [
    '-y',
    '-f',
    'concat',
    '-safe',
    '0',
    '-i',
    listFilePath,
    '-c',
    'copy',
    outputPath,
  ];

  /// Finalize mux: bakes the system-audio loopback WAV (and, if the video
  /// already carries a mic AAC track, mixes both) into the recorded video.
  /// [itsOffsetSeconds] compensates the loopback-start vs. first-frame delta.
  static List<String> muxAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    bool videoHasAudio = false,
    double itsOffsetSeconds = 0,
  }) {
    final args = ['-y', '-i', videoPath];
    if (itsOffsetSeconds.abs() > 0.001) {
      args.addAll(['-itsoffset', itsOffsetSeconds.toStringAsFixed(3)]);
    }
    args.addAll(['-i', audioPath]);
    if (videoHasAudio) {
      args.addAll([
        '-filter_complex',
        '[0:a][1:a]amix=inputs=2:duration=first[a]',
        '-map',
        '0:v',
        '-map',
        '[a]',
      ]);
    } else {
      args.addAll(['-map', '0:v', '-map', '1:a']);
    }
    args.addAll(['-c:v', 'copy', '-c:a', 'aac', '-b:a', '160k', outputPath]);
    return args;
  }

  /// Builds a concat demuxer file listing [framePaths] at [fps].
  static String buildConcatFileContent(List<String> framePaths, int fps) {
    final duration = (1.0 / fps).toStringAsFixed(6);
    final buf = StringBuffer();
    for (final p in framePaths) {
      final escaped = p.replaceAll('\\', '/').replaceAll("'", r"\'");
      buf.writeln("file '$escaped'");
      buf.writeln('duration $duration');
    }
    // Repeat last frame without duration so concat demuxer honors its duration
    if (framePaths.isNotEmpty) {
      final lastEscaped = framePaths.last
          .replaceAll('\\', '/')
          .replaceAll("'", r"\'");
      buf.writeln("file '$lastEscaped'");
    }
    return buf.toString();
  }
}
