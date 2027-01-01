import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../_shared/widgets/file_drop_zone.dart';
import '../../_shared/widgets/video_preview.dart';
import '../../../l10n/app_localizations.dart';
import '../widgets/control_dock.dart';
import '../widgets/preview_pane.dart';
import '../widgets/stage_banner.dart';
import '../widgets/studio_toast.dart';
import '../controller/video_studio_controller.dart';

const _kVideoExtensions = ['mp4', 'mov', 'mkv', 'avi', 'webm'];
const _kAllExtensions = [..._kVideoExtensions, 'gif'];

class VideoStudioScreen extends ConsumerStatefulWidget {
  const VideoStudioScreen({super.key, this.initialFile});

  final File? initialFile;

  @override
  ConsumerState<VideoStudioScreen> createState() => _VideoStudioScreenState();
}

class _VideoStudioScreenState extends ConsumerState<VideoStudioScreen> {
  // ValueNotifier (not setState) so a playback tick repaints only the
  // small widgets below that read it, not the whole screen tree.
  final ValueNotifier<int> _positionMs = ValueNotifier(0);
  // Set by VideoControlsOverlay so the persistent bottom-left duration chip
  // can hide while the hover chrome (which has its own time readout) is up.
  final ValueNotifier<bool> _controlsVisible = ValueNotifier(false);
  bool _picking = false;
  late final VideoPreviewController _previewCtrl;
  // True from mount until setInput(initialFile) resolves. The provider is
  // keep-alive, so without this gate the first frame mounts the preview on
  // the PREVIOUS session's file — its Player.open(play:true) then races the
  // dispose triggered by setInput's probing state, leaving an orphaned
  // native player playing audio in the background.
  bool _awaitingInitialFile = false;
  bool _isDragHovering = false;

  // Measured height of the glass control dock. The preview pane extends under
  // the dock (bottom edge shows through the blur), so Fit mode subtracts this
  // to keep the whole frame visible above it.
  final ValueNotifier<double> _dockHeight = ValueNotifier(0);
  final ValueNotifier<double?> _previewZoom = ValueNotifier(null);

  bool get _isProcessing =>
      ref.read(videoStudioControllerProvider).valueOrNull?.isProcessing == true;

  Future<void> _handleDrop(
    DropDoneDetails details,
    VideoStudioController ctrl,
    void Function(String) toast,
  ) async {
    if (details.files.isEmpty) return;
    final file = details.files.first;
    final ext = file.path.split('.').last.toLowerCase();
    if (!_kAllExtensions.contains(ext)) {
      toast(AppLocalizations.of(context)!.homeDropUnsupported(ext));
      return;
    }
    await ctrl.setInput(File(file.path));
  }

