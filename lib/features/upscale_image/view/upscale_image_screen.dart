import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/glass/glass_button.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';
import '../../optimize_png/widgets/png_source_card.dart';
import '../controller/upscale_image_controller.dart';
import '../model/upscale_models.dart';
import 'upscale_preview.dart';
import 'upscale_results.dart';

class UpscaleImageScreen extends ConsumerStatefulWidget {
  const UpscaleImageScreen({super.key});

  @override
  ConsumerState<UpscaleImageScreen> createState() => _UpscaleImageScreenState();
}

class _UpscaleImageScreenState extends ConsumerState<UpscaleImageScreen> {
  bool _isDragHovering = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final state = ref.watch(upscaleImageControllerProvider);
    final ctrl = ref.read(upscaleImageControllerProvider.notifier);
    final selection = state.selection;
    final encoderAvailability = ref.watch(upscaleEncoderAvailabilityProvider);
    final encoders = encoderAvailability.valueOrNull;
    final selectedEncoderUnavailable =
        encoders?[state.options.outputFormat] == false ||
        (encoderAvailability.hasError &&
            state.options.outputFormat != UpscaleOutputFormat.original);
    ref.listen(upscaleImageControllerProvider, (_, next) {
      if (_isDragHovering && (next.busy || next.preview != null)) {
        setState(() => _isDragHovering = false);
      }
    });
    ref.listen(upscaleImageControllerProvider.select((s) => s.report), (
      _,
      report,
    ) {
      if (report != null && ModalRoute.of(context)?.isCurrent == true) {
        showDialog<void>(
          context: context,
          builder: (_) => UpscaleResults(report),
        );
      }
    });
    return PopScope<Object?>(
      canPop: state.preview == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && state.preview != null) ctrl.discardPreview();
      },
      child: DropTarget(
        enable: !state.busy && state.preview == null,
        onDragEntered: (_) => setState(() => _isDragHovering = true),
        onDragExited: (_) => setState(() => _isDragHovering = false),
        onDragDone: (details) async {
          setState(() => _isDragHovering = false);
          if (!state.busy && state.preview == null) {
            final unsupported = ctrl.drop(
              details.files.map((file) => file.path).toList(),
            );
            if (unsupported && context.mounted) {
              await GlassConfirmDialog.showMessage(
                context,
                title: l.pngDroppedFilesTitle,
                message: l.upscaleDroppedFilesMessage,
                closeLabel: l.commonClose,
              );
            }
          }
        },
        child: Stack(
          children: [
            GradientScaffold(
              appBar: GlassAppBar(
                height: GlassAppBar.heightOf(context),
                title: l.toolUpscaleImage,
                centerTitle: true,
                leading: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: state.preview == null
                      ? const BackButton()
                      : IconButton(
                          tooltip: l.upscaleDiscard,
                          onPressed: state.busy ? null : ctrl.discardPreview,
                          icon: const Icon(Icons.arrow_back),
                        ),
                ),
              ),
              body: state.preview != null
                  ? _PreviewReview(
                      state,
                      state.preview!,
                      ctrl,
                      encoders,
                      encoderAvailability.hasError,
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        16 +
                            GlassAppBar.heightOf(context) +
                            MediaQuery.paddingOf(context).top,
                        16,
                        32,
                      ),
                      children: [
                        Text(l.upscaleIntro, style: _hint),
                        const SizedBox(height: 14),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [
                              for (final source in ImageSource.values)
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
                                        : source == ImageSource.files
                                        ? ctrl.pickFiles
                                        : ctrl.pickFolder,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (selection != null) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l.pngFileSelection(selection.items.length),
                                  style: _heading,
                                ),
                              ),
                              IconButton(
                                onPressed: state.busy ? null : ctrl.clear,
                                tooltip: l.commonClear,
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                          if (selection.source == ImageSource.folder)
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: Text(l.pngIncludeSubfolders),
                              value: selection.recursive,
                              onChanged: state.busy ? null : ctrl.setRecursive,
                            ),
                          if (selection.items.isEmpty)
                            Text(
                              l.upscaleEmpty,
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                          if (!selection.saveAs) ...[
                            for (final item in selection.items.take(5))
                              Text(
                                item.relativePath,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _hint,
                              ),
                            if (selection.items.length > 5)
                              Text(
                                l.pngMoreFiles(selection.items.length - 5),
                                style: _hint,
                              ),
                          ],
                        ],
                        const SizedBox(height: 16),
                        _Options(
                          state,
                          ctrl,
                          ref.watch(upscaleModelsEnabledProvider),
                          encoders,
                          encoderAvailability.hasError,
                        ),
                        const SizedBox(height: 16),
                        if (state.error case final error?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              problemText(l, error),
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                              ),
                            ),
                          ),
                        if (state.busy && state.current == null) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: LinearProgressIndicator(
                              minHeight: 5,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ],
                        if (state.current case final item?) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: LinearProgressIndicator(
                              value: state.completed / selection!.items.length,
                              minHeight: 5,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          Text(
                            l.pngProgressFile(
                              state.completed,
                              item.relativePath,
                              selection.items.length,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          TextButton.icon(
                            onPressed: state.cancelling ? null : ctrl.cancel,
                            icon: const Icon(Icons.stop_circle_outlined),
                            label: Text(
                              state.cancelling
                                  ? l.pngCancelling
                                  : l.commonCancel,
                            ),
                          ),
                        ] else
                          LayoutBuilder(
                            builder: (context, constraints) => IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (selection?.items.length != 1) ...[
                                    Expanded(
                                      child: _UpscaleActionButton(
                                        key: const ValueKey('upscale-action'),
                                        primary: true,
                                        label: state.enhance
                                            ? l.upscaleEnhance
                                            : l.upscaleAction,
                                        icon: state.enhance
                                            ? Icons.tune
                                            : Icons.zoom_out_map,
                                        onPressed:
                                            !state.canRun ||
                                                selectedEncoderUnavailable
                                            ? null
                                            : () => ctrl.run(
                                                confirmFallback: (output) async {
                                                  if (!context.mounted ||
                                                      ModalRoute.of(
                                                            context,
                                                          )?.isCurrent !=
                                                          true) {
                                                    return false;
                                                  }
                                                  return await GlassConfirmDialog.show(
                                                        context,
                                                        title:
                                                            '${l.upscaleSaveAs} · ${output.extension!.toUpperCase()}',
                                                        message: fallbackText(
                                                          l,
                                                          output.fallback!,
                                                        ),
                                                        confirmLabel:
                                                            l.upscaleSaveAs,
                                                      ) ??
                                                      false;
                                                },
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                  ],
                                  Flexible(
                                    flex: selection?.items.length == 1 ? 1 : 0,
                                    fit: selection?.items.length == 1
                                        ? FlexFit.tight
                                        : FlexFit.loose,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: selection?.items.length == 1
                                            ? constraints.maxWidth
                                            : constraints.maxWidth * 0.55,
                                      ),
                                      child: IntrinsicWidth(
                                        child: _UpscaleActionButton(
                                          key: const ValueKey(
                                            'upscale-preview-action',
                                          ),
                                          onPressed:
                                              !state.canPreview ||
                                                  selectedEncoderUnavailable
                                              ? null
                                              : () => _choosePreviewItem(
                                                  context,
                                                  state,
                                                  ctrl,
                                                  l,
                                                ),
                                          icon: Icons.compare,
                                          label: l.upscalePreview,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_isDragHovering && !state.busy && state.preview == null)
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
                              l.upscaleDropFilesHint,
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
      ),
    );
  }
}

const _heading = TextStyle(
  color: AppColors.textHi,
  fontWeight: FontWeight.w700,
);
const _hint = TextStyle(color: AppColors.textLo, fontSize: 13, height: 1.45);

class _UpscaleActionButton extends StatelessWidget {
  const _UpscaleActionButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          decoration: BoxDecoration(
            gradient: primary && enabled ? AppGradients.primaryButton : null,
            color: primary && enabled ? null : AppColors.glassTint,
            borderRadius: BorderRadius.circular(16),
            border: primary && enabled
                ? null
                : Border.all(
                    color: AppColors.glassStroke,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    color: enabled ? Colors.white : AppColors.textLo,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: enabled ? Colors.white : AppColors.textLo,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Options extends StatelessWidget {
  const _Options(
    this.state,
    this.ctrl,
    this.models,
    this.encoders,
    this.probeError,
  );
  final UpscaleState state;
  final UpscaleImageController ctrl;
  final bool models;
  final Map<UpscaleOutputFormat, bool>? encoders;
  final bool probeError;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final options = state.options;
    final size = options.size;
    const example = ImageSize(800, 400);
    final plan = size.valid ? resolveUpscale(example, size) : null;
    final methods = [
      if (state.enhance)
        UpscaleMethod.sharpen
      else ...[
        UpscaleMethod.bicubic,
        UpscaleMethod.lanczos,
        UpscaleMethod.spline,
      ],
      if (models) UpscaleMethod.model,
    ];

    Widget chip(String label, bool selected, VoidCallback select) => ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: state.busy ? null : (_) => select(),
      selectedColor: AppColors.accentA.withValues(alpha: .3),
      labelStyle: TextStyle(
        color: selected ? AppColors.accentB : AppColors.textHi,
      ),
      side: const BorderSide(color: AppColors.glassStroke),
    );

    Widget bound(bool width) {
      final custom = state.custom;
      final value = width ? custom.maxWidth : custom.maxHeight;
      return Expanded(
        child: TextFormField(
          key: ValueKey(width ? 'maxWidth' : 'maxHeight'),
          initialValue: value == 0 ? '' : '$value',
          enabled: !state.busy,
          decoration: InputDecoration(
            labelText: width ? l.webmMaxWidth : l.upscaleMaxHeight,
          ),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (text) {
            final number = int.tryParse(text) ?? 0;
            ctrl.configure(
              size: width
                  ? FitWithin(number, custom.maxHeight)
                  : FitWithin(custom.maxWidth, number),
            );
          },
        ),
      );
    }

    return GlassContainer(
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.recordOutputSize, style: _heading),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              chip(l.upscaleKeep, state.enhance, () => ctrl.setEnhance(true)),
              chip(
                l.upscaleEnlarge,
                !state.enhance,
                () => ctrl.setEnhance(false),
              ),
            ],
          ),
          if (!state.enhance) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final factor in [2, 3, 4])
                  chip(
                    '$factor×',
                    size is Multiply && size.factor == factor,
                    () => ctrl.configure(size: Multiply(factor)),
                  ),
                chip(
                  l.upscaleFit,
                  size is FitWithin,
                  () => ctrl.configure(size: state.custom),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (size is FitWithin)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(spacing: 12, children: [bound(true), bound(false)]),
              ),
            Text(l.upscaleLimit(maxUpscaledLongestEdge), style: _hint),
            Text(l.upscaleSkipHint, style: _hint),
          ],
          const SizedBox(height: 6),
          if (plan == null)
            Text(
              l.upscaleBounds(maxUpscaledLongestEdge),
              style: const TextStyle(color: Colors.orangeAccent),
            )
          else
            Text(
              '${l.upscaleExample}  $example → ${plan.skipped ? l.upscaleSkipped : plan.target}',
              style: const TextStyle(color: AppColors.accentB),
            ),
          const Divider(height: 26, color: AppColors.glassStroke),
          Text(l.upscaleMethod, style: _heading),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final method in methods)
                chip(
                  methodLabel(l, method),
                  options.method == method,
                  () => ctrl.configure(method: method),
                ),
            ],
          ),
          if (options.method == UpscaleMethod.model && models) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<UpscaleModel>(
              key: ValueKey(state.enhance),
              initialValue: options.model,
              isExpanded: true,
              decoration: InputDecoration(labelText: l.upscaleModel),
              items: [
                for (final model in UpscaleModel.values)
                  DropdownMenuItem(
                    value: model,
                    child: Text(modelLabel(model)),
                  ),
              ],
              onChanged: state.busy
                  ? null
                  : (model) => ctrl.configure(model: model),
            ),
            const SizedBox(height: 8),
            Text(
              options.model == UpscaleModel.photoM
                  ? l.upscaleModelPhotoHint
                  : l.upscaleModelIllustrationHint,
              style: _hint,
            ),
            Text(l.upscaleModelHint, style: _hint),
          ],
          if (options.method == UpscaleMethod.sharpen) ...[
            const SizedBox(height: 8),
            Text(l.upscaleSharpenHint, style: _hint),
          ],
          Material(
            type: MaterialType.transparency,
            child: _QualityControls(
              options: options,
              enabled: !state.busy,
              onChanged: ctrl.configureOptions,
              supportedEncoders: encoders,
              probeError: probeError,
            ),
          ),
          if (state.selection?.items.any(
                (item) => RegExp(
                  r'\.jpe?g$',
                  caseSensitive: false,
                ).hasMatch(item.name),
              ) ==
              true)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(l.upscaleJpeg, style: _hint),
            ),
        ],
      ),
    );
  }
}

