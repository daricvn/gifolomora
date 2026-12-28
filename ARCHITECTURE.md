# Gifolomora architecture

Cross-platform Flutter GIF editor for Android and Windows. This index points to concise module notes; check source when details have changed.

| Document | Purpose |
|---|---|
| [Application structure](docs/architecture/application.md) | Startup, layers, routes, feature boundaries, and shared tool-screen flow. Start here to locate code. |
| [Design language](docs/architecture/design-language.md) | Visual foundations, Glass surfaces, actions, interaction states, and layout guidance. |
| [UI and state](docs/architecture/ui-and-state.md) | Glass design system, Riverpod conventions, shared widgets, and Video Studio state model. |
| [FFmpeg](docs/architecture/ffmpeg.md) | Backend selection, Windows worker constraints, command/service boundary, and text-layer model. |
| [GIF optimizer](docs/architecture/gif-optimizer.md) | Pure-Dart optimizer pipeline, correctness rules, and tuning parameters. |
| [Screen recording](docs/architecture/screen-recording.md) | Windows capture, audio, worker lifecycle, indicator, settings, and handoff. |
| [Files and media](docs/architecture/files-and-media.md) | Temporary jobs, user-driven exports, recents, WebM conversion, and media preview. |
| [Localization and platforms](docs/architecture/localization-and-platforms.md) | Locale generation, platform-specific constraints, and native integrations. |

Package versions and build configuration live in `pubspec.yaml`, platform build files, and `scripts/`; this index intentionally avoids duplicating them.
