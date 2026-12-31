import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

int enhancementSamplesAtFrame(
  int frame,
  int framePeriodNumerator,
  int framePeriodDenominator,
) {
  final num =
      BigInt.from(frame) *
      BigInt.from(framePeriodNumerator) *
      BigInt.from(48000);
  final den = BigInt.from(framePeriodDenominator);
  return ((num * BigInt.two + den) ~/ (den * BigInt.two)).toInt();
}

/// Copies half-open source-frame ranges into a continuous signed 16-bit PCM
/// track. Round cumulative output boundaries so cuts cannot accumulate drift.
/// Fill gaps after the last decoded sample, including an empty decoded track.
Future<bool> joinEnhancementPcm({
  required File input,
  required File output,
  required List<EnhancementAudioSpan> spans,
  required int channels,
  required bool Function() cancelled,
  bool append = false,
}) async {
  final bytesPerSampleFrame = channels * 2;
  final source = await input.open();
  try {
    final sourceLength = await source.length();
    if (sourceLength % bytesPerSampleFrame != 0) {
      throw const FormatException('Partial enhancement audio sample');
    }
    final target = await output.open(
      mode: append ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    try {
      final buffer = Uint8List(64 * 1024);
      final silence = Uint8List(buffer.length);
      for (final span in spans) {
        if (cancelled()) return false;
        final inputStart = span.sourceStart * bytesPerSampleFrame;
        final inputEnd = span.sourceEnd * bytesPerSampleFrame;
        var outputRemaining =
            (span.outputEnd - span.outputStart) * bytesPerSampleFrame;
        var inputRemaining = math.min(
          outputRemaining,
          math.max(0, math.min(inputEnd, sourceLength) - inputStart),
        );
        if (inputRemaining > 0) await source.setPosition(inputStart);
        while (inputRemaining > 0) {
          if (cancelled()) return false;
          final requested = math.min(inputRemaining, buffer.length);
          final length = await source.readInto(buffer, 0, requested);
          if (length == 0) {
            throw const FormatException(
              'Enhancement audio ended while copying',
            );
          }
          await target.writeFrom(buffer, 0, length);
          inputRemaining -= length;
          outputRemaining -= length;
        }
        while (outputRemaining > 0) {
          if (cancelled()) return false;
          final length = math.min(outputRemaining, silence.length);
          await target.writeFrom(silence, 0, length);
          outputRemaining -= length;
        }
      }
      return !cancelled();
    } finally {
      await target.close();
    }
  } finally {
    await source.close();
  }
}

typedef EnhancementAudioSpan = ({
  int sourceStart,
  int sourceEnd,
  int outputStart,
  int outputEnd,
});
