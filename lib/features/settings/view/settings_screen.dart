import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/services/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/ui_text_scaler.dart';
import '../../../core/utils/logger.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/glass/glass_confirm_dialog.dart';
import '../../../core/widgets/glass/glass_container.dart';
import '../../../l10n/app_localizations.dart';

/// Autonym (each language's name in itself — conventionally shown as-is,
/// never translated through the active locale) plus flag, per locale code.
const _kLanguages = {
  'en': ('English', '🇬🇧'),
  'vi': ('Tiếng Việt', '🇻🇳'),
  'de': ('Deutsch', '🇩🇪'),
  'fr': ('Français', '🇫🇷'),
  'ja': ('日本語', '🇯🇵'),
  'zh': ('中文', '🇨🇳'),
};

/// App-wide preferences, grouped into labelled sections of icon-led rows.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _savingUiSize = false;
  final _sizeFocus = FocusNode();

  @override
  void dispose() {
    _sizeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad =
        MediaQuery.of(context).padding.top + GlassAppBar.heightOf(context) + 24;
    final settingsState = ref.watch(appSettingsProvider);
    final settings = settingsState.valueOrNull;
    final l10n = AppLocalizations.of(context)!;
    final ctrl = ref.read(appSettingsProvider.notifier);

    return GradientScaffold(
      appBar: GlassAppBar(
        height: GlassAppBar.heightOf(context),
        title: l10n.settingsScreenTitle,
        leading: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              iconSize: 20,
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: AppColors.textHi,
              ),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, topPad, 16, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SectionHeader(l10n.settingsSectionGeneral),
                  GlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Column(
                      children: [
                        if (settingsState.hasError)
                          ListTile(
                            title: Text(l10n.settingsLoadError),
                            trailing: TextButton(
                              onPressed: () =>
                                  ref.invalidate(appSettingsProvider),
                              child: Text(l10n.commonRetry),
                            ),
                          ),
                        _SettingsTile(
                          icon: Icons.translate_rounded,
                          iconColor: AppColors.accentB,
                          title: l10n.settingsLanguageTitle,
                          subtitle: l10n.settingsLanguageDesc,
                          trailing: _LanguageDropdown(
                            value: settings?.localeCode,
                            systemDefaultLabel:
                                l10n.settingsLanguageSystemDefault,
                            onChanged: settings == null ? null : ctrl.setLocale,
                          ),
                        ),
                        const Divider(color: AppColors.glassStroke, height: 1),
                        _SettingsTile(
                          icon: Icons.text_fields,
                          iconColor: AppColors.accentB,
                          title: l10n.settingsUiSizeTitle,
                          trailing: Container(
                            width: 190,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: AppColors.glassTint,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.glassStroke),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<UiSize>(
                                focusNode: _sizeFocus,
                                value: settings?.uiSize ?? UiSize.defaultSize,
                                isExpanded: true,
                                isDense: true,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                dropdownColor: AppColors.bg1,
                                borderRadius: BorderRadius.circular(14),
                                icon: const Icon(
                                  Icons.expand_more_rounded,
                                  color: AppColors.textLo,
                                  size: 20,
                                ),
                                style: const TextStyle(
                                  color: AppColors.textHi,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                items: [
                                  DropdownMenuItem(
                                    value: UiSize.defaultSize,
                                    child: Text(l10n.settingsUiSizeDefault),
                                  ),
                                  DropdownMenuItem(
                                    value: UiSize.large,
                                    child: Text(l10n.settingsUiSizeLarge),
                                  ),
                                ],
                                onChanged: settings == null || _savingUiSize
                                    ? null
                                    : (value) async {
                                        if (value == null) return;
                                        final restoreFocus =
                                            _sizeFocus.hasFocus;
                                        setState(() => _savingUiSize = true);
                                        final saved = await ctrl.setUiSize(
                                          value,
                                        );
                                        if (!context.mounted) return;
                                        setState(() => _savingUiSize = false);
                                        if (restoreFocus) {
                                          _sizeFocus.requestFocus();
                                        }
                                        if (!saved) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                l10n.settingsUiSizeError,
                                              ),
                                            ),
                                          );
                                        }
                                      },
                              ),
                            ),
                          ),
                        ),
                        if (Platform.isWindows) ...[
                          const Divider(
                            color: AppColors.glassStroke,
                            height: 1,
                          ),
                          _SettingsTile(
                            icon: Icons.videocam_rounded,
                            iconColor: AppColors.accentA,
                            title: l10n.settingsSoftwarePreviewTitle,
                            subtitle: l10n.settingsSoftwarePreviewDesc,
                            trailing: Switch(
                              value: settings?.softwareVideoPreview ?? false,
                              activeThumbColor: AppColors.accentB,
                              // Disabled (null) until prefs load so a tap
                              // can't race the initial value.
                              onChanged: settings == null
                                  ? null
                                  : (v) => ctrl.setSoftwareVideoPreview(v),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  _SectionHeader(l10n.settingsLogsSection),
                  GlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Column(
                      children: [
                        _SettingsTile(
                          icon: Icons.description_outlined,
                          iconColor: AppColors.accentA,
                          title: l10n.settingsLogsOpen,
                          subtitle: l10n.settingsLogsDesc,
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textLo,
                            size: 22,
                          ),
                          onTap: () => _showLogs(context),
                        ),
                        const Divider(color: AppColors.glassStroke, height: 1),
                        _SettingsTile(
                          icon: Icons.delete_outline_rounded,
                          iconColor: AppColors.accentC,
                          title: l10n.settingsLogsClear,
                          subtitle: l10n.settingsLogsClearDesc,
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textLo,
                            size: 22,
                          ),
                          onTap: () => _clearLogs(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  _SectionHeader(l10n.aboutTooltip),
                  GlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: _SettingsTile(
                      icon: Icons.info_outline_rounded,
                      iconColor: AppColors.accentC,
                      title: 'Gifolomora',
                      subtitle: l10n.settingsAboutDesc,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _VersionBadge(),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textLo,
                            size: 22,
                          ),
                        ],
                      ),
                      onTap: () => context.push('/about'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _clearLogs(BuildContext context) async {
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await GlassConfirmDialog.show(
    context,
    title: l10n.settingsLogsClear,
    message: l10n.settingsLogsClearConfirm,
    confirmLabel: l10n.settingsLogsClear,
    isDestructive: true,
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await Log.clear();
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.settingsLogsCleared)));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.settingsLogsClearError)));
    }
  }
}

