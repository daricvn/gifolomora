import 'package:flutter/material.dart';

import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';
import '../view/export_format_screen.dart';
import '../view/studio_format.dart';
import 'studio_buttons.dart';

// ── Action bar ───────────────────────────────────────────────────────────────

/// Bottom row of the control dock: undo/redo, apply, and export actions —
/// GIF stage adds "back to video"; video stage routes export through the
/// format picker.
class ActionBar extends StatelessWidget {
  const ActionBar({
    super.key,
    required this.state,
    required this.ctrl,
    required this.toast,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final void Function(String) toast;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (state.isGif) {
      final inputIsGif =
          state.inputFile?.path.toLowerCase().endsWith('.gif') == true;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (!inputIsGif) ...[
            StudioSecondaryButton(
              icon: Icons.arrow_back_rounded,
              label: l10n.studioBackToVideoButton,
              onTap: () async {
                final ok = await GlassConfirmDialog.show(
                  context,
                  title: l10n.studioDiscardGifTitle,
                  message: l10n.studioDiscardGifMessage,
                  confirmLabel: l10n.studioDiscardButton,
                  isDestructive: true,
                );
                if (ok == true) ctrl.discardGif();
              },
            ),
          ],
          StudioIconButton(
            icon: Icons.undo_rounded,
            tooltip: l10n.studioUndoTooltip,
            enabled: ctrl.canUndo,
            onTap: () {
              if (!ctrl.undo()) toast(l10n.studioNothingToUndo);
            },
          ),
          StudioIconButton(
            icon: Icons.redo_rounded,
            tooltip: l10n.studioRedoTooltip,
            enabled: ctrl.canRedo,
            onTap: () {
              if (!ctrl.redo()) toast(l10n.studioNothingToRedo);
            },
          ),
          StudioSecondaryButton(
            icon: Icons.auto_fix_high_rounded,
            horizontalPadding: 54,
            label: l10n.studioApplyButton,
            enabled: state.hasPendingApply,
            onTap: () async {
              final ok = await ctrl.applyEdits();
              if (ok) toast(l10n.studioAppliedToPreview);
            },
          ),
          StudioPrimaryButton(
            icon: Icons.save_alt_rounded,
            label: l10n.studioExportButton,
            tooltip: l10n.commonExportGif,
            onTap: () async {
              bool ok;
              try {
                ok = await ctrl.exportGif();
              } catch (_) {
                toast(l10n.studioExportFailed);
                return;
              }
              if (!ok && ctrl.canRetryExport) return;
              toast(ok ? l10n.studioGifSaved : l10n.commonExportCancelled);
            },
          ),
        ],
      );
    }
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        StudioSecondaryButton(
          icon: Icons.auto_fix_high_rounded,
          horizontalPadding: 54,
          label: l10n.studioApplyButton,
          enabled: state.hasPendingApply,
          onTap: () async {
            final ok = await ctrl.applyVideoEdits();
            if (ok) toast(l10n.studioAppliedToPreview);
          },
        ),
        StudioPrimaryButton(
          icon: Icons.save_alt_rounded,
          label: l10n.studioExportButton,
          tooltip: l10n.studioExportVideoTooltip,
          onTap: () async {
            // Untouched video (no edits applied, none pending) → offer the
            // save-as-is card with the source's own extension.
            final originalExt = state.originalExportExt;
            final format = await Navigator.of(context).push<ExportVideoFormat>(
              formatPageRoute(
                ExportFormatScreen(
                  initial: ctrl.lastExportFormat,
                  originalExt: originalExt,
                ),
              ),
            );
            if (format == null) return;
            await ctrl.setLastExportFormat(format);
            bool ok;
            try {
              ok = await ctrl.exportVideo(format: format);
            } catch (_) {
              toast(l10n.studioExportFailed);
              return;
            }
            if (!ok && ctrl.canRetryExport) return;
            toast(
              ok
                  ? (format == ExportVideoFormat.webm
                        ? l10n.studioWebmSaved
                        : l10n.studioVideoSaved)
                  : l10n.commonExportCancelled,
            );
          },
        ),
      ],
    );
  }
}
