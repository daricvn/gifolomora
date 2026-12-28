# UI and state

## Glass UI

`GlassContainer` is the shared surface for cards, controls, and dialogs; `GlassAppBar` implements its own blur. Keep blur surfaces sparse (roughly 3–6 per screen) and avoid blur inside scrolling lists. See [design language](design-language.md) for visual guidance. `GradientScaffold` supplies the dark gradient, animated color blobs, and noise texture.

Theme tokens and typography live in `lib/core/theme/`. App uses dark theme only. `GlassAppBar` provides Windows drag and window controls.

## Riverpod

Providers are manual and live in `lib/core/services/providers.dart`; no `@riverpod`, generated provider files, or build_runner step. File wires shared services, app settings, and recent-export notifiers. Tool state stays in each feature controller as immutable model.

Shared services include FFmpeg, temp files, exports, permissions, recording settings/native channel, and recents. `shared_preferences` persists settings.

## Video Studio

`lib/features/video_studio/` handles video and GIF sources. Video edits stay non-destructive until bake/export; GIF edits create temp-backed undo/redo history. Text Overlay shares text-layer controls and `TextItem`. GIF preview decodes and schedules frames so trim and seek follow selected range.

Video Studio owns specialized panels, preview, and trim widgets; shared UI lives in `features/_shared/widgets/`.