class _QualityControls extends StatelessWidget {
  const _QualityControls({
    super.key,
    required this.options,
    required this.enabled,
    required this.onChanged,
    this.onRefresh,
    this.supportedEncoders,
    this.probeError = false,
  });

  final UpscaleOptions options;
  final bool enabled;
  final ValueChanged<UpscaleOptions> onChanged;
  final VoidCallback? onRefresh;
  final Map<UpscaleOutputFormat, bool>? supportedEncoders;
  final bool probeError;

  void _change(UpscaleOptions value) {
    onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final standaloneSharpen = options.method == UpscaleMethod.sharpen;
    const outline = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      side: BorderSide(color: AppColors.glassStroke),
    );

    Widget section({
      required Key key,
      required String title,
      required List<Widget> children,
      bool initiallyExpanded = false,
    }) => ExpansionTile(
      key: key,
      title: Text(title, style: _heading),
      initiallyExpanded: initiallyExpanded,
      tilePadding: const EdgeInsets.symmetric(horizontal: 14),
      childrenPadding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
      collapsedShape: outline,
      shape: outline.copyWith(
        side: BorderSide(color: AppColors.accentB.withValues(alpha: .5)),
      ),
      collapsedBackgroundColor: AppColors.glassTint,
      backgroundColor: AppColors.glassTint,
      collapsedIconColor: AppColors.textLo,
      iconColor: AppColors.accentB,
      children: children,
    );

