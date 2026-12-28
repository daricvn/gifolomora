import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';
import '../model/png_models.dart';

class PngResultsDialog extends StatelessWidget {
  const PngResultsDialog({super.key, required this.report});

  final PngReport report;

  static Future<void> show(BuildContext context, PngReport report) =>
      showDialog<void>(
        context: context,
        builder: (_) => PngResultsDialog(report: report),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final saved = report.savedBytes;
    final percent = report.savedPercent;
    return AlertDialog(
      backgroundColor: AppColors.bg1,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      title: Text(
        report.cancelled ? l10n.pngCancelledResultsTitle : l10n.pngResultsTitle,
        style: const TextStyle(color: AppColors.textHi),
      ),
      content: SizedBox(
        width: 520,
        height: MediaQuery.sizeOf(context).height * .62,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  GlassContainer(
                    blur: 0,
                    borderRadius: 14,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Text(
                          l10n.pngTotals(
                            _bytes(report.inputBytes),
                            _bytes(report.writtenBytes),
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          l10n.pngSavedSummary(
                            percent == null
                                ? '—'
                                : '${percent.toStringAsFixed(1)}%',
                            _bytes(saved),
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: saved > 0
                                ? Colors.lightGreenAccent
                                : AppColors.textLo,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.center,
                          children: [
                            _count(
                              l10n.pngSavedCount(report.count(PngStatus.saved)),
                              Colors.lightGreenAccent,
                            ),
                            _count(
                              l10n.pngFailedCount(
                                report.count(PngStatus.failed),
                              ),
                              Colors.redAccent,
                            ),
                            _count(
                              l10n.pngUnsupportedCount(
                                report.count(PngStatus.unsupported),
                              ),
                              Colors.orangeAccent,
                            ),
                            if (report.cancelled)
                              _count(
                                l10n.pngCancelledCount(
                                  report.count(PngStatus.cancelled),
                                ),
                                AppColors.textLo,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            SliverList.builder(
              itemCount: report.results.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: _resultRow(l10n, report.results[index]),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonClose),
        ),
      ],
    );
  }

  Widget _resultRow(AppLocalizations l10n, PngResult result) {
    final color = switch (result.status) {
      PngStatus.saved when result.candidateBytes! < result.inputBytes! =>
        Colors.lightGreenAccent,
      PngStatus.saved => Colors.redAccent,
      PngStatus.failed => Colors.redAccent,
      PngStatus.unsupported => Colors.orangeAccent,
      PngStatus.cancelled => AppColors.textLo,
    };
    final label = switch (result.status) {
      PngStatus.saved =>
        result.candidateBytes! < result.inputBytes!
            ? _change(l10n, result)
            : result.candidateBytes == result.inputBytes
            ? l10n.pngOriginalCopied
            : _larger(l10n, result),
      PngStatus.failed => _errorText(l10n, result.error),
      PngStatus.unsupported => _errorText(l10n, result.error),
      PngStatus.cancelled => l10n.pngOutcomeCancelled,
    };
    final sizes = result.inputBytes == null
        ? null
        : '${_bytes(result.inputBytes!)} → '
              '${result.writtenBytes == null ? l10n.pngNotWritten : _bytes(result.writtenBytes!)}';
    return GlassContainer(
      blur: 0,
      borderRadius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      child: Row(
        children: [
          Icon(Icons.image_outlined, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: result.item.relativePath,
              child: Text(
                result.item.relativePath,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (sizes != null)
                  Text(
                    sizes,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 12,
                    ),
                  ),
                Text(
                  label,
                  textAlign: TextAlign.end,
                  style: TextStyle(color: color, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _change(AppLocalizations l10n, PngResult result) {
    final pct = result.attemptedPercent!;
    if (pct.abs() < .1) return l10n.pngTinySmaller;
    final value = pct
        .abs()
        .toStringAsFixed(1)
        .replaceFirst(RegExp(r'\.0$'), '');
    return l10n.pngSmaller(value);
  }

  String _larger(AppLocalizations l10n, PngResult result) {
    final pct = result.attemptedPercent!;
    if (pct.abs() < .1) return l10n.pngTinyLarger;
    final value = pct
        .abs()
        .toStringAsFixed(1)
        .replaceFirst(RegExp(r'\.0$'), '');
    return l10n.pngLarger(value);
  }

  String _errorText(AppLocalizations l10n, PngProblem? error) =>
      switch (error) {
        PngProblem.animated => l10n.pngErrorAnimated,
        PngProblem.invalid => l10n.pngErrorInvalid,
        PngProblem.tooLarge => l10n.pngErrorTooLarge,
        PngProblem.access => l10n.pngErrorAccess,
        null => l10n.pngOutcomeFailed,
      };

  Widget _count(String text, Color color) => Text(
    text,
    style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
  );

  String _bytes(int value) {
    if (value < 1024) return '$value B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
