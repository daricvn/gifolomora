# Design language

Gifolomora pairs a dark navy canvas with violet-to-cyan actions and restrained glass surfaces. Effects create atmosphere and hierarchy; media, settings, and next actions stay clear.

Use this as a guide for new and revised screens. Existing theme tokens and shared widgets define implementation details.

## Foundation

- Keep the app dark. `GradientScaffold` supplies the navy gradient, slow ambient color, and subtle noise.
- Use `AppColors.accentA` (violet) and `accentB` (cyan) for primary actions. `accentC` (magenta) is a supporting accent.
- Use `textHi` for primary content and `textLo` for supporting copy. Keep readable contrast over translucent surfaces.
- Use Inter and the hierarchy in `AppTheme`: screen titles around 20 px, section titles around 16 px, body around 14 px, and supporting labels around 12–13 px. Let localization and available width guide adjustments.

Tokens live in `lib/core/theme/`.

## Surfaces and actions

- Use `GlassContainer` for grouped surfaces such as option panels, file summaries, progress, and dialogs. It provides tint, stroke, shadow, rounded clipping, and optional blur.
- Keep blur sparse; avoid nested blur and blurred rows in scrolling lists. Use `GlassCard(flat: true)` for repeated cards in scroll views.
- Follow nearby corner shapes: general glass defaults to 24 px, cards to 12 px, and buttons commonly use 12–16 px. Use spacing steps around 8, 12, 16, 20, and 24 px.
- Make the main available action visually dominant with the violet-to-cyan gradient, white semibold text, and a clear label. Use a quiet glass fill and muted text when disabled.
- Use `GlassButton` for compact and modal actions. Use glass cards, chips, and clear selected states for secondary choices.

## Screen and interaction patterns

- Use `GradientScaffold` and `GlassAppBar` for standard tool screens. Keep route actions at the trailing edge and preserve desktop window controls.
- Organize tool content into scannable groups with consistent outer gutters, commonly 16 px. Let content scroll and account for safe areas, keyboard insets, and fixed bottom actions.
- Keep drag targets visible and show a clear hover or drop state. Identify selected files or counts in the screen.
- Show loading, cancellation, empty, error, and completion states beside the work they describe. Pair status color with text or an icon.
- Use glass dialogs for decisions and short interruptions; use floating toasts for brief feedback. Keep dialog copy short and actions predictable.
- Keep micro-interactions restrained; card and control transitions commonly use 100–150 ms. Reserve longer motion for ambient background and purposeful screen transitions.

## Adaptation and access

- On narrow screens, keep controls readable and allow content to scroll. On wider windows, use space for useful parallel content while keeping control groups bounded.
- Support long translations and larger text with flexible layouts such as `Wrap` and `Expanded`; avoid fixed text widths.
- Give icon-only controls semantic labels or tooltips. Make focus, hover, pressed, selected, disabled, and busy states clear; hover must not be the only way to discover an action.

## Source map

| Concern | Source |
|---|---|
| Colors, gradients, and Material theme | `lib/core/theme/` |
| Glass surfaces, cards, buttons, and dialogs | `lib/core/widgets/glass/` |
| Scaffold and ambient background | `lib/core/widgets/common/gradient_scaffold.dart` |
| Toast feedback | `lib/core/widgets/common/app_toast.dart` |

