import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/ui_text_scaler.dart';
import '../../../core/widgets/glass/glass_card.dart';
import '../data/tool_catalog.dart';

/// Compact card for the "refine" grid. Lighter weight than [FeaturedToolCard]:
/// a soft accent-tinted icon chip keeps these secondary to the hero row.
class ToolCard extends StatelessWidget {
  const ToolCard({
    super.key,
    required this.entry,
    required this.onTap,
    this.wide = false,
    this.baseCardExtent,
  });

  final ToolEntry entry;
  final VoidCallback onTap;
  final bool wide;
  final double? baseCardExtent;

  @override
  Widget build(BuildContext context) {
    if (wide) {
      return WideToolCard(
        entry: entry,
        onTap: onTap,
        featured: false,
        baseCardExtent: baseCardExtent,
      );
    }
    return GlassCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      flat: true,
      hoverAccent: entry.accentColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _IconChip(icon: entry.icon, color: entry.accentColor),
          const SizedBox(height: 14),
          Row(
            children: [
              Flexible(
                child: Text(
                  entry.label(context),
                  maxLines:
                      LargeUiTextScaler.layoutOf(context).scale(14.5) > 18.85
                      ? null
                      : 1,
                  overflow:
                      LargeUiTextScaler.layoutOf(context).scale(14.5) > 18.85
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textHi,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (entry.gifOnly) ...[
                const SizedBox(width: 6),
                const _GifBadge(),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text(
            entry.description(context),
            style: const TextStyle(
              color: AppColors.textLo,
              fontSize: 11.5,
              height: 1.35,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Shared horizontal treatment for wide home cards. Adapts to narrow grid
/// columns and short rows while retaining full copy in a tooltip.
class WideToolCard extends StatefulWidget {
  const WideToolCard({
    super.key,
    required this.entry,
    required this.onTap,
    required this.featured,
    this.baseCardExtent,
  });

  final ToolEntry entry;
  final VoidCallback onTap;
  final bool featured;
  final double? baseCardExtent;

  @override
  State<WideToolCard> createState() => _WideToolCardState();
}

class _WideToolCardState extends State<WideToolCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final description = entry.description(context);
    return Tooltip(
      message: description.isEmpty
          ? entry.label(context)
          : '${entry.label(context)}\n$description',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewportWidth = MediaQuery.sizeOf(context).width;
          final layoutHeight = widget.baseCardExtent ?? constraints.maxHeight;
          final roomy = viewportWidth >= 1000 && layoutHeight >= 88;
          final showDescription = viewportWidth >= 900 && layoutHeight >= 92;
          final compact = layoutHeight < 66;
          final iconSize = switch (layoutHeight) {
            < 66 => 32.0,
            < 96 => 42.0,
            _ => 48.0,
          };
          return GlassCard(
            onTap: widget.onTap,
            padding: EdgeInsets.symmetric(
              horizontal: constraints.maxWidth < 260 ? 12 : 16,
              vertical: switch (layoutHeight) {
                < 66 => 5,
                < 96 => 10,
                _ => 14,
              },
            ),
            flat: true,
            hoverAccent: entry.accentColor,
            onHoverChanged: (hovered) => setState(() => _hovered = hovered),
            child: Row(
              children: [
                _WideIconTile(
                  icon: entry.icon,
                  color: entry.accentColor,
                  featured: widget.featured,
                  size: iconSize,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.label(context),
                              maxLines:
                                  LargeUiTextScaler.layoutOf(
                                        context,
                                      ).scale(15) >
                                      19.5
                                  ? null
                                  : (showDescription || compact ? 1 : 2),
                              overflow:
                                  LargeUiTextScaler.layoutOf(
                                        context,
                                      ).scale(15) >
                                      19.5
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textHi,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          if (entry.gifOnly) ...[
                            const SizedBox(width: 6),
                            const _GifBadge(),
                          ],
                        ],
                      ),
                      if (showDescription && description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 11.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (roomy) ...[
                  const SizedBox(width: 8),
                  AnimatedSlide(
                    duration: const Duration(milliseconds: 150),
                    curve: Curves.easeOut,
                    offset: _hovered ? const Offset(0.2, 0) : Offset.zero,
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 21,
                      color: _hovered
                          ? entry.accentColor
                          : AppColors.textLo.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _WideIconTile extends StatelessWidget {
  const _WideIconTile({
    required this.icon,
    required this.color,
    required this.featured,
    required this.size,
  });

  final IconData icon;
  final Color color;
  final bool featured;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: featured
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  color.withValues(alpha: 0.95),
                  color.withValues(alpha: 0.62),
                ],
              )
            : null,
        color: featured ? null : color.withValues(alpha: 0.14),
        border: featured
            ? null
            : Border.all(color: color.withValues(alpha: 0.28)),
        boxShadow: featured
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.24),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Icon(
        icon,
        color: featured ? Colors.white : color,
        size: size * 0.48,
      ),
    );
  }
}

class _IconChip extends StatelessWidget {
  const _IconChip({required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: 0.16),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1),
      ),
      child: Icon(icon, color: color, size: 21),
    );
  }
}

class _GifBadge extends StatelessWidget {
  const _GifBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x33FF3B5C),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0x99FF3B5C)),
      ),
      child: const Text(
        'GIF',
        style: TextStyle(
          color: Color(0xFFFF6B7F),
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.35,
          height: 1.1,
        ),
      ),
    );
  }
}