    final selectedFormatAvailable =
        supportedEncoders?[options.outputFormat] != false &&
        (!probeError || options.outputFormat == UpscaleOutputFormat.original);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (options.method == UpscaleMethod.model) ...[
          const SizedBox(height: 8),
          Text(l.upscaleStrength, style: _heading),
          Slider(
            value: options.modelStrength / 100,
            divisions: 100,
            label: '${options.modelStrength}%',
            onChanged: enabled
                ? (value) => _change(
                    options.copyWith(modelStrength: (value * 100).round()),
                  )
                : null,
            onChangeEnd: (_) => onRefresh?.call(),
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0%', style: _hint),
              Text('25%', style: _hint),
              Text('50%', style: _hint),
              Text('75%', style: _hint),
              Text('100%', style: _hint),
            ],
          ),
          Text(l.upscaleStrengthHint, style: _hint),
        ],
        const SizedBox(height: 16),
        section(
          key: const PageStorageKey('upscale-fine-adjustments'),
          title: l.upscaleFineAdjustments,
          initiallyExpanded: standaloneSharpen,
          children: [
            if (!standaloneSharpen)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(l.upscaleFinishingSharpen),
                value: options.sharpen,
                onChanged: enabled
                    ? (value) {
                        _change(options.copyWith(sharpen: value));
                        onRefresh?.call();
                      }
                    : null,
              ),
            if (standaloneSharpen || options.sharpen) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(l.upscaleSharpenAmount, style: _heading),
              ),
              Slider(
                value: options.sharpenAmount,
                min: 0,
                max: 1,
                divisions: 10,
                label: options.sharpenAmount.toStringAsFixed(1),
                onChanged: enabled
                    ? (value) => _change(
                        options.copyWith(
                          sharpenAmount: (value * 10).round() / 10,
                        ),
                      )
                    : null,
                onChangeEnd: (_) => onRefresh?.call(),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        section(
          key: const PageStorageKey('upscale-output-settings'),
          title: l.upscaleOutputSettings,
          children: [
            DropdownButtonFormField<UpscaleOutputFormat>(
              initialValue: options.outputFormat,
              isExpanded: true,
              decoration: InputDecoration(labelText: l.upscaleOutputFormat),
              items: [
                DropdownMenuItem(
                  value: UpscaleOutputFormat.original,
                  child: Text(l.upscaleFormatOriginal),
                ),
                DropdownMenuItem(
                  value: UpscaleOutputFormat.png,
                  enabled:
                      !probeError &&
                      supportedEncoders?[UpscaleOutputFormat.png] != false,
                  child: Text(l.upscaleFormatPng),
                ),
                DropdownMenuItem(
                  value: UpscaleOutputFormat.jpeg,
                  enabled:
                      !probeError &&
                      supportedEncoders?[UpscaleOutputFormat.jpeg] != false,
                  child: Text(l.upscaleFormatJpeg),
                ),
                DropdownMenuItem(
                  value: UpscaleOutputFormat.webp,
                  enabled:
                      !probeError &&
                      supportedEncoders?[UpscaleOutputFormat.webp] != false,
                  child: Text(l.upscaleFormatWebp),
                ),
              ],
              onChanged: enabled
                  ? (format) {
                      if (format == null) return;
                      _change(options.copyWith(outputFormat: format));
                      onRefresh?.call();
                    }
                  : null,
            ),
            if (probeError)
              Text(
                l.upscaleProbeError,
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            if (!selectedFormatAvailable)
              Text(
                l.upscaleEncoderUnavailable,
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            if (options.outputFormat == UpscaleOutputFormat.jpeg) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(l.upscaleJpegQuality, style: _heading),
              ),
              Slider(
                value: (options.jpegQuality - 70) / 30,
                divisions: 6,
                label: '${options.jpegQuality}%',
                onChanged: enabled && selectedFormatAvailable
                    ? (value) => _change(
                        options.copyWith(
                          jpegQuality: 70 + (value * 30 / 5).round() * 5,
                        ),
                      )
                    : null,
                onChangeEnd: (_) => onRefresh?.call(),
              ),
              Text(l.upscaleJpegQualityHint, style: _hint),
              Text(l.upscaleJpeg444, style: _hint),
              Text(l.upscaleJpeg100Hint, style: _hint),
            ],
            if (options.outputFormat == UpscaleOutputFormat.webp) ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(l.upscaleWebpLossless),
                value: options.webpLossless,
                onChanged: enabled && selectedFormatAvailable
                    ? (value) {
                        _change(options.copyWith(webpLossless: value));
                        onRefresh?.call();
                      }
                    : null,
              ),
              if (!options.webpLossless) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(l.upscaleWebpQuality, style: _heading),
                ),
                Slider(
                  value: options.webpQuality / 100,
                  divisions: 100,
                  label: '${options.webpQuality}%',
                  onChanged: enabled && selectedFormatAvailable
                      ? (value) => _change(
                          options.copyWith(webpQuality: (value * 100).round()),
                        )
                      : null,
                  onChangeEnd: (_) => onRefresh?.call(),
                ),
              ],
            ],
          ],
        ),
      ],
    );
  }
}

