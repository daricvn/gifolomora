import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../core/services/ffmpeg/ffmpeg_backend.dart';
import '../../../core/services/ffmpeg/ffmpeg_progress.dart';
import '../../../core/services/ffmpeg/ffmpeg_service.dart';
import '../../../core/services/ffmpeg/video_enhancement_audio_copy.dart';
import '../../../core/services/ffmpeg/video_enhancement_pcm.dart';
import '../../../core/services/files/temp_file_service.dart';
import '../../../core/services/upscale/prepared_video_inference.dart';
import '../../../core/services/upscale/video_device_preference.dart';
import '../../../core/services/upscale/video_enhancement_eligibility.dart';
import '../../../core/services/upscale/video_execution_policy.dart';
import '../../../core/services/upscale/video_model_runner.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/result.dart';
import 'video_studio_controller.dart';

const videoEnhancementInputError = 'video-enhancement-input';
const videoEnhancementTimingError = 'video-enhancement-timing';
const videoEnhancementContainerError = 'video-enhancement-container';
const videoEnhancementCodecError = 'video-enhancement-codec';
const videoEnhancementPixelAspectError = 'video-enhancement-pixel-aspect';
const videoEnhancementFormatError = 'video-enhancement-format';
const videoEnhancementTrackError = 'video-enhancement-track';
const videoEnhancementReadError = 'video-enhancement-read';
const videoEnhancementStorageError = 'video-enhancement-storage';
const videoEnhancementFailedError = 'video-enhancement-failed';
const videoEnhancementDurationError = 'video-enhancement-duration';

enum VideoEnhancementPhase { preparing, cpu, gpu, encoding, audio }

typedef VideoEnhancementTrace = ({
  String stage,
  Duration elapsed,
  VideoModelDevice? device,
  Map<String, Object?> details,
});

class VideoEnhancementProgress extends FfmpegProgress {
  const VideoEnhancementProgress(
    this.phase, {
    required super.fraction,
    this.outputSize,
    this.audioStreamIndex,
    this.sdr = false,
  });
  final VideoEnhancementPhase phase;
  final ({int width, int height})? outputSize;
  final int? audioStreamIndex;
  final bool sdr;
}

class VideoEnhancementDiagnostic extends FfmpegError {
  const VideoEnhancementDiagnostic({
    required super.message,
    required String detail,
  }) : super(stderr: detail);
}

/// Each device attempt owns its encoder, replay and partial output.
final class WindowsVideoEnhancementJob implements VideoEnhancementJobRunner {
  WindowsVideoEnhancementJob({
    required this.libraryPath,
    required this.createBackend,
    required this.temp,
    this.assets,
    this.normalize = true,
    this.usePacked = true,
    this.onTrace,
    this.onPreEncodeRgb,
    this.executionProfiles = VideoExecutionPolicy.shippedProfiles,
  });

  static const modelAsset = 'assets/models/nanovsr_226k.onnx';
  static const _modelHash =
      'dff97db97799ef291e02b20312ab379ed651ec41e58b8797e93bbc60df0f6958';
  static const _longWindowAsset = 'assets/models/nanovsr_226k_t15.onnx';
  static const _longWindowHash =
      '4960c8626304ef82f6a63ed1a9093441813e399ea60462567382398c6e92c489';
  final String libraryPath;
  final FfmpegBackend Function() createBackend;
  final TempFileService temp;
  final AssetBundle? assets;
  final bool normalize;
  final bool usePacked;
  final void Function(VideoEnhancementTrace)? onTrace;
  final void Function(Uint8List)? onPreEncodeRgb;
  final List<VideoExecutionProfile> executionProfiles;
  _EnhancementAttempt? _active;

