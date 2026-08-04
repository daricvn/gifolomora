import 'package:flutter/material.dart';

import '../../../core/widgets/glass/glass_container.dart';
import '../../_shared/widgets/text_overlay_controls.dart';
import '../../../l10n/app_localizations.dart';
import '../controller/video_studio_controller.dart';

// ── Text overlay (multi-item, shared model with the Text Overlay tool) ───────
//
// Drag to position on the main preview canvas; edit the selected layer here.
// GIF stage bakes layers via textOverlayMulti (Apply / Export GIF); video
// stage bakes them into the encode via editVideo (Export Video).

class StudioTextPanel extends StatelessWidget {
  const StudioTextPanel({super.key, required this.state, required this.ctrl});
  final VideoStudioState state;
  final VideoStudioController ctrl;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 340),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!state.fontReady) ...[
              GlassContainer(
                borderRadius: 16,
                tint: Colors.orange,
                opacity: 0.08,
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.orange,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.studioNoFontWarning,
                        style: const TextStyle(color: Colors.orange, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (state.selectedText != null) ...[
              TextFormatCard(
                key: ValueKey(state.selectedTextId),
                item: state.selectedText!,
                onText: (v) => ctrl.updateSelectedText(text: v),
                onStyle: (v) => ctrl.updateSelectedText(style: v),
                onFont: (v) => ctrl.updateSelectedText(font: v),
                onFontSize: (v) => ctrl.updateSelectedText(fontSize: v),
                onFontColor: (v) => ctrl.updateSelectedText(fontColor: v),
                onStrokeColor: (v) => ctrl.updateSelectedText(strokeColor: v),
                onStrokeWidth: (v) => ctrl.updateSelectedText(strokeWidth: v),
              ),
              const SizedBox(height: 12),
            ],
            TextLayersPanel(
              items: state.textItems,
              selectedId: state.selectedTextId,
              canAdd: state.canAddText,
              onAdd: ctrl.addText,
              onSelect: ctrl.selectText,
              onDelete: ctrl.removeText,
            ),
          ],
        ),
      ),
    );
  }
}