  Future<void> _pickFile(VideoStudioController ctrl) async {
    if (_picking || _isProcessing) return;
    setState(() => _picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: _kAllExtensions,
      );
      final path = result?.files.single.path;
      if (path != null && mounted && !_isProcessing) {
        await ctrl.setInput(File(path));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _previewCtrl = VideoPreviewController();
    if (widget.initialFile != null) {
      _awaitingInitialFile = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        // Awaited fully (not fire-and-forget): setInput's first step now
        // awaits the controller's own initial build (see setInput's doc) so
        // its probing state no longer lands synchronously. Clearing the gate
        // any earlier would show whatever stale state the keep-alive
        // provider already held for one frame.
        await ref
            .read(videoStudioControllerProvider.notifier)
            .setInput(widget.initialFile!);
        if (mounted) setState(() => _awaitingInitialFile = false);
      });
    }
  }

  @override
  void dispose() {
    _previewCtrl.dispose();
    _positionMs.dispose();
    _controlsVisible.dispose();
    _dockHeight.dispose();
    _previewZoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state =
        ref.watch(videoStudioControllerProvider).valueOrNull ??
        const VideoStudioState();
    final ctrl = ref.read(videoStudioControllerProvider.notifier);
    final topInset = MediaQuery.of(context).padding.top;

    void toast(String msg) {
      if (!context.mounted) return;
      StudioToast.show(context, msg);
    }

    return PopScope(
      canPop: !state.isProcessing,
      child: DropTarget(
        onDragEntered: (_) {
          if (!_isProcessing) setState(() => _isDragHovering = true);
        },
        onDragExited: (_) => setState(() => _isDragHovering = false),
        onDragDone: (details) {
          setState(() => _isDragHovering = false);
          if (!_isProcessing) _handleDrop(details, ctrl, toast);
        },
        child: _buildScaffold(context, state, ctrl, toast, topInset),
      ),
    );
  }

  Widget _buildScaffold(
    BuildContext context,
    VideoStudioState state,
    VideoStudioController ctrl,
    void Function(String) toast,
    double topInset,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return GradientScaffold(
      appBar: GlassAppBar(
        height: GlassAppBar.heightOf(context),
        title: l10n.toolVideoStudioLabel,
        windowControlsEnabled: !state.isProcessing,
        leading: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              iconSize: 20,
              color: AppColors.textHi,
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
              onPressed: state.isProcessing
                  ? null
                  : () => context.canPop() ? context.pop() : context.go('/'),
            ),
          ),
        ),
        actions: [
          if (state.hasInput)
            IconButton(
              tooltip: l10n.studioStartOverLabel,
              color: AppColors.textLo,
              iconSize: 22,
              icon: const Icon(Icons.restart_alt_rounded),
              onPressed: state.isProcessing
                  ? null
                  : () async {
                      final ok = await GlassConfirmDialog.show(
                        context,
                        title: l10n.studioStartOverDialogTitle,
                        message: l10n.studioStartOverDialogMessage,
                        confirmLabel: l10n.studioStartOverLabel,
                        isDestructive: true,
                      );
                      if (ok == true) ctrl.clear();
                    },
            ),
        ],
      ),
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: topInset + GlassAppBar.heightOf(context),
            ),
            child: _buildBody(context, state, ctrl, toast),
          ),
          if (_isDragHovering && !state.isProcessing)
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
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.file_download_rounded,
                              color: AppColors.accentB,
                              size: 64,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n.homeDropVideoOrGif,
                              style: const TextStyle(
                                color: AppColors.textHi,
                                fontSize: 22,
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
            ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    VideoStudioState state,
    VideoStudioController ctrl,
    void Function(String) toast,
  ) {
    final l10n = AppLocalizations.of(context)!;
    if (state.isProbing || _awaitingInitialFile) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AppColors.accentB),
            const SizedBox(height: 12),
            Text(
              l10n.commonReadingFile,
              style: const TextStyle(color: AppColors.textLo, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (!state.hasInput) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: FileDropZone(
            hint: l10n.studioTapToSelectVideoOrGif,
            icon: Icons.perm_media_rounded,
            allowedExtensions: _kAllExtensions,
            onFilesSelected: (files) {
              if (files.isNotEmpty) ctrl.setInput(files.first);
            },
          ),
        ),
      );
    }

    return Column(
      children: [
        StageBanner(
          state: state,
          onChangeVideo: state.isProcessing || _picking
              ? null
              : () => _pickFile(ctrl),
        ),
        Expanded(
          child: Stack(
            // Opening a file starts a fresh preview and dock measurement.
            key: ObjectKey(state.originalFile ?? state.inputFile),
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: PreviewPane(
                    state: state,
                    ctrl: ctrl,
                    dockHeight: _dockHeight,
                    previewZoom: _previewZoom,
                    positionMs: _positionMs,
                    controlsVisible: _controlsVisible,
                    previewCtrl: _previewCtrl,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: SizeReporter(
                  onSize: (s) {
                    if (mounted) _dockHeight.value = s.height;
                  },
                  child: ControlDock(
                    state: state,
                    ctrl: ctrl,
                    previewZoom: _previewZoom,
                    toast: toast,
                    positionMs: _positionMs,
                    onSeekPreview: (ms) {
                      _previewCtrl.seekTo(ms);
                      _positionMs.value = ms;
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