Future<void> _choosePreviewItem(
  BuildContext context,
  UpscaleState state,
  UpscaleImageController ctrl,
  AppLocalizations l,
) async {
  final items = state.selection?.items;
  if (items == null || items.isEmpty) return;
  var index = 0;
  if (items.length > 1) {
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: Text(l.upscaleSelectPreviewItem, style: _heading),
            ),
            for (var i = 0; i < items.length; i++)
              ListTile(
                title: Text(items[i].relativePath),
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !context.mounted) return;
    index = chosen;
  }
  await ctrl.beginPreview(itemIndex: index);
}

class _PreviewReview extends StatelessWidget {
  const _PreviewReview(
    this.state,
    this.preview,
    this.ctrl,
    this.encoders,
    this.probeError,
  );
  final UpscaleState state;
  final UpscalePreviewState preview;
  final UpscaleImageController ctrl;
  final Map<UpscaleOutputFormat, bool>? encoders;
  final bool probeError;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final candidate = preview.candidate;
    final height = (MediaQuery.sizeOf(context).height * .42)
        .clamp(220.0, 420.0)
        .toDouble();
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16 + GlassAppBar.heightOf(context) + MediaQuery.paddingOf(context).top,
        16,
        32,
      ),
      children: [
        Text(
          preview.item.relativePath,
          style: _heading,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeFocus(
                  excluding: preview.refreshing,
                  child: ExcludeSemantics(
                    excluding: preview.refreshing,
                    child: IgnorePointer(
                      ignoring: preview.refreshing,
                      child: UpscaleComparison(
                        originalPath: preview.prepared.sourcePath,
                        resultPath:
                            candidate?.path ?? preview.prepared.sourcePath,
                        resultSize:
                            candidate?.dimensions ??
                            preview.prepared.targetSize,
                        beforeLabel: l.upscaleBefore,
                        afterLabel: l.upscaleAfter,
                        compareLabel: l.upscalePreview,
                        fitLabel: l.upscalePreviewFit,
                        actualPixelsLabel: l.upscalePreview100,
                      ),
                    ),
                  ),
                ),
                if (preview.refreshing)
                  ColoredBox(
                    color: Colors.black54,
                    child: Center(
                      child: Semantics(
                        liveRegion: true,
                        label: l.upscalePreviewRefreshing,
                        child: const CircularProgressIndicator(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (candidate != null) ...[
          Text(l.upscaleActualOutput, style: _heading),
          Text(
            l.upscaleOutputDetails(
              candidate.dimensions.width,
              candidate.dimensions.height,
              candidate.extension.toUpperCase(),
              candidate.outputBytes,
            ),
          ),
          if (candidate.fallback case final fallback?)
            Text(
              fallbackText(l, fallback),
              style: const TextStyle(color: Colors.orangeAccent),
            ),
          if (preview.prepared.reducedDepth)
            Text(
              l.upscaleDepth,
              style: const TextStyle(color: Colors.orangeAccent),
            ),
        ],
        if (preview.error case final error?)
          Text(
            problemText(l, error),
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        if (preview.stale)
          Text(
            preview.refreshing
                ? l.upscalePreviewRefreshing
                : l.upscalePreviewStale,
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        _QualityControls(
          key: const ValueKey('preview-quality-controls'),
          options: preview.draft,
          enabled: !state.busy,
          onChanged: ctrl.setPreviewDraft,
          onRefresh: ctrl.refreshPreview,
          supportedEncoders: encoders,
          probeError: probeError,
        ),
        const SizedBox(height: 16),
        if (preview.stale && !preview.refreshing) ...[
          Align(
            alignment: Alignment.centerRight,
            child: GlassButton(
              onPressed: state.busy ? null : ctrl.refreshPreview,
              label: l.commonRetry,
              icon: Icons.refresh,
            ),
          ),
          const SizedBox(height: 12),
        ],
        LayoutBuilder(
          builder: (context, constraints) => IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.55,
                  ),
                  child: IntrinsicWidth(
                    child: _UpscaleActionButton(
                      key: const ValueKey('upscale-preview-discard'),
                      onPressed: state.busy ? null : ctrl.discardPreview,
                      label: l.upscaleDiscard,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: state.selection?.saveAs == true
                      ? _UpscaleActionButton(
                          key: const ValueKey('upscale-preview-save'),
                          primary: true,
                          onPressed:
                              state.busy ||
                                  preview.stale ||
                                  encoders?[preview.draft.outputFormat] ==
                                      false ||
                                  (probeError &&
                                      preview.draft.outputFormat !=
                                          UpscaleOutputFormat.original)
                              ? null
                              : () => ctrl.savePreview(
                                  confirmFallback: (candidate) async {
                                    if (!context.mounted ||
                                        ModalRoute.of(context)?.isCurrent !=
                                            true ||
                                        candidate.fallback == null) {
                                      return false;
                                    }
                                    return await GlassConfirmDialog.show(
                                          context,
                                          title:
                                              '${l.upscaleSaveAs} · ${candidate.extension.toUpperCase()}',
                                          message: fallbackText(
                                            l,
                                            candidate.fallback!,
                                          ),
                                          confirmLabel: l.upscaleSaveAs,
                                        ) ??
                                        false;
                                  },
                                ),
                          icon: Icons.save_alt,
                          label: l.upscaleSavePreview,
                        )
                      : _UpscaleActionButton(
                          key: const ValueKey('upscale-preview-apply'),
                          primary: true,
                          onPressed:
                              state.busy ||
                                  preview.stale ||
                                  encoders?[preview.draft.outputFormat] ==
                                      false ||
                                  (probeError &&
                                      preview.draft.outputFormat !=
                                          UpscaleOutputFormat.original)
                              ? null
                              : ctrl.applyPreviewToBatch,
                          icon: Icons.check,
                          label: l.upscaleApply,
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
