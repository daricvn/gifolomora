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

`lib/features/home/data/tool_catalog.dart` defines eleven home tools including Optimise GIF at `/optimize`, Optimise PNG at `/optimize-png` and Upscale Image at `/upscale-image`. Screen Record is Windows-only and router-guarded. Settings and About sit outside tool catalog.

`UpscaleImageController` remembers separate settings for enlargement and original-size enhancement. It snapshots the selection and settings for each run, creates an engine for that run and processes one item at a time. Navigation invalidates pending callbacks. Cancellation stops new jobs and exports, lets any current write close and releases the engine after cleanup.

Upscale preview is screen-local. It owns one staged snapshot, prepared source/model layers and a verified candidate under a temporary job until Save, Apply, Discard or route disposal. Draft edits invalidate the visible revision immediately; candidate refreshes serialize and stale results are dropped. Batch Apply commits the draft settings and retains that item’s reviewed candidate for export reuse only after a fresh staged SHA-256 and effective settings match.

`lib/features/optimize_png/` uses an auto-disposed Riverpod notifier. It freezes the selection and options for each run, processes one item at a time and shows a single savings report. Cancellation stops between batch items and keeps completed exports.

Each standard tool follows `Pick → Options → Preview → Export`: `FileDropZone`, tool controls, reduced preview job (media_kit for video playback), then `ExportBottomSheet` and progress/cancel UI. Screen Record and Video Studio have specialized flows documented separately.
