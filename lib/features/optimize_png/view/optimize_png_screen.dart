import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/optimize_png_controller.dart';
import '../model/png_models.dart';
import '../widgets/png_results_dialog.dart';
import '../widgets/png_source_card.dart';

class OptimizePngScreen extends ConsumerStatefulWidget {
  const OptimizePngScreen({super.key});

  @override
  ConsumerState<OptimizePngScreen> createState() => _OptimizePngScreenState();
}

class _OptimizePngScreenState extends ConsumerState<OptimizePngScreen> {
  PngReport? _shownReport;
  bool _isDragHovering = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(optimizePngControllerProvider);
    final ctrl = ref.read(optimizePngControllerProvider.notifier);
    final l10n = AppLocalizations.of(context)!;
    final canRun =
        state.selection != null &&
        state.selection!.items.isNotEmpty &&
        !state.busy;
    if (state.report != null && state.report != _shownReport) {
      _shownReport = state.report;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) PngResultsDialog.show(context, state.report!);
      });
    }

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDragHovering = true),
      onDragExited: (_) => setState(() => _isDragHovering = false),
      onDragDone: (details) async {
        setState(() => _isDragHovering = false);
        if (state.busy) return;
        final paths = details.files.map((file) => file.path).toList();
        final pngPaths = paths
            .where((path) => p.extension(path).toLowerCase() == '.png')
            .toList();
        final hasUnsupported = pngPaths.length != paths.length;
        if (pngPaths.isNotEmpty) ctrl.selectDroppedFiles(pngPaths);
        if (hasUnsupported && mounted) {
          await GlassConfirmDialog.showMessage(
            context,
            title: l10n.pngDroppedFilesTitle,
            message: l10n.pngDroppedFilesMessage,
            closeLabel: l10n.commonClose,
          );
        }
      },
      child: Stack(
        children: [
          GradientScaffold(
            appBar: GlassAppBar(
              height: GlassAppBar.heightOf(context),
              title: l10n.toolOptimizePng,
              leading: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: AppColors.textHi,
                      size: 20,
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ),
            body: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16 +
                    GlassAppBar.heightOf(context) +
                    MediaQuery.of(context).padding.top,
                16,
                32,
              ),
              children: [
                Text(
                  l10n.pngIntro,
                  style: const TextStyle(color: AppColors.textLo, height: 1.45),
                ),
                const SizedBox(height: 16),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      for (final source in PngSource.values)
                        Expanded(
                          child: PngSourceCard(
                            source: source,
                            target: state.target(source),
                            selected: state.source == source,
                            onSelect: state.busy
                                ? null
                                : () => ctrl.selectSource(source),
                            onChange: state.busy
                                ? null
                                : source == PngSource.files
                                ? ctrl.pickFiles
                                : ctrl.pickFolder,
                          ),
                        ),
                    ],
                  ),
                ),
                if (state.selection != null) ...[
                  const SizedBox(height: 14),
                  GlassContainer(
                    borderRadius: 18,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                state.selection!.source == PngSource.folder
                                    ? l10n.pngFolderSelection(
                                        state.selection!.items.length,
                                      )
                                    : l10n.pngFileSelection(
                                        state.selection!.items.length,
                                      ),
                                style: const TextStyle(
                                  color: AppColors.textHi,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (!state.busy)
                              IconButton(
                                tooltip: l10n.commonClear,
                                onPressed: ctrl.clear,
                                icon: const Icon(
                                  Icons.close,
                                  color: AppColors.textLo,
                                ),
                              ),
                          ],
                        ),
                        if (state.selection!.source == PngSource.folder)
                          Material(
                            color: Colors.transparent,
                            child: SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                l10n.pngIncludeSubfolders,
                                style: const TextStyle(
                                  color: AppColors.textHi,
                                  fontSize: 14,
                                ),
                              ),
                              value: state.selection!.recursive,
                              onChanged: state.busy ? null : ctrl.setRecursive,
                              activeThumbColor: AppColors.accentB,
                            ),
                          ),
                        if (!state.selection!.saveAs)
                          ...state.selection!.items
                              .take(5)
                              .map(
                                (item) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    item.relativePath,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textLo,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                        if (state.selection!.items.length > 5)
                          Text(
                            l10n.pngMoreFiles(
                              state.selection!.items.length - 5,
                            ),
                            style: const TextStyle(
                              color: AppColors.textLo,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                _options(
                  context,
                  state.quality,
                  state.speed,
                  ctrl.setQuality,
                  ctrl.setSpeed,
                  enabled: !state.busy,
                ),
                if (state.selection != null &&
                    state.selection!.items.isEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    l10n.pngEmptyFolder,
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
                ],
                if (state.error != null) ...[
                  const SizedBox(height: 12),
                  GlassContainer(
                    tint: Colors.red,
                    opacity: .12,
                    borderRadius: 14,
                    child: Text(
                      _problemText(l10n, state.error!),
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (state.processing) ...[
                  GlassContainer(
                    borderRadius: 16,
                    child: Column(
                      children: [
                        LinearProgressIndicator(
                          value:
                              state.selection == null ||
                                  state.selection!.items.isEmpty
                              ? null
                              : state.completed / state.selection!.items.length,
                          color: AppColors.accentB,
                          backgroundColor: AppColors.glassStroke,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          state.current == null
                              ? l10n.pngProgress(
                                  state.completed,
                                  state.selection?.items.length ?? 0,
                                )
                              : l10n.pngProgressFile(
                                  state.completed,
                                  state.selection?.items.length ?? 0,
                                  state.current!.relativePath,
                                ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textLo),
                        ),
                        TextButton.icon(
                          onPressed: state.cancelling ? null : ctrl.cancel,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: Text(
                            state.cancelling
                                ? l10n.pngCancelling
                                : l10n.commonCancel,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  GestureDetector(
                    onTap: canRun ? ctrl.run : null,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: canRun ? AppGradients.primaryButton : null,
                        color: canRun ? null : AppColors.glassTint,
                        borderRadius: BorderRadius.circular(16),
                        border: canRun
                            ? null
                            : Border.all(color: AppColors.glassStroke),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.compress_rounded,
                              color: canRun ? Colors.white : AppColors.textLo,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              state.selection?.saveAs == true
                                  ? l10n.pngSaveOptimized
                                  : l10n.pngChooseOutputFolder,
                              style: TextStyle(
                                color: canRun ? Colors.white : AppColors.textLo,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_isDragHovering && !state.busy)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: AppColors.bg0.withValues(alpha: 0.6),
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: AppColors.accentB.withValues(alpha: 0.08),
                        border: Border.all(
                          color: AppColors.accentB.withValues(alpha: 0.6),
                          width: 2,
                        ),
                      ),
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.add_photo_alternate_outlined,
                            color: AppColors.accentB,
                            size: 42,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            l10n.pngDropFilesHint,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _options(
    BuildContext context,
    PngQuality quality,
    PngSpeed speed,
    ValueChanged<PngQuality> onQuality,
    ValueChanged<PngSpeed> onSpeed, {
    required bool enabled,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return GlassContainer(
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.pngVisualQuality,
            style: const TextStyle(
              color: AppColors.textHi,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            l10n.pngQualityHint,
            style: const TextStyle(color: AppColors.textLo, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              _chip(
                l10n.pngLossless,
                quality == PngQuality.lossless,
                () => onQuality(PngQuality.lossless),
                enabled,
              ),
              _chip(
                l10n.pngBalanced,
                quality == PngQuality.balanced,
                () => onQuality(PngQuality.balanced),
                enabled,
              ),
              _chip(
                l10n.pngSmallest,
                quality == PngQuality.smallest,
                () => onQuality(PngQuality.smallest),
                enabled,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            l10n.pngProcessingTime,
            style: const TextStyle(
              color: AppColors.textHi,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            l10n.pngSpeedHint,
            style: const TextStyle(color: AppColors.textLo, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              _chip(
                l10n.pngFast,
                speed == PngSpeed.fast,
                () => onSpeed(PngSpeed.fast),
                enabled,
              ),
              _chip(
                l10n.pngThorough,
                speed == PngSpeed.thorough,
                () => onSpeed(PngSpeed.thorough),
                enabled,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback tap, bool enabled) =>
      ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: enabled ? (_) => tap() : null,
        selectedColor: AppColors.accentA.withValues(alpha: .3),
        labelStyle: TextStyle(
          color: selected ? AppColors.accentB : AppColors.textHi,
        ),
        side: const BorderSide(color: AppColors.glassStroke),
      );

  String _problemText(AppLocalizations l10n, PngProblem problem) =>
      switch (problem) {
        PngProblem.animated => l10n.pngErrorAnimated,
        PngProblem.invalid => l10n.pngErrorInvalid,
        PngProblem.tooLarge => l10n.pngErrorTooLarge,
        PngProblem.access => l10n.pngErrorAccess,
      };
}