  @override
  Future<Result<File, FfmpegError>> run({
    required VideoStudioState edits,
    required VideoEnhancementOutput output,
    required bool forceCpu,
    required void Function(FfmpegProgress) onProgress,
    VideoEnhancementTier tier = VideoEnhancementTier.cpu,
    bool enhanceSpline = false,
  }) async {
    if (_active != null) {
      return const Err(FfmpegError(message: videoEnhancementFailedError));
    }
    final input = edits.sourceFile;
    final info = edits.sourceInfo;
    final selectedTier = forceCpu ? VideoEnhancementTier.cpu : tier;
    if (input == null ||
        info == null ||
        edits.hasText ||
        edits.smoothLoop ||
        (!normalize &&
            !selectedTier.accepts(
              width: info.width,
              height: info.height,
              durationMs: info.durationMs,
            ))) {
      return const Err(FfmpegError(message: videoEnhancementInputError));
    }
    if (!normalize && info.rotationQuarterTurns != 0) {
      return const Err(FfmpegError(message: videoEnhancementFormatError));
    }
    final gif = output == VideoEnhancementOutput.gif;
    final webm = output == VideoEnhancementOutput.webm;
    final previewVideo = edits.enhancementVideoStream;
    final previewAudio = gif ? null : edits.enhancementAudioStream;
    if (normalize &&
        ((previewVideo != null && previewVideo.index == null) ||
            (previewAudio != null && previewAudio.index == null))) {
      return const Err(FfmpegError(message: videoEnhancementTrackError));
    }
    final attempt = _EnhancementAttempt();
    _active = attempt;
    final watch = onTrace == null ? null : (Stopwatch()..start());
    void trace(
      String stage, {
      VideoModelDevice? device,
      Map<String, Object?> details = const {},
    }) => onTrace?.call((
      stage: stage,
      elapsed: watch!.elapsed,
      device: device,
      details: details,
    ));
    String? directory;
    File? published;
    try {
      onProgress(
        const VideoEnhancementProgress(
          VideoEnhancementPhase.preparing,
          fraction: 0,
        ),
      );
      final jobDir = directory = await temp.createJobDir();
      attempt.check();
      bool hasSpace(int bytes) {
        final available = TempFileService.availableWindowsBytes(jobDir);
        return available == null || available >= bytes;
      }

      void requireSpace(int bytes) {
        if (!hasSpace(bytes)) {
          throw const FfmpegError(message: videoEnhancementStorageError);
        }
      }

      requireSpace(await input.length());
      final staged = File(
        p.join(jobDir, normalize ? 'source.media' : 'source.mov'),
      );
      final target = await staged.open(mode: FileMode.writeOnly);
      try {
        await for (final chunk in input.openRead()) {
          attempt.check();
          await target.writeFrom(chunk);
        }
      } finally {
        await target.close();
      }
      trace('source-staged');
      final timeline = await scanVideoEnhancementTimeline(
        libraryPath: libraryPath,
        inputPath: staged.path,
        tier: selectedTier,
        width: info.width,
        height: info.height,
        speed: edits.speedFactor,
        cancelled: () => attempt.cancelled,
        keepRanges: edits.hasTrim || edits.hasCut ? edits.keepRanges : null,
        retainedSecondsCap: gif ? 40 : null,
        normalize: normalize,
        videoStreamIndex: previewVideo?.index ?? -1,
        audioStreamIndex: gif
            ? enhancementAudioDisabled
            : previewAudio?.index ?? -1,
        videoStreamId: previewVideo?.id,
        audioStreamId: previewAudio?.id,
      );
      if (onTrace != null) {
        final plan = timeline.normalizationPlan;
        trace(
          'timing',
          details: {
            'slots': timeline.retainedFrameCount,
            'sourceRate':
                '${timeline.sourceRate.numerator}/${timeline.sourceRate.denominator}',
            'audioStream': timeline.audioStreamIndex,
            'audioSamples': timeline.audioStreamIndex == null
                ? null
                : timeline.outputSampleCount,
            'pts': plan == null
                ? null
                : sha256
                      .convert(plan.sourcePts.buffer.asUint8List())
                      .toString(),
            'identities': plan == null
                ? null
                : sha256
                      .convert(plan.frameIdentities.buffer.asUint8List())
                      .toString(),
          },
        );
      }
      final source = normalize ? timeline.sourceDescriptor : null;
      final crop = edits.cropNormalized;
      final displayWidth = source?.displayWidth ?? info.width;
      final displayHeight = source?.displayHeight ?? info.height;
      final cropWidth = (crop.width * displayWidth).round();
      final cropHeight = (crop.height * displayHeight).round();
      if (cropWidth <= 0 ||
          cropWidth > displayWidth ||
          cropHeight <= 0 ||
          cropHeight > displayHeight) {
        return const Err(FfmpegError(message: videoEnhancementInputError));
      }
      final geometry = source == null
          ? VideoEnhancementGeometry(
              x: (crop.left * displayWidth).round().clamp(
                0,
                displayWidth - cropWidth,
              ),
              y: (crop.top * displayHeight).round().clamp(
                0,
                displayHeight - cropHeight,
              ),
              width: cropWidth,
              height: cropHeight,
              turns: edits.rotationQuarterTurns,
            )
          : VideoEnhancementGeometry.fromSource(
              source,
              left: crop.left,
              top: crop.top,
              width: crop.width,
              height: crop.height,
              turns: edits.rotationQuarterTurns,
            );
      final outputSize = enhancementOutputSize(
        geometry.outputWidth,
        geometry.outputHeight,
        requestedWidth: edits.targetWidth,
        gifWidthCap: gif && !edits.forceOriginalGifWidthActive
            ? edits.maxGifWidth
            : null,
      );
      final (width: width, height: height) = outputSize;
      if (!videoEnhancementOutputSupported(width, height)) {
        return const Err(FfmpegError(message: videoEnhancementInputError));
      }
      final audible = !gif && timeline.audioStreamIndex != null;
      void report(VideoEnhancementPhase phase, double fraction) {
        onProgress(
          VideoEnhancementProgress(
            phase,
            fraction: fraction,
            outputSize: outputSize,
            audioStreamIndex: audible && (source?.audioTrackCount ?? 0) > 1
                ? timeline.audioStreamIndex
                : null,
            sdr: timeline.normalizationPlan?.hasHdr == true,
          ),
        );
      }

      if (!gif &&
          (timeline.ambiguousAudio ||
              (audible && timeline.audioChannels == null))) {
        return const Err(FfmpegError(message: videoEnhancementAudioError));
      }
      final pcmChannels = timeline.audioChannels == 1 ? 1 : 2;

      final backend = attempt.backend = createBackend();
      final ffmpeg = FfmpegService(backend, temp);
      if (!await ffmpeg.supportsEnhancementEncoder(
        webm: webm,
        gif: gif,
        audible: audible,
      )) {
        attempt.check();
        return const Err(FfmpegError(message: videoEnhancementFailedError));
      }
      final preflightSpans = normalize
          ? timeline.normalizationPlan?.spans
          : null;
      final audioSpans = preflightSpans
          ?.map<EnhancementAudioSpan>(
            (span) => (
              sourceStart: span.sourceStartSample,
              sourceEnd: span.sourceEndSample,
              outputStart: span.outputStartSample,
              outputEnd: span.outputEndSample,
            ),
          )
          .toList(growable: false);
      final audioManifest = p.join(jobDir, 'audio-packets.txt');
      List<AudioCopySpan>? audioCopySpans() {
        if (preflightSpans == null) return null;
        final spans = <AudioCopySpan>[];
        for (final span in preflightSpans) {
          final start = span.sourceStartTicks.scaled(
            timeline.timeBaseNumerator * 48000,
            timeline.timeBaseDenominator,
          );
          final end = span.sourceEndTicks.scaled(
            timeline.timeBaseNumerator * 48000,
            timeline.timeBaseDenominator,
          );
          if (start.numerator % start.denominator != BigInt.zero ||
              end.numerator % end.denominator != BigInt.zero ||
              start.numerator < BigInt.zero ||
              end.numerator > BigInt.from(48000 * 86400) * end.denominator) {
            return null;
          }
          spans.add((
            start: (start.numerator ~/ start.denominator).toInt(),
            end: (end.numerator ~/ end.denominator).toInt(),
            outputStart: span.outputStartSample,
          ));
        }
        return spans;
      }

      final mayCopy =
          audible &&
          timeline.speed.numerator == timeline.speed.denominator &&
          edits.volume == 1;
      final copySpans = mayCopy ? audioCopySpans() : null;
      final packetCopy = copySpans != null
          ? await ffmpeg.inspectEnhancementAudioCopy(
              input: staged,
              scratchPath: audioManifest,
              stream: '${timeline.audioStreamIndex}',
              sampleCount: timeline.outputSampleCount,
              webm: webm,
              cancelled: () => attempt.cancelled,
              selection: copySpans,
            )
          : null;
      attempt.check();

      Future<File> prepareAudio() async {
        final pcm = await ffmpeg.prepareEnhancementAudio(
          input: staged,
          scratchPath: p.join(jobDir, 'source.pcm'),
          outputPath: p.join(jobDir, 'retained.pcm'),
          streamIndex: timeline.audioStreamIndex!,
          channels: pcmChannels,
          originTicks: timeline.firstPts,
          timeBaseNumerator: timeline.timeBaseNumerator,
          timeBaseDenominator: timeline.timeBaseDenominator,
          framePeriodNumerator: timeline.sourceRate.denominator,
          framePeriodDenominator: timeline.sourceRate.numerator,
          retainedRanges: timeline.ranges,
          retainedSamples: audioSpans,
          stagedInputs: true,
          cancelled: () => attempt.cancelled,
        );
        attempt.check();
        if (!pcm.isOk) {
          Log.e('VideoEnhancement', pcm.error.message, pcm.error.stderr);
          throw _audioError(pcm.error);
        }
        return pcm.value;
      }

      final longWindow = videoEnhancementUsesLongWindow(
        displayWidth,
        displayHeight,
      );
      final data = await (assets ?? rootBundle).load(
        longWindow ? _longWindowAsset : modelAsset,
      );
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final modelHash = longWindow ? _longWindowHash : _modelHash;
      if (sha256.convert(bytes).toString() != modelHash) {
        return const Err(
          FfmpegError(message: videoEnhancementUnavailableError),
        );
      }
      final model = File(p.join(jobDir, 'model.onnx'));
      final modelRaster = selectedTier.fit(
        geometry.outputWidth,
        geometry.outputHeight,
      );
      final windowScratchBytes =
          modelRaster.width *
          modelRaster.height *
          16 *
          3 *
          (longWindow ? 15 : 9);
      requireSpace(bytes.length + windowScratchBytes);
      await model.writeAsBytes(bytes);
      attempt.check();
      trace('model-staged');

      final fps = edits.fps.clamp(1, edits.maxGifFps);
      final outputFile = File(
        p.join(
          jobDir,
          'output.${gif
              ? 'gif'
              : webm
              ? 'webm'
              : 'mp4'}',
        ),
      );
      final replay = File(p.join(jobDir, 'replay.mov'));
      final videoOnly = File(p.join(jobDir, webm ? 'video.webm' : 'video.mp4'));
      final palette = File(p.join(jobDir, 'palette.bmp'));
      final tileScratch = File(p.join(jobDir, 'window.rgb'));
      final useSpline = enhanceSpline || edits.enhanceSpline;

      Future<File> encode(
        VideoModelDevice device,
        VideoExecutionPolicy policy,
      ) async {
        var complete = false;
        try {
          final deviceTier = device == VideoModelDevice.cpu
              ? VideoEnhancementTier.cpu
              : selectedTier;
          final raster = normalize
              ? deviceTier.fit(geometry.outputWidth, geometry.outputHeight)
              : (width: geometry.outputWidth, height: geometry.outputHeight);
          trace(
            'attempt-start',
            device: device,
            details: {
              'modelWidth': raster.width,
              'modelHeight': raster.height,
              'outputWidth': width,
              'outputHeight': height,
              'slots': timeline.retainedFrameCount,
              'window': longWindow ? 15 : 9,
              'sessions': policy.sessions,
              'intraOpThreads': policy.intraOpThreads,
              'lookahead': policy.lookahead,
              'packed': usePacked,
            },
          );
          final phase = device == VideoModelDevice.gpu
              ? VideoEnhancementPhase.gpu
              : VideoEnhancementPhase.cpu;
          report(phase, 0.05);
          var progressFrames = 0.0;
          void reportInference(double frames) {
            if (frames <= progressFrames) return;
            progressFrames = frames;
            report(phase, 0.05 + 0.8 * (frames / timeline.retainedFrameCount));
          }

          void encodeProgress(FfmpegProgress progress) => report(
            VideoEnhancementPhase.encoding,
            0.85 + 0.15 * progress.fraction.clamp(0.0, 1.0),
          );

          var encoderExited = false;
          var rgbFrames = 0;
          void traceRgb(Uint8List frame) {
            rgbFrames++;
            if (rgbFrames == 1) trace('first-rgb', device: device);
            if (rgbFrames == timeline.retainedFrameCount) {
              trace('last-rgb', device: device);
            }
            onPreEncodeRgb?.call(frame);
          }

          final streamed = await ffmpeg.streamEnhancement(
            outputPath: gif
                ? replay.path
                : audible
                ? videoOnly.path
                : outputFile.path,
            width: width,
            height: height,
            frameCount: timeline.retainedFrameCount,
            frameRateNumerator: timeline.sourceRate.numerator,
            frameRateDenominator: timeline.sourceRate.denominator,
            speedNumerator: timeline.speed.numerator,
            speedDenominator: timeline.speed.denominator,
            replayFps: gif ? fps : null,
            webm: webm,
            tagBt709: timeline.normalizationPlan?.hasHdr == true,
            totalMs: timeline.outputDurationMs,
            onWorkerExit: () => encoderExited = true,
            produce: (writeFrame) async {
              await produceVideoEnhancement(
                libraryPath: libraryPath,
                inputPath: staged.path,
                modelPath: model.path,
                scratchPath: tileScratch.path,
                tier: deviceTier,
                device: device,
                width: source?.codedWidth ?? info.width,
                height: source?.codedHeight ?? info.height,
                outputWidth: width,
                outputHeight: height,
                geometry: geometry,
                timeline: timeline,
                normalize: normalize,
                spline: useSpline,
                cancelled: () => attempt.cancelled || encoderExited,
                writeFrame: writeFrame,
                onProgress: reportInference,
                executionPolicy: policy,
                usePacked: usePacked,
                onPreEncodeRgb: onTrace == null ? onPreEncodeRgb : traceRgb,
                onPeakCommit: onTrace == null
                    ? null
                    : (bytes) => trace(
                        'model-peak-commit',
                        device: device,
                        details: {'bytes': bytes},
                      ),
              );
              encodeProgress(const FfmpegProgress(fraction: 0));
            },
          );
          attempt.check();
          if (!streamed.isOk) throw streamed.error;
          trace('frames-streamed', device: device);

          bool valid(MediaInfo? info, {required bool hasAudio}) =>
              info != null &&
              info.width == width &&
              info.height == height &&
              info.durationMs > 0 &&
              info.hasAudio == hasAudio &&
              (gif ||
                  (info.durationMs - timeline.outputDurationMs).abs() <=
                      (webm ? 25 : 3));

          if (audible) {
            final encodedVideo = await ffmpeg.probe(videoOnly);
            attempt.check();
            if (!valid(encodedVideo, hasAudio: false)) {
              throw const FfmpegError(message: videoEnhancementFailedError);
            }
            var copied = false;
            final videoBytes = await videoOnly.length();
            const muxHeadroom = 1024 * 1024;
            if (packetCopy != null &&
                hasSpace(videoBytes + packetCopy.payloadBytes + muxHeadroom)) {
              final muxed = await ffmpeg.remuxEnhancementAudio(
                video: videoOnly,
                audio: staged,
                outputPath: outputFile.path,
                webm: webm,
                sampleCount: timeline.outputSampleCount,
                streamIndex: timeline.audioStreamIndex,
                copySelection: packetCopy,
              );
              attempt.check();
              if (muxed.isOk &&
                  valid(await ffmpeg.probe(outputFile), hasAudio: true)) {
                final verified = await ffmpeg.inspectEnhancementAudioCopy(
                  input: outputFile,
                  scratchPath: audioManifest,
                  stream: 'a:0',
                  sampleCount: timeline.outputSampleCount,
                  webm: webm,
                  cancelled: () => attempt.cancelled,
                  exact: true,
                );
                copied = verified != null && packetCopy.matches(verified);
              }
              attempt.check();
            }
            if (!copied) {
              if (await outputFile.exists()) await outputFile.delete();
              report(VideoEnhancementPhase.audio, 0.97);
              final preSpeedSamples =
                  audioSpans?.last.outputEnd ??
                  enhancementSamplesAtFrame(
                    timeline.retainedFrameCount,
                    timeline.sourceRate.denominator,
                    timeline.sourceRate.numerator,
                  );
              requireSpace(preSpeedSamples * pcmChannels * 4);
              final audio = await prepareAudio();
              try {
                final audioBytes = timeline.outputSampleCount * 20000 ~/ 48000;
                requireSpace(videoBytes + audioBytes + muxHeadroom);
                final muxed = await ffmpeg.remuxEnhancementAudio(
                  video: videoOnly,
                  audio: audio,
                  outputPath: outputFile.path,
                  webm: webm,
                  sampleCount: timeline.outputSampleCount,
                  channels: pcmChannels,
                  speedNumerator: timeline.speed.numerator,
                  speedDenominator: timeline.speed.denominator,
                  volume: edits.volume,
                );
                attempt.check();
                if (muxed.isErr) throw _audioError(muxed.error);
                if (!valid(await ffmpeg.probe(outputFile), hasAudio: true)) {
                  throw const FfmpegError(message: videoEnhancementAudioError);
                }
                attempt.check();
              } finally {
                if (await audio.exists()) await audio.delete();
              }
            }
            trace('audio-ready', device: device);
          }

          if (gif) {
            final result = await ffmpeg.encodeNanoVsrGif(
              input: replay,
              outputPath: outputFile.path,
              palettePath: palette.path,
              fps: fps,
              totalMs: timeline.outputDurationMs,
              alreadySampled: true,
              speedFactor:
                  timeline.speed.numerator / timeline.speed.denominator,
              onProgress: encodeProgress,
              cancelled: () => attempt.cancelled,
            );
            attempt.check();
            if (!result.isOk) throw result.error;
            trace('gif-ready', device: device);
          }
          final encoded = await ffmpeg.probe(outputFile);
          attempt.check();
          if (!valid(encoded, hasAudio: audible)) {
            throw const FfmpegError(message: videoEnhancementFailedError);
          }
          encodeProgress(const FfmpegProgress(fraction: 1));
          trace('attempt-verified', device: device);
          complete = true;
          return outputFile;
        } finally {
          for (final file in [
            replay,
            videoOnly,
            palette,
            tileScratch,
            if (!complete) outputFile,
          ]) {
            if (await file.exists()) await file.delete();
          }
        }
      }

      var memoryRetried = false;
      Future<File> runDevice(VideoModelDevice device) async {
        final raster =
            (device == VideoModelDevice.cpu
                    ? VideoEnhancementTier.cpu
                    : selectedTier)
                .fit(geometry.outputWidth, geometry.outputHeight);
        final policy = !normalize || !usePacked
            ? const VideoExecutionPolicy.serial()
            : await VideoExecutionPolicy.forWindowsJob(
                profiles: executionProfiles,
                modelHash: modelHash,
                device: device,
                width: raster.width,
                height: raster.height,
              );
        attempt.check();
        try {
          return await encode(device, policy);
        } on VideoInferenceMemoryFailure {
          attempt.check();
          if (memoryRetried) rethrow;
          memoryRetried = true;
          trace('memory-retry', device: device);
          return encode(device, const VideoExecutionPolicy.serial());
        }
      }

      final result = await runVideoWithDevicePreference(
        preference: VideoDevicePreference(
          softwareRendering: forceCpu,
          useCpu: selectedTier == VideoEnhancementTier.cpu,
        ),
        cancelled: () => attempt.cancelled,
        cpuPreflight: () async =>
            normalize ||
            VideoEnhancementTier.cpu.acceptsDimensions(info.width, info.height),
        runCpu: () => runDevice(VideoModelDevice.cpu),
        runGpu: () => runDevice(VideoModelDevice.gpu),
        isRecoverableGpuError: (error) {
          if (error is! VideoGpuUnavailable) return false;
          Log.d(
            'VideoEnhancement',
            'DirectML unavailable during job. Retrying on CPU.',
          );
          return true;
        },
      );
      for (final file in [staged, model]) {
        if (await file.exists()) await file.delete();
      }
      attempt.check();
      published = result;
      return Ok(result);
    } on VideoInferenceCancelled {
      return const Err(FfmpegError.cancelled());
    } on VideoCpuUnavailable {
      return const Err(FfmpegError(message: videoEnhancementGpuRequiredError));
    } on PreparedVideoInvalid catch (error) {
      Log.d('VideoEnhancement', error.toString());
      final message = switch (error.issue) {
        VideoEnhancementInputIssue.timing => videoEnhancementTimingError,
        VideoEnhancementInputIssue.container => videoEnhancementContainerError,
        VideoEnhancementInputIssue.codec => videoEnhancementCodecError,
        VideoEnhancementInputIssue.pixelAspect =>
          videoEnhancementPixelAspectError,
        VideoEnhancementInputIssue.format => videoEnhancementFormatError,
        VideoEnhancementInputIssue.tracks => videoEnhancementTrackError,
        VideoEnhancementInputIssue.read => videoEnhancementReadError,
        VideoEnhancementInputIssue.duration => videoEnhancementDurationError,
        null => videoEnhancementInputError,
      };
      return Err(
        normalize && error.issue != VideoEnhancementInputIssue.duration
            ? VideoEnhancementDiagnostic(message: message, detail: error.reason)
            : FfmpegError(message: message),
      );
    } on FfmpegError catch (error) {
      if (attempt.cancelled || error.cancelled) {
        return const Err(FfmpegError.cancelled());
      }
      Log.e('VideoEnhancement', error.message, error.stderr);
      return Err(
        FfmpegError(
          message: switch (error.message) {
            videoEnhancementAudioError ||
            videoEnhancementStorageError => error.message,
            _ =>
              _isDiskFull(error)
                  ? videoEnhancementStorageError
                  : videoEnhancementFailedError,
          },
        ),
      );
    } on FileSystemException catch (error) {
      if (attempt.cancelled) return const Err(FfmpegError.cancelled());
      final code = error.osError?.errorCode;
      return Err(
        FfmpegError(
          message: code == 39 || code == 112
              ? videoEnhancementStorageError
              : videoEnhancementFailedError,
        ),
      );
    } catch (error, stack) {
      if (attempt.cancelled) return const Err(FfmpegError.cancelled());
      Log.e('VideoEnhancement', 'Windows enhancement failed', error, stack);
      return const Err(FfmpegError(message: videoEnhancementFailedError));
    } finally {
      try {
        attempt.backend?.dispose();
        if (published == null && directory != null) {
          await temp.cleanJob(directory);
        }
      } finally {
        _active = null;
        attempt.done.complete();
      }
    }
  }

  @override
  Future<void> cancel() async {
    final attempt = _active;
    if (attempt == null) return;
    attempt.cancelled = true;
    try {
      await attempt.backend?.cancel();
    } finally {
      await attempt.done.future;
    }
  }
}

bool _isDiskFull(FfmpegError error) {
  final detail = '${error.message} ${error.stderr ?? ''}'.toLowerCase();
  return detail.contains('no space left on device') ||
      detail.contains('not enough space on the disk') ||
      detail.contains('disk is full');
}

FfmpegError _audioError(FfmpegError error) => FfmpegError(
  message: _isDiskFull(error)
      ? videoEnhancementStorageError
      : videoEnhancementAudioError,
  exitCode: error.exitCode,
  stderr: error.stderr,
);

final class _EnhancementAttempt {
  FfmpegBackend? backend;
  bool cancelled = false;
  final done = Completer<void>();

  void check() {
    if (cancelled) throw const VideoInferenceCancelled();
  }
}