void _showLogs(BuildContext context) {
  final l10n = AppLocalizations.of(context)!;
  final path = Log.logFilePath;
  final contents = path == null
      ? Future<String>.error(StateError('Log file unavailable'))
      : File(path).readAsBytes().then(
          (bytes) => const Utf8Decoder(allowMalformed: true).convert(bytes),
        );
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.settingsLogsOpen),
      content: SizedBox(
        width: 700,
        height: 450,
        child: FutureBuilder<String>(
          future: contents,
          builder: (context, snapshot) {
            if (snapshot.hasError) return Text(l10n.settingsLogsError);
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return SingleChildScrollView(
              child: SelectableText(
                snapshot.data!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    ),
  );
}

/// Small uppercase-style label above each settings card.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          color: AppColors.textLo,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

/// One settings row: tinted icon chip, title + description, trailing control.
class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final narrow =
        MediaQuery.sizeOf(context).width < 560 ||
        LargeUiTextScaler.layoutOf(context).scale(14) > 21;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.textHi,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null && !narrow) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      ),
    );

    final content = narrow && trailing != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row,
              Padding(
                padding: const EdgeInsets.only(left: 52, bottom: 14),
                child: trailing!,
              ),
            ],
          )
        : row;
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: content,
    );
  }
}

/// Current app version, e.g. "v1.0.3". Empty until package info resolves.
class _VersionBadge extends StatelessWidget {
  const _VersionBadge();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snap) {
        final version = snap.data?.version;
        if (version == null) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.glassTint,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.glassStroke),
          ),
          child: Text(
            l10n.homeVersionBadge(version),
            style: const TextStyle(
              color: AppColors.textLo,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      },
    );
  }
}

class _LanguageDropdown extends StatelessWidget {
  const _LanguageDropdown({
    required this.value,
    required this.systemDefaultLabel,
    required this.onChanged,
  });

  /// Null = system default.
  final String? value;
  final String systemDefaultLabel;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 238,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.glassTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.glassStroke),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: value,
          isExpanded: true,
          isDense: true,
          padding: const EdgeInsets.symmetric(vertical: 10),
          dropdownColor: AppColors.bg1,
          borderRadius: BorderRadius.circular(14),
          icon: const Icon(
            Icons.expand_more_rounded,
            color: AppColors.textLo,
            size: 20,
          ),
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: _LanguageRow(flag: '🌐', label: systemDefaultLabel),
            ),
            for (final locale in AppLocalizations.supportedLocales)
              DropdownMenuItem<String?>(
                value: locale.languageCode,
                child: _LanguageRow(
                  flag: _kLanguages[locale.languageCode]?.$2 ?? '🏳️',
                  label:
                      _kLanguages[locale.languageCode]?.$1 ??
                      locale.languageCode,
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _LanguageRow extends StatelessWidget {
  const _LanguageRow({required this.flag, required this.label});
  final String flag;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(flag, style: const TextStyle(fontSize: 16)),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}
