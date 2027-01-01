import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/app_localizations.dart';

/// Progress and cancellation controls shown over the studio's dock.
class ProcessingOverlay extends StatelessWidget {
  const ProcessingOverlay({
    super.key,
    required this.label,
    required this.progress,
    required this.onCancel,
  });
  final String label;
  final double? progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 32,
          child: CircularProgressIndicator(
            value: progress,
            color: AppColors.accentB,
            strokeWidth: 3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          progress != null ? '${(progress! * 100).round()}%  $label' : label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textHi, fontSize: 14),
        ),
        if (onCancel != null) TextButton(
          onPressed: onCancel,
          style: TextButton.styleFrom(foregroundColor: AppColors.accentC),
          child: Text(AppLocalizations.of(context)!.commonCancel),
        ),
      ],
    );
  }
}
