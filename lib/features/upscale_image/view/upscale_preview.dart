import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../model/upscale_models.dart';

enum ComparisonView { split, original, result }

/// Shows the oriented source and verified output with one shared transform.
class UpscaleComparison extends StatefulWidget {
  const UpscaleComparison({
    required this.originalPath,
    required this.resultPath,
    required this.resultSize,
    required this.beforeLabel,
    required this.afterLabel,
    required this.compareLabel,
    required this.fitLabel,
    required this.actualPixelsLabel,
    super.key,
  });

  final String originalPath;
  final String resultPath;
  final ImageSize resultSize;
  final String beforeLabel;
  final String afterLabel;
  final String compareLabel;
  final String fitLabel;
  final String actualPixelsLabel;

  @override
  State<UpscaleComparison> createState() => _UpscaleComparisonState();
}

class _UpscaleComparisonState extends State<UpscaleComparison> {
  final TransformationController _transform = TransformationController();
  ComparisonView _view = ComparisonView.split;
  double _split = .5;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_transformChanged);
  }

  void _transformChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant UpscaleComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resultPath != widget.resultPath &&
        oldWidget.resultPath != oldWidget.originalPath) {
      FileImage(File(oldWidget.resultPath)).evict();
    }
    if (oldWidget.originalPath != widget.originalPath) {
      FileImage(File(oldWidget.originalPath)).evict();
    }
  }

  @override
  void dispose() {
    FileImage(File(widget.originalPath)).evict();
    FileImage(File(widget.resultPath)).evict();
    _transform.removeListener(_transformChanged);
    _transform.dispose();
    super.dispose();
  }

  void _moveDivider(double delta) => setState(() {
    _split = (_split + delta).clamp(0, 1);
  });

  void _fit() => _transform.value = Matrix4.identity();

  void _actualPixels() {
    if (_viewport.isEmpty || widget.resultSize.width <= 0) return;
    final fit = math.min(
      _viewport.width / widget.resultSize.width,
      _viewport.height / widget.resultSize.height,
    );
    final scale = 1 / (fit * MediaQuery.devicePixelRatioOf(context));
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _transform.value = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  void _zoomAt(Offset point, double scaleFactor) {
    final oldScale = _transform.value.storage[0];
    final scale = (oldScale * scaleFactor).clamp(.05, 16.0);
    final scene = _transform.toScene(point);
    _transform.value = Matrix4.identity()
      ..translateByDouble(point.dx, point.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-scene.dx, -scene.dy, 0, 1);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        _zoomAt(event.localPosition, math.exp(-event.scrollDelta.dy * .001));
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _viewport = Size(constraints.maxWidth, constraints.maxHeight);
      final splitX = _split * _viewport.width;
      final sceneX = _transform.toScene(Offset(splitX, 0)).dx;
      final clipWidth = sceneX.clamp(0, _viewport.width).toDouble();
      final visibleWidth = switch (_view) {
        ComparisonView.split => clipWidth,
        ComparisonView.original => 0.0,
        ComparisonView.result => _viewport.width,
      };
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.digit0): _fit,
          const SingleActivator(LogicalKeyboardKey.digit1): _actualPixels,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _moveDivider(-.02),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _moveDivider(.02),
          const SingleActivator(LogicalKeyboardKey.keyO): () =>
              setState(() => _view = ComparisonView.original),
          const SingleActivator(LogicalKeyboardKey.keyR): () =>
              setState(() => _view = ComparisonView.result),
          const SingleActivator(LogicalKeyboardKey.keyC): () =>
              setState(() => _view = ComparisonView.split),
        },
        child: Focus(
          autofocus: true,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            child: Stack(
              fit: StackFit.expand,
              children: [
                InteractiveViewer(
                  transformationController: _transform,
                  minScale: .05,
                  maxScale: 16,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: _viewport.width,
                    height: _viewport.height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRect(
                          clipper: _VerticalClipper(visibleWidth, right: true),
                          child: _layer(widget.originalPath),
                        ),
                        ClipRect(
                          clipper: _VerticalClipper(visibleWidth),
                          child: _layer(widget.resultPath),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_view != ComparisonView.original)
                  Positioned(left: 8, top: 8, child: _tag(widget.afterLabel)),
                if (_view != ComparisonView.result)
                  Positioned(right: 8, top: 8, child: _tag(widget.beforeLabel)),
                if (_view == ComparisonView.split)
                  Positioned(
                    left: splitX - 20,
                    top: 0,
                    bottom: 0,
                    width: 40,
                    child: Semantics(
                      slider: true,
                      label: widget.compareLabel,
                      value: '${(_split * 100).round()}%',
                      increasedValue: _split < 1
                          ? '${((_split + .05).clamp(0, 1) * 100).round()}%'
                          : null,
                      decreasedValue: _split > 0
                          ? '${((_split - .05).clamp(0, 1) * 100).round()}%'
                          : null,
                      onIncrease: _split < 1 ? () => _moveDivider(.05) : null,
                      onDecrease: _split > 0 ? () => _moveDivider(-.05) : null,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (details) => setState(() {
                          _split =
                              ((_split * _viewport.width + details.delta.dx) /
                                      _viewport.width)
                                  .clamp(0, 1);
                        }),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            const SizedBox(
                              width: 3,
                              height: double.infinity,
                              child: ColoredBox(color: Colors.white),
                            ),
                            Container(
                              width: 38,
                              height: 52,
                              decoration: BoxDecoration(
                                color: AppColors.bg1,
                                border: Border.all(color: Colors.white),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Icon(
                                Icons.drag_indicator,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final (view, icon, label) in [
                          (
                            ComparisonView.original,
                            Icons.image_outlined,
                            widget.beforeLabel,
                          ),
                          (
                            ComparisonView.split,
                            Icons.compare_outlined,
                            widget.compareLabel,
                          ),
                          (
                            ComparisonView.result,
                            Icons.auto_awesome_outlined,
                            widget.afterLabel,
                          ),
                        ])
                          _toolButton(
                            tooltip: label,
                            icon: icon,
                            selected: _view == view,
                            onPressed: () => setState(() => _view = view),
                          ),
                        _toolButton(
                          tooltip: widget.fitLabel,
                          onPressed: _fit,
                          icon: Icons.fit_screen,
                        ),
                        _toolButton(
                          tooltip: widget.actualPixelsLabel,
                          onPressed: _actualPixels,
                          icon: Icons.one_x_mobiledata,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _toolButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    bool selected = false,
  }) => GlassContainer(
    padding: EdgeInsets.zero,
    borderRadius: 12,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      color: selected ? AppColors.accentB : AppColors.textHi,
      icon: Icon(icon),
    ),
  );

  Widget _layer(String path) => Stack(
    fit: StackFit.expand,
    children: [
      const CustomPaint(painter: _CheckerPainter()),
      Center(
        child: AspectRatio(
          aspectRatio: widget.resultSize.width / widget.resultSize.height,
          child: Image.file(
            File(path),
            fit: BoxFit.fill,
            errorBuilder: (_, _, _) => const Center(
              child: Icon(Icons.broken_image_outlined, color: AppColors.textLo),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _tag(String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: .65),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(text, style: const TextStyle(color: Colors.white)),
    ),
  );
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter();
  @override
  void paint(Canvas canvas, Size size) {
    const tile = 18.0;
    final light = Paint()..color = const Color(0xffe5e7eb);
    final dark = Paint()..color = const Color(0xffaeb4bc);
    for (var y = 0; y * tile < size.height; y++) {
      for (var x = 0; x * tile < size.width; x++) {
        canvas.drawRect(
          Rect.fromLTWH(x * tile, y * tile, tile, tile),
          (x + y).isEven ? light : dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => false;
}

class _VerticalClipper extends CustomClipper<Rect> {
  const _VerticalClipper(this.width, {this.right = false});
  final double width;
  final bool right;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    right ? width : 0,
    0,
    right ? size.width : width,
    size.height,
  );
  @override
  bool shouldReclip(_VerticalClipper oldClipper) =>
      width != oldClipper.width || right != oldClipper.right;
}
