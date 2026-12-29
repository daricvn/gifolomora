import '../../upscale_image/model/image_selection.dart';

enum PngQuality { lossless, balanced, smallest }

enum PngSpeed { fast, thorough }

enum PngProblem implements Exception { animated, invalid, tooLarge, access }

enum PngStatus { saved, failed, unsupported, cancelled }

typedef PngItem = ImageItem;
typedef PngSelection = ImageSelection;
typedef PngSource = ImageSource;

/// The output path always points at the bytes to export, including fallback.
class PngCandidate {
  const PngCandidate(this.path, this.inputBytes, this.candidateBytes);

  final String path;
  final int inputBytes;
  final int candidateBytes;
  int get outputBytes =>
      candidateBytes < inputBytes ? candidateBytes : inputBytes;
}

class PngResult {
  PngResult.saved(this.item, PngCandidate candidate, this.destination)
    : status = PngStatus.saved,
      inputBytes = candidate.inputBytes,
      candidateBytes = candidate.candidateBytes,
      writtenBytes = candidate.outputBytes,
      error = null;

  PngResult.failed(this.item, PngProblem problem, {PngCandidate? candidate})
    : error = problem,
      status = problem == PngProblem.animated || problem == PngProblem.tooLarge
          ? PngStatus.unsupported
          : PngStatus.failed,
      inputBytes = candidate?.inputBytes,
      candidateBytes = candidate?.candidateBytes,
      writtenBytes = null,
      destination = null;

  const PngResult.cancelled(this.item)
    : status = PngStatus.cancelled,
      inputBytes = null,
      candidateBytes = null,
      writtenBytes = null,
      destination = null,
      error = null;

  final PngItem item;
  final PngStatus status;
  final int? inputBytes;
  final int? candidateBytes;
  final int? writtenBytes;
  final String? destination;
  final PngProblem? error;

  double? get attemptedPercent => writtenBytes == null || inputBytes! <= 0
      ? null
      : 100 * (candidateBytes! - inputBytes!) / inputBytes!;
}

class PngReport {
  PngReport(List<PngResult> source)
    : results = List.unmodifiable(source),
      _totals = _PngReportTotals(source);

  final List<PngResult> results;
  final _PngReportTotals _totals;
  int count(PngStatus status) => _totals.counts[status] ?? 0;
  bool get cancelled => results.any((r) => r.status == PngStatus.cancelled);
  int get inputBytes => _totals.inputBytes;
  int get writtenBytes => _totals.writtenBytes;
  int get savedBytes => inputBytes - writtenBytes;
  double? get savedPercent =>
      inputBytes == 0 ? null : 100 * savedBytes / inputBytes;
}

class _PngReportTotals {
  _PngReportTotals(List<PngResult> results) {
    for (final result in results) {
      counts.update(result.status, (value) => value + 1, ifAbsent: () => 1);
      if (result.writtenBytes != null) {
        inputBytes += result.inputBytes!;
        writtenBytes += result.writtenBytes!;
      }
    }
  }

  final counts = <PngStatus, int>{};
  int inputBytes = 0;
  int writtenBytes = 0;
}
