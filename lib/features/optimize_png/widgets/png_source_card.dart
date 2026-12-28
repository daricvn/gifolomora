import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';
import '../model/png_models.dart';

class PngSourceCard extends StatelessWidget {
  const PngSourceCard({
    super.key,
    required this.source,
    required this.target,
    required this.selected,
    required this.onSelect,
    required this.onChange,
  });

  final PngSource source;
  final PngSelection? target;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback? onChange;

  String _description(PngSelection selection, AppLocalizations l10n) {
    final root = selection.root;
    if (root == null) {
      if (selection.items.isEmpty) return l10n.pngFileSelection(0);
      final first = selection.items.first.relativePath;
      return selection.saveAs
          ? first
          : '$first · ${l10n.pngMoreFiles(selection.items.length - 1)}';
    }
    // Android tree handles contain a percent-encoded document ID.
    final uri = Uri.tryParse(root);
    if (uri != null && uri.scheme == 'content' && uri.pathSegments.isNotEmpty) {
      final id = uri.pathSegments.last;
      final name = p.posix.basename(id.substring(id.indexOf(':') + 1));
      return name.isEmpty ? id : name;
    }
    return p.basename(root);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final files = source == PngSource.files;
    final title = files ? l10n.pngChooseFiles : l10n.pngChooseFolder;
    final description = target == null ? null : _description(target!, l10n);
    return GlassContainer(
      blur: 0,
      padding: EdgeInsets.zero,
      borderRadius: 20,
      tint: selected ? AppColors.accentA : Colors.white,
      opacity: selected ? .15 : .08,
      borderColor: selected
          ? AppColors.accentA.withValues(alpha: .75)
          : AppColors.glassStroke,
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          checked: selected,
          inMutuallyExclusiveGroup: true,
          enabled: onSelect != null,
          child: InkWell(
            onTap: onSelect,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                PositionedDirectional(
                  start: 12,
                  top: 12,
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 19,
                    color: selected ? AppColors.accentB : AppColors.textLo,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 24, 10, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        files
                            ? Icons.image_outlined
                            : Icons.folder_open_rounded,
                        color: AppColors.accentB,
                        size: 38,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (description != null) ...[
                        const SizedBox(height: 4),
                        Tooltip(
                          message: description,
                          child: Text(
                            description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textLo,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: onChange,
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.accentB,
                          ),
                          child: Text(l10n.studioChangeButton),
                        ),
                      ] else
                        const SizedBox(height: 14),
                    ],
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
