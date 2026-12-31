import 'dart:convert';
import 'dart:io';

typedef _Packet = ({int start, int end, int bytes, String digest});
typedef AudioCopySpan = ({int start, int end, int outputStart});

/// Compressed audio selections with packet boundaries verified at 48 kHz.
final class EnhancementAudioCopy {
  const EnhancementAudioCopy._(
    this.codec,
    this._configuration,
    this._packets,
    this.spans,
  );

  final String codec;
  final String _configuration;
  final List<_Packet> _packets;
  final List<AudioCopySpan> spans;
  int get payloadBytes =>
      _packets.fold(0, (total, packet) => total + packet.bytes);

  bool matches(EnhancementAudioCopy other) {
    if (codec != other.codec ||
        _configuration != other._configuration ||
        _packets.length != other._packets.length) {
      return false;
    }
    for (var i = 0; i < _packets.length; i++) {
      if (_packets[i] != other._packets[i]) return false;
    }
    return true;
  }

  static final _digestPattern = RegExp(r'^[a-fA-F0-9]{64}$');

  static bool validSpans(List<AudioCopySpan> spans, int sampleCount) {
    if (spans.isEmpty || spans.length > 64) return false;
    var output = 0;
    var lastEnd = 0;
    for (final span in spans) {
      if (span.start < lastEnd ||
          span.end <= span.start ||
          span.end > 48000 * 86400 ||
          span.outputStart != output) {
        return false;
      }
      output += span.end - span.start;
      lastEnd = span.end;
    }
    return output == sampleCount;
  }

  static Future<EnhancementAudioCopy?> read(
    File manifest, {
    required int endSample,
    required bool webm,
    required bool Function() cancelled,
    bool exact = false,
    List<AudioCopySpan>? selection,
  }) async {
    final spans = selection ?? [(start: 0, end: endSample, outputStart: 0)];
    if (!validSpans(spans, endSample)) return null;
    final length = await manifest.length();
    if (length <= 0 || length >= 16 * 1024 * 1024) return null;
    int? numerator, denominator;
    String? codec, configuration;
    var spanIndex = 0;
    var previousEnd = spans.first.start;
    final packets = <_Packet>[];
    await for (final line
        in manifest
            .openRead()
            .transform(const Utf8Decoder())
            .transform(const LineSplitter())) {
      if (cancelled()) return null;
      if (line.startsWith('#tb 0: ')) {
        final parts = line.substring(7).split('/');
        if (parts.length != 2) return null;
        numerator = int.tryParse(parts[0]);
        denominator = int.tryParse(parts[1]);
      } else if (line.startsWith('#codec_id 0: ')) {
        codec = line.substring(13);
      } else if (line.startsWith('#extradata 0,')) {
        configuration = line.split(',').last.trim();
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        if (spanIndex == spans.length) {
          if (exact) return null;
          break;
        }
        if (numerator == null ||
            denominator == null ||
            numerator < 1 ||
            denominator < 1 ||
            numerator > 0x7fffffff ||
            denominator > 0x7fffffff) {
          return null;
        }
        final fields = line.split(',').map((value) => value.trim()).toList();
        if (fields.length < 6 || fields[0] != '0') return null;
        final dts = int.tryParse(fields[1]);
        final pts = int.tryParse(fields[2]);
        final duration = int.tryParse(fields[3]);
        final size = int.tryParse(fields[4]);
        final digest = fields[5];
        if (pts == null ||
            pts != dts ||
            duration == null ||
            duration <= 0 ||
            size == null ||
            size <= 0 ||
            !_digestPattern.hasMatch(digest)) {
          return null;
        }
        final scale = BigInt.from(numerator) * BigInt.from(48000);
        final divisor = BigInt.from(denominator);
        final startTicks = BigInt.from(pts) * scale;
        final endTicks = (BigInt.from(pts) + BigInt.from(duration)) * scale;
        final span = spans[spanIndex];
        if (endTicks <= BigInt.from(span.start) * divisor) {
          // Dependent codecs require their original start and priming.
          if (codec != 'alac') return null;
          continue;
        }
        // Side data may alter priming, padding, or codec configuration.
        if (fields.length != 6 ||
            startTicks % divisor != BigInt.zero ||
            endTicks % divisor != BigInt.zero ||
            endTicks > BigInt.from(span.end) * divisor) {
          return null;
        }
        final start = (startTicks ~/ divisor).toInt();
        final end = (endTicks ~/ divisor).toInt();
        if (start != previousEnd) return null;
        final shift = span.start - span.outputStart;
        packets.add((
          start: start - shift,
          end: end - shift,
          bytes: size,
          digest: digest,
        ));
        previousEnd = end;
        if (end == span.end) {
          spanIndex++;
          if (spanIndex < spans.length) previousEnd = spans[spanIndex].start;
        }
      }
    }
    final compatible = webm
        ? codec == 'vorbis' || codec == 'opus'
        : codec == 'aac' || codec == 'alac';
    if (!compatible ||
        (codec != 'alac' && (spans.length != 1 || spans.first.start != 0)) ||
        configuration == null ||
        !_digestPattern.hasMatch(configuration) ||
        packets.isEmpty ||
        spanIndex != spans.length) {
      return null;
    }
    return EnhancementAudioCopy._(
      codec!,
      configuration,
      packets,
      List.unmodifiable(spans),
    );
  }
}
