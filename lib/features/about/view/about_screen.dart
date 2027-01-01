import 'package:flutter/material.dart';
import '../../../core/services/upscale/model_runner.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../core/widgets/common/gradient_scaffold.dart';
import '../../../core/widgets/glass/glass_app_bar.dart';
import '../../../core/widgets/glass/glass_container.dart';
import 'license_viewer_screen.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final topPad =
        MediaQuery.of(context).padding.top + GlassAppBar.heightOf(context) + 24;

    return GradientScaffold(
      appBar: GlassAppBar(
        height: GlassAppBar.heightOf(context),
        title: 'About',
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
          _AppHero(),
          const SizedBox(height: 28),
          _CreditsCard(),
          const SizedBox(height: 16),
          _LicensesCard(),
          const SizedBox(height: 16),
          _MadeWithCard(),
        ],
      ),
    );
  }
}

class _AppHero extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: AppGradients.primaryButton,
            boxShadow: [
              BoxShadow(
                color: AppColors.accentA.withValues(alpha: 0.45),
                blurRadius: 28,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.asset('assets/app.png', fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Gifolomora',
          style: TextStyle(
            color: AppColors.textHi,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Your local GIF studio',
          style: TextStyle(color: AppColors.textLo, fontSize: 15),
        ),
      ],
    );
  }
}

class _CreditsCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Credits',
            style: TextStyle(
              color: AppColors.textHi,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 16),
          _CreditRow(
            icon: Icons.person_rounded,
            label: 'Developer',
            value: 'Takayoshi Code',
            iconColor: AppColors.accentA,
          ),
          const Divider(color: AppColors.glassStroke, height: 24),
          _CreditRow(
            icon: Icons.auto_awesome_rounded,
            label: 'AI Co-author',
            value: 'Claude · Codex',
            iconColor: AppColors.accentB,
          ),
        ],
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  const _CreditRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.iconColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor, size: 18),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(color: AppColors.textLo, fontSize: 12),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(
                color: AppColors.textHi,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LicensesCard extends StatelessWidget {
  static const _licenses = [
    (title: 'FFmpeg notice', asset: 'assets/licenses/FFMPEG_NOTICE.txt'),
    (title: 'GNU GPL v3', asset: 'assets/licenses/FFMPEG_GPLv3.txt'),
    (title: 'GNU LGPL v2.1', asset: 'assets/licenses/FFMPEG_LGPLv2.1.txt'),
    if (ModelRunner.enabled) ...[
      (
        title: 'LocalSR · Photo M & Illustration · CC BY 4.0',
        asset: 'assets/licenses/LOCALSR_CC_BY_4.0.txt',
      ),
      (
        title: 'ONNX Runtime · MIT',
        asset: 'assets/licenses/ONNXRUNTIME_LICENSE.txt',
      ),
      (
        title: 'ONNX Runtime third-party notices',
        asset: 'assets/licenses/ONNXRUNTIME_THIRD_PARTY_NOTICES.txt',
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Open-source licenses',
            style: TextStyle(
              color: AppColors.textHi,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            ModelRunner.enabled
                ? 'This software uses FFmpeg under the GPL and LocalSR model weights '
                      'under CC BY 4.0. LocalSR models by Hermes Reisner. No endorsement '
                      'by FFmpeg or LocalSR is implied.'
                : 'This software uses FFmpeg under the GPL. No endorsement is implied.',
            style: TextStyle(
              color: AppColors.textLo,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          for (final license in _licenses) ...[
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LicenseViewerScreen(
                    title: license.title,
                    assetPath: license.asset,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        license.title,
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textLo,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            if (license != _licenses.last)
              const Divider(color: AppColors.glassStroke, height: 1),
          ],
        ],
      ),
    );
  }
}

class _MadeWithCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 20,
      child: Row(
        children: [
          ShaderMask(
            shaderCallback: (bounds) =>
                AppGradients.primaryButton.createShader(bounds),
            blendMode: BlendMode.srcIn,
            child: const Icon(Icons.favorite_rounded, size: 18),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Built with Flutter · crafted with care',
              style: TextStyle(color: AppColors.textLo, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
