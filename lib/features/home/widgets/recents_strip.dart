import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/services/providers.dart';
import '../../../core/services/recents/recents_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/common/section_header.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';

class RecentsStrip extends ConsumerStatefulWidget {
  const RecentsStrip({
    super.key,
    this.horizontalPadding = 16,
    this.topSpacing = 28,
  });

  final double horizontalPadding;
  final double topSpacing;

  @override
  ConsumerState<RecentsStrip> createState() => _RecentsStripState();
}

class _RecentsStripState extends ConsumerState<RecentsStrip> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recents = ref.watch(recentsProvider).valueOrNull ?? [];
    if (recents.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.horizontalPadding,
            widget.topSpacing,
            4,
            14,
          ),
          child: SectionHeader(
            overline: l10n.homeRecentsOverline,
            title: l10n.homeRecentsTitle,
            trailing: TextButton(
              onPressed: () => ref.read(recentsProvider.notifier).clear(),
              child: Text(
                l10n.commonClear,
                style: const TextStyle(color: AppColors.textLo, fontSize: 13),
              ),
            ),
          ),
        ),
        SizedBox(
          height: 106,
          child: Scrollbar(
            controller: _scrollController,
            thumbVisibility: true,
            interactive: true,
            child: ListView.builder(
              controller: _scrollController,
              padding: EdgeInsets.fromLTRB(
                widget.horizontalPadding,
                0,
                widget.horizontalPadding,
                16,
              ),
              scrollDirection: Axis.horizontal,
              itemCount: recents.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _RecentCard(item: recents[i]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RecentCard extends ConsumerStatefulWidget {
  const _RecentCard({required this.item});
  final RecentExport item;

  @override
  ConsumerState<_RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends ConsumerState<_RecentCard> {
  bool _hovered = false;

  String get _fileName =>
      widget.item.displayName ??
      widget.item.path.split(Platform.pathSeparator).last;

  String _timeAgo(BuildContext context, DateTime ts) {
    final l10n = AppLocalizations.of(context)!;
    final diff = DateTime.now().difference(ts);
    if (diff.inSeconds < 60) return l10n.homeTimeJustNow;
    if (diff.inMinutes < 60) return l10n.homeTimeMinutesAgo(diff.inMinutes);
    if (diff.inHours < 24) return l10n.homeTimeHoursAgo(diff.inHours);
    return l10n.homeTimeDaysAgo(diff.inDays);
  }

  Future<void> _confirmRemove() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await GlassConfirmDialog.show(
      context,
      title: l10n.homeRemoveRecentTitle,
      message: l10n.homeRemoveRecentMessage,
      confirmLabel: l10n.homeRemoveRecentAction,
      isDestructive: true,
    );
    if (confirmed == true && mounted) {
      await ref.read(recentsProvider.notifier).remove(widget.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: () => context.push(widget.item.toolRoute),
          child: Stack(
            children: [
              GlassContainer(
                blur: 0.0,
                borderRadius: 12,
                borderColor: _hovered
                    ? AppColors.accentB.withValues(alpha: 0.5)
                    : null,
                padding: const EdgeInsets.fromLTRB(10, 10, 28, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Thumb(
                      path: widget.item.isDocument ? "" : widget.item.path,
                      animate: _hovered,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.item.toolName,
                            style: const TextStyle(
                              color: AppColors.accentB,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _fileName,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const Spacer(),
                          Text(
                            _timeAgo(context, widget.item.timestamp),
                            style: const TextStyle(
                              color: AppColors.textLo,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: IconButton(
                  onPressed: _confirmRemove,
                  tooltip: AppLocalizations.of(context)!.homeRemoveRecentAction,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 24,
                    height: 24,
                  ),
                  color: AppColors.textLo,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// GIF thumbnail: static first frame normally, live animation on hover.
/// Non-GIF or unreadable files fall back to an icon tile.
class _Thumb extends StatefulWidget {
  const _Thumb({required this.path, required this.animate});
  final String path;
  final bool animate;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  ui.Image? _firstFrame;
  bool _failed = false;

  bool get _isGif => widget.path.toLowerCase().endsWith('.gif');

  @override
  void initState() {
    super.initState();
    _decodeFirstFrame();
  }

  Future<void> _decodeFirstFrame() async {
    if (!_isGif) return;
    try {
      final bytes = await File(widget.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 140);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (mounted) {
        setState(() => _firstFrame = frame.image);
      } else {
        frame.image.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _firstFrame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (!_isGif || _failed || _firstFrame == null) {
      child = const Icon(
        Icons.gif_box_rounded,
        color: AppColors.accentB,
        size: 26,
      );
    } else if (widget.animate) {
      child = Image.file(
        File(widget.path),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(
          Icons.gif_box_rounded,
          color: AppColors.accentB,
          size: 26,
        ),
      );
    } else {
      child = RawImage(image: _firstFrame, fit: BoxFit.cover);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 66,
        height: 66,
        color: Colors.white.withValues(alpha: 0.05),
        child: child,
      ),
    );
  }
}
