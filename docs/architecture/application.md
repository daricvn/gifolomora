# Application structure

## Startup

`lib/main.dart` enters `lib/app/bootstrap.dart`, which initializes Flutter, logging, media_kit, Windows window (Windows only), and stale temp cleanup before mounting `ProviderScope` and `GifolomoraApp`. `lib/app/app.dart` binds theme, locale, and `MaterialApp.router`; `lib/router/app_router.dart` owns routes and transitions.

## Layers

- `lib/app/`, `lib/router/`: application setup and navigation.
- `lib/core/`: theme, shared widgets, services, providers, and utilities.
- `lib/features/`: home, settings/about, and tool screens; most tools keep view, controller, and widgets together.
- `lib/features/_shared/widgets/`: reusable file, preview, option, export, and text-overlay UI.
- `lib/l10n/`: ARB source strings and generated Flutter localization classes.

Tool-specific processing belongs in its feature controller; reusable infrastructure belongs in `core`. There is no shared process-controller base. Tool controllers extend `AsyncNotifier<ToolState>` with immutable state and `copyWith`.

## Routes and tools

`lib/features/home/data/tool_catalog.dart` defines nine home tools: Video Studio, Images to GIF, Screen Record, Resize, Crop, Text Overlay, Optimize, Effects, and To WebM. Screen Record is Windows-only and router-guarded. Settings and About sit outside tool catalog.

Each standard tool follows `Pick → Options → Preview → Export`: `FileDropZone`, tool controls, reduced preview job (media_kit for video playback), then `ExportBottomSheet` and progress/cancel UI. Screen Record and Video Studio have specialized flows documented separately.
