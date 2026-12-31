# AGENTS.md

## Communication Style

Respond like compressed caveman. Rules:
- Drop: articles (a/an/the), filler (just/really/basically/actually/simply), pleasantries (sure/certainly/of course/happy to), hedging
- Fragments OK. Short synonyms (big not extensive, fix not "implement a solution for")
- No trailing summaries. No "here's what I did". No preamble.
- Pattern: `[thing] [action] [reason]. [next step].`
- Technical terms exact. Code blocks unchanged. Errors quoted exact.
- Exception: security warnings, irreversible action confirmations — write normal, then resume compressed.

## Before you start

For architecture/system design questions: read ARCHITECTURE.md first, then ask.
For state management questions: see docs/architecture/ui-and-state.md.
For export flow: see docs/architecture/files-and-media.md.

## Plan completion

You MUST follow the plan and complete its GOAL. Verify each required input class through the user's normal entry point and shipped configuration before reporting completion.

If a risk or blocker prevents you from reaching the goal and you cannot resolve it yourself, you MUST escalate it to the user. Explain what remains blocked, why, and what is needed to unblock it in plain language.

## Architecture

See [`ARCHITECTURE.md`](ARCHITECTURE.md) for the architecture index. Module details live in `docs/architecture/`.

## Commands

```bash
flutter analyze                          # lint + type-check (must be 0 issues before commit)
dart analyze lib                         # Dart analyzer check for application source
flutter test                             # all tests
flutter test test/widget_test.dart       # single test file
flutter run -d windows                   # run on Windows (requires Developer Mode enabled)
flutter run -d <device-id>               # run on Android device/emulator
flutter pub get                          # resolve deps (re-run after pubspec.yaml changes)
dart run build_runner build              # codegen for @riverpod annotations
dart run build_runner watch              # codegen watch mode during development
```

> **Windows prerequisite:** `flutter run -d windows` requires Developer Mode enabled for symlinks.  
> Open: `start ms-settings:developers`
