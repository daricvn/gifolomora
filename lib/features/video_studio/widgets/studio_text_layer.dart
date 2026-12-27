import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/font_registry.dart';
import '../../_shared/widgets/text_overlay_controls.dart';
import '../../_shared/widgets/video_preview.dart'
    show fittedVideoMediaRect, videoPreviewCropInset;
import '../../text_overlay/model/text_item.dart';
import '../controller/video_studio_controller.dart';
import '../view/studio_format.dart';

// Draggable text overlay rendered on the main preview canvas. Positions are
// normalized to the upright source and laid out against the fitted frame.
class StudioTextLayer extends StatelessWidget {
  const StudioTextLayer({
    super.key,
    required this.state,
    required this.ctrl,
    required this.renderW,
    required this.renderH,
    required this.srcW,
    required this.srcH,
    required this.cropInset,
    this.interactive = true,
  });
  final VideoStudioState state;
  final VideoStudioController ctrl;
  final double renderW;
  final double renderH;
  final int srcW;
  final int srcH;
  final bool cropInset;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final mediaRect = fittedVideoMediaRect(
      Size(renderW, renderH),
      srcW,
      srcH,
      inset: cropInset ? videoPreviewCropInset : 0,
    );
    final scale = srcW > 0 ? mediaRect.width / srcW : 1.0;
    final layer = Stack(
      children: [
        if (interactive)
          // tap empty → deselect
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => ctrl.selectText(null),
            ),
          ),
        for (final item in state.textItems)
          _StudioDraggableText(
            item: item,
            selected: interactive && item.id == state.selectedTextId,
            scale: scale,
            renderW: mediaRect.width,
            renderH: mediaRect.height,
            fontFamily:
                FontRegistry.familyFor(item.font, item.style) ??
                state.fontFamilies[item.style],
            ctrl: ctrl,
          ),
      ],
    );
    return Positioned.fromRect(
      rect: mediaRect,
      child: ClipRect(
        child: interactive ? layer : IgnorePointer(child: layer),
      ),
    );
  }
}

class _StudioDraggableText extends StatefulWidget {
  const _StudioDraggableText({
    required this.item,
    required this.selected,
    required this.scale,
    required this.renderW,
    required this.renderH,
    required this.fontFamily,
    required this.ctrl,
  });
  final TextItem item;
  final bool selected;
  final double scale;
  final double renderW;
  final double renderH;
  final String? fontFamily;
  final VideoStudioController ctrl;

  @override
  State<_StudioDraggableText> createState() => _StudioDraggableTextState();
}

class _StudioDraggableTextState extends State<_StudioDraggableText> {
  // Live position while dragging, committed to the controller once on
  // release — writing to Riverpod state on every pointer-move (as this used
  // to via ctrl.moveSelectedText) rebuilds the whole studio screen per frame.
  double? _dragNx;
  double? _dragNy;

  @override
  void didUpdateWidget(_StudioDraggableText old) {
    super.didUpdateWidget(old);
    // A committed drag (or an external move e.g. undo) landed — drop the
    // local override so the widget tracks the real item again.
    if (old.item.nx != widget.item.nx || old.item.ny != widget.item.ny) {
      _dragNx = null;
      _dragNy = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final fontFamily = widget.fontFamily;
    final scale = widget.scale;
    final renderW = widget.renderW;
    final renderH = widget.renderH;
    final selected = widget.selected;
    final ctrl = widget.ctrl;
    final nx = _dragNx ?? item.nx;
    final ny = _dragNy ?? item.ny;
    final fs = item.fontSize * scale;
    // When the real font file is loaded its weight/style are baked in — don't
    // also synthesize bold/italic or it doubles up.
    final hasFam = fontFamily != null;
    final fw =
        !hasFam &&
            (item.style == TextStyleKind.bold ||
                item.style == TextStyleKind.boldItalic)
        ? FontWeight.w700
        : FontWeight.w400;
    final fst =
        !hasFam &&
            (item.style == TextStyleKind.italic ||
                item.style == TextStyleKind.boldItalic)
        ? FontStyle.italic
        : FontStyle.normal;
    final fill = colorFromHex(item.fontColor);
    final strokeC = colorFromHex(item.strokeColor);
    // ffmpeg borderw=N grows the glyph N px each side; Flutter's centered stroke
    // grows W/2 — double it so the preview footprint matches the output.
    final sw = item.strokeWidth * 2 * scale;

    final textStack = Stack(
      children: [
        if (item.strokeWidth > 0)
          Text(
            item.text,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontFamily: fontFamily,
              fontSize: fs,
              fontWeight: fw,
              fontStyle: fst,
              height: 1.0,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = sw
                ..strokeJoin = StrokeJoin.round
                ..color = strokeC,
            ),
          ),
        Text(
          item.text,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fs,
            fontWeight: fw,
            fontStyle: fst,
            height: 1.0,
            color: fill,
          ),
        ),
      ],
    );

    return Positioned(
      left: nx * renderW,
      top: ny * renderH - fs * kTextTopBias,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ctrl.selectText(item.id),
        onPanDown: (_) => ctrl.selectText(item.id),
        // Reads _dragNx/_dragNy fresh (not the build-time nx/ny above) —
        // pointer-move can fire faster than rebuilds, and basing the delta on
        // a stale build snapshot drops in-between movement, lagging the drag.
        // The recognizer delivers deltas in the rotated child's local axes.
        onPanUpdate: (d) => setState(() {
          _dragNx = (_dragNx ?? item.nx) + d.delta.dx / renderW;
          _dragNy = (_dragNy ?? item.ny) + d.delta.dy / renderH;
        }),
        onPanEnd: (_) {
          if (_dragNx != null) ctrl.moveSelectedText(_dragNx!, _dragNy!);
        },
        onPanCancel: () => setState(() {
          _dragNx = null;
          _dragNy = null;
        }),
        child: Container(
          foregroundDecoration: selected
              ? BoxDecoration(
                  border: Border.all(color: AppColors.accentB, width: 1.5),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: textStack,
        ),
      ),
    );
  }
}
