# Localization and platforms

## Localization

ARB sources live in `lib/l10n/`; Flutter `gen-l10n` generates committed localization classes. Supported locales: English, German, French, Japanese, Vietnamese, and Chinese. Japanese source is `app_jp.arb`, locale code `ja`. `AppSettings.localeCode` persists override; null follows system locale. Use `AppLocalizations.of(context)!` for UI text.

## Platform boundaries

| Platform | Architecture constraints |
|---|---|
| Android | Minimum SDK 24; media_kit native libraries use legacy packaging. File-picker cache paths are filesystem inputs; scoped-storage access uses `permission_handler`. |
| Windows | Flutter symlink builds require Developer Mode. FFmpeg shim and companion DLLs resolve beside executable; `scripts/setup_windows_dev.ps1` stages dev DLLs. No bundled `ffmpeg.exe`/`ffprobe.exe`. `window_manager` provides custom title bar; `gifolomora/native_window` hosts recording/audio integration. |
| Linux | Planned fallback only. `FfmpegProcessBackend` is process-based design; Linux is not supported product target. |

Core targets: Android and Windows. FFmpegKit iOS backend exists, but iOS is not stated product target. Check `pubspec.yaml`, platform build files, and scripts for dependency versions and build flags.
