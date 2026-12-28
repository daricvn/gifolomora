import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';

void main() {
  final item = PngItem(id: '1', handle: 'a', segments: ['a.png']);
  final second = PngItem(id: '2', handle: 'b', segments: ['b.png']);

  test('only one explicit file uses Save As and freezes its selection', () {
    final files = [item];
    final single = PngSelection.files(files);
    files.add(second);
    expect(single.saveAs, isTrue);
    expect(PngSelection.files(files).saveAs, isFalse);
    expect(PngSelection.folder('root', [item]).saveAs, isFalse);
    expect(PngSelection.folder('root', []).items, isEmpty);
    expect(() => single.items.clear(), throwsUnsupportedError);
    expect(() => item.segments.clear(), throwsUnsupportedError);
  });

  test('relative segments cannot escape output folder', () {
    for (final bad in ['', '.', '..', '/tmp', r'..\escape', 'C:']) {
      expect(
        () => PngItem(id: '1', handle: 'a', segments: [bad, 'file.png']),
        throwsFormatException,
      );
    }
  });

  test('attempts describe candidate, totals include only saved bytes', () {
    final report = PngReport([
      PngResult.saved(item, const PngCandidate('out', 1000, 750), 'a'),
      PngResult.saved(second, const PngCandidate('src', 100, 108), 'b'),
      PngResult.failed(
        item,
        PngProblem.access,
        candidate: const PngCandidate('out', 900, 450),
      ),
      PngResult.failed(item, PngProblem.animated),
      PngResult.cancelled(second),
    ]);
    expect(report.results.map((r) => r.attemptedPercent), [
      -25,
      8,
      null,
      null,
      null,
    ]);
    expect(report.inputBytes, 1100);
    expect(report.writtenBytes, 850);
    expect(report.savedBytes, 250);
    expect(report.savedPercent!.toStringAsFixed(1), '22.7');
    expect(report.count(PngStatus.saved), 2);
    expect(report.count(PngStatus.unsupported), 1);
    expect(report.cancelled, isTrue);
  });

  test('exact byte comparisons survive small changes and empty totals', () {
    for (final delta in [-1, 0, 1]) {
      final saved = PngResult.saved(
        item,
        PngCandidate('out', 10000, 10000 + delta),
        'file',
      );
      expect(saved.attemptedPercent, delta / 100);
      expect(saved.writtenBytes, delta < 0 ? 9999 : 10000);
    }
    expect(PngReport([]).savedPercent, isNull);
    expect(
      PngReport([PngResult.failed(item, PngProblem.invalid)]).savedPercent,
      isNull,
    );
  });
}
