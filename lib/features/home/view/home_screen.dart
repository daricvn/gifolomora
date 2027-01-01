import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/ui_text_scaler.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/common/entrance.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/common/section_header.dart';
import '../../../l10n/app_localizations.dart';
import '../../screen_record/controller/record_controller.dart';
import '../data/tool_catalog.dart';
import '../widgets/home_hero.dart';
import '../widgets/featured_tool_card.dart';
import '../widgets/tool_card.dart';
import '../widgets/recents_strip.dart';

const _kHotkeyScope = 'home';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isDragHovering = false;
  String? _version;

  // Cached rather than looked up via `ref` in dispose() — Riverpod asserts
  // `ref` unusable once the element is mid-unmount, so the notifier must be
  // captured while the widget is still alive.
  RecordController? _recordController;

  static const _kSupportedExts = ['mp4', 'mov', 'mkv', 'avi', 'webm', 'gif'];

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _version = info.version);
    });
    if (Platform.isWindows) {
      // Global hotkeys are live while the home screen is on screen (or the
      // Screen Record screen, or a live recording) — never app-wide from
      // other tools. Lets the Start hotkey work without first opening
      // Screen Record.
      _recordController = ref.read(recordControllerProvider.notifier);
      Future.microtask(
        () => _recordController?.enterHotkeyScope(_kHotkeyScope),
      );
    }
  }

  @override
  void dispose() {
    _recordController?.exitHotkeyScope(_kHotkeyScope);
    super.dispose();
  }

  void _handleDrop(DropDoneDetails details) {
    // Home stays mounted (offstage) under pushed routes, so its DropTarget
    // keeps receiving drops even while e.g. Video Studio is on top. Ignore
    // them here — the visible screen owns its own drop handling.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (details.files.isEmpty) return;
    final file = details.files.first;
    final ext = file.path.split('.').last.toLowerCase();
    if (_kSupportedExts.contains(ext)) {
      context.push('/video-studio', extra: File(file.path));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.homeDropUnsupported(ext)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final width = MediaQuery.sizeOf(context).width;
    final height = MediaQuery.sizeOf(context).height;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final layoutScale = LargeUiTextScaler.layoutOf(context).scale(14) / 14;
    final isWide = width >= 700 && layoutScale <= 1.3;
    final isDesktop = width >= 1100 && isWide;
    final isShortLandscape = isWide && height < 500;
    final topPad =
        MediaQuery.of(context).padding.top + GlassAppBar.heightOf(context) + 12;

    final maxContentWidth = isWide ? 1520.0 : 960.0;
    final gutter = isDesktop ? 32.0 : 16.0;
    final createEntries = createTools;
    final refineEntries = refineTools;
    const refineColumns = 2;
    final refineRows = (refineEntries.length / refineColumns).ceil();
    final gridSpacing = isShortLandscape ? 8.0 : 16.0;
    final gaps = (refineRows - 1) * gridSpacing;
    final baseCardExtent = layoutScale > 1.01
        ? 120.0 + (layoutScale - 1) * 100
        : isShortLandscape
        ? ((height - topPad - 72 - gaps) / refineRows).clamp(48.0, 94.0)
        : 120.0;
    final extraHeight = (textScale - layoutScale) * 100;
    final cardExtent = baseCardExtent + extraHeight;
    final gridHeight = cardExtent * refineRows + gaps;
    final createCardExtent =
        (gridHeight - (createEntries.length - 1) * gridSpacing) /
        createEntries.length;
    final baseCreateCardExtent =
        (baseCardExtent * refineRows +
            gaps -
            (createEntries.length - 1) * gridSpacing) /
        createEntries.length;
    final recentsSliver = SliverToBoxAdapter(
      child: Entrance(
        delay: const Duration(milliseconds: 60),
        child: RecentsStrip(
          horizontalPadding: gutter,
          topSpacing: isWide ? 20 : 28,
        ),
      ),
    );

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDragHovering = true),
      onDragExited: (_) => setState(() => _isDragHovering = false),
      onDragDone: (details) {
        setState(() => _isDragHovering = false);
        _handleDrop(details);
      },
      child: GradientScaffold(
        appBar: GlassAppBar(
          height: GlassAppBar.heightOf(context),
          title: 'Gifolomora',
          leading: const _BrandLockup(),
          actions: [
            IconButton(
              onPressed: () => context.push('/settings'),
              icon: const Icon(
                Icons.settings_outlined,
                color: AppColors.textLo,
                size: 22,
              ),
              tooltip: l10n.settingsTooltip,
            ),
            IconButton(
              onPressed: () => context.push('/about'),
              icon: const Icon(
                Icons.info_outline_rounded,
                color: AppColors.textLo,
                size: 22,
              ),
              tooltip: l10n.aboutTooltip,
            ),
          ],
        ),
        body: Stack(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxContentWidth),
                child: CustomScrollView(
                  slivers: [
                    if (isWide)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, topPad, gutter, 0),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 1,
                                child: _ToolSection(
                                  key: const ValueKey('home-create-section'),
                                  entries: createEntries,
                                  columns: 1,
                                  cardExtent: createCardExtent,
                                  baseCardExtent: baseCreateCardExtent,
                                  gridSpacing: gridSpacing,
                                  title: l10n.homeSectionCreateTitle,
                                  overline: l10n.homeSectionCreateOverline,
                                  featured: true,
                                  wideCards: true,
                                  onToolTap: (entry) =>
                                      context.push(entry.route),
                                ),
                              ),
                              const SizedBox(width: 32),
                              Expanded(
                                flex: 2,
                                child: _ToolSection(
                                  key: const ValueKey('home-refine-section'),
                                  entries: refineEntries,
                                  columns: refineColumns,
                                  cardExtent: cardExtent,
                                  baseCardExtent: baseCardExtent,
                                  gridSpacing: gridSpacing,
                                  title: l10n.homeSectionRefineTitle,
                                  overline: l10n.homeSectionRefineOverline,
                                  featured: false,
                                  wideCards: true,
                                  onToolTap: (entry) =>
                                      context.push(entry.route),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, topPad, gutter, 0),
                        sliver: SliverToBoxAdapter(
                          child: const Entrance(child: HomeHero()),
                        ),
                      ),

                    if (isWide && Platform.isWindows)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
                        sliver: SliverToBoxAdapter(child: const HomeDropHint()),
                      ),

                    if (!isWide) recentsSliver,

                    if (!isWide)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 0),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            children: [
                              _ToolSection(
                                key: const ValueKey('home-create-section'),
                                entries: createEntries,
                                columns: 1,
                                cardExtent:
                                    176 + (textScale - 1).clamp(0.0, 5.0) * 180,
                                title: l10n.homeSectionCreateTitle,
                                overline: l10n.homeSectionCreateOverline,
                                featured: true,
                                onToolTap: (entry) => context.push(entry.route),
                              ),
                              const SizedBox(height: 28),
                              _ToolSection(
                                key: const ValueKey('home-refine-section'),
                                entries: refineEntries,
                                columns: layoutScale > 1.3 ? 1 : 2,
                                cardExtent:
                                    176 + (textScale - 1).clamp(0.0, 5.0) * 180,
                                title: l10n.homeSectionRefineTitle,
                                overline: l10n.homeSectionRefineOverline,
                                featured: false,
                                onToolTap: (entry) => context.push(entry.route),
                              ),
                            ],
                          ),
                        ),
                      ),

                    if (isWide) recentsSliver,

                    const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
                  ],
                ),
              ),
            ),

            // ── Version badge ───────────────────────────────────────────────
            if (_version != null)
              Positioned(
                left: 16,
                bottom: 12,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.5,
                    child: Text(
                      l10n.homeVersionBadge(_version!),
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ),

            // ── Drag-hover overlay ──────────────────────────────────────────
            if (_isDragHovering)
              Positioned.fill(
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => Opacity(
                      opacity: t,
                      child: Container(
                        // Dim the page behind the drop panel.
                        color: AppColors.bg0.withValues(alpha: 0.6 * t),
                        padding: const EdgeInsets.all(16),
                        child: Transform.scale(
                          scale: 0.98 + 0.02 * t,
                          child: child,
                        ),
                      ),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: AppColors.accentB.withValues(alpha: 0.08),
                        border: Border.all(
                          color: AppColors.accentB.withValues(alpha: 0.6),
                          width: 2,
                        ),
                      ),
                      child: Center(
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
          ],
        ),
      ),
    );
  }
}

class _BrandLockup extends StatelessWidget {
  const _BrandLockup();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/app.png',
            width: 30,
            height: 30,
            filterQuality: FilterQuality.high,
          ),
          if (LargeUiTextScaler.layoutOf(context).scale(19) <= 28) ...[
            const SizedBox(width: 11),
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth:
                      (MediaQuery.sizeOf(context).width -
                              (Platform.isWindows || Platform.isLinux
                                  ? 270
                                  : 132))
                          .clamp(0.0, double.infinity),
                ),
                child: const Text(
                  'Gifolomora',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textHi,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ToolSection extends StatelessWidget {
  const _ToolSection({
    super.key,
    required this.entries,
    required this.columns,
    required this.cardExtent,
    this.baseCardExtent,
    required this.title,
    required this.overline,
    required this.featured,
    required this.onToolTap,
    this.gridSpacing = 16,
    this.wideCards = false,
  });

  final List<ToolEntry> entries;
  final int columns;
  final double cardExtent;
  final double? baseCardExtent;
  final String title;
  final String overline;
  final bool featured;
  final bool wideCards;
  final ValueChanged<ToolEntry> onToolTap;
  final double gridSpacing;

  @override
  Widget build(BuildContext context) {
    Widget card(int index) => Entrance(
      delay: Duration(milliseconds: 180 + 35 * index),
      child: featured
          ? FeaturedToolCard(
              entry: entries[index],
              wide: wideCards,
              baseCardExtent: baseCardExtent,
              onTap: () => onToolTap(entries[index]),
            )
          : ToolCard(
              entry: entries[index],
              wide: wideCards,
              baseCardExtent: baseCardExtent,
              onTap: () => onToolTap(entries[index]),
            ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(overline: overline, title: title),
        const SizedBox(height: 14),
        if (LargeUiTextScaler.layoutOf(context).scale(14) > 18.2)
          Column(
            children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) SizedBox(height: gridSpacing),
                card(i),
              ],
            ],
          )
        else
          GridView.builder(
            shrinkWrap: true,
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: entries.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: gridSpacing,
              crossAxisSpacing: gridSpacing,
              mainAxisExtent: cardExtent,
            ),
            itemBuilder: (context, i) => card(i),
          ),
      ],
    );
  }
}
