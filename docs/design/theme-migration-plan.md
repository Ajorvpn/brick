# Theme Migration Plan — Preview Theme → Flutter App (Draft for Human Approval)

**Status:** Draft plan only — no production code changed in this task.
**Date:** 2026-12-19
**Source design:** `/tmp/brick-preview/index.html` (browser mockup, 392×844 dark phone frame)
**Target:** `apps/mobile` + `packages/ui_theme` (currently "Obsidian Glass & Brick Ember")

---

## 1. Purpose

The browser mockup defines a new visual language for the product (Home, Servers, dock).
This plan lists what it takes to replace the current Flutter theme with it **without
changing behaviour, state truth, security, localization or accessibility contracts**, and
without losing the screens that the mockup does not cover yet (Settings, Logs,
Onboarding, Add Server/Subscription, disclosure sheet).

The mockup is **not** a token swap. It changes layout, typography scale, radii, motion,
icons and component shapes. The work is a design-system replacement plus screen rebuilds,
not a palette edit.

---

## 2. Current State (verified facts)

### 2.1 Preview mockup

- Single self-contained HTML file, dark only (no light mode).
- Surfaces: body `#16161a`, scene gradient `#212128 → #1b1b21 → #18181d`,
  cards `#282830`, dock `#27272f`, auto card `#2b2b33`, muted text `#8a8a91`,
  ember `#f97316`, amber `#f59e0b`, emerald `#10b981`.
- Per-state tokens (`--card-glow`, `--card-ink`, `--card-ink-soft`, `--chip-bg`,
  `--chip-dot`) for three states: disconnected, connecting, connected.
- Fonts: Inter (UI) + JetBrains Mono (city, timer, section labels, subtitle).
  Weights used: 400/500/600/700. Sizes include 53, 46, 44, 31, 18, 17, 14, 13, 12.
- Icons: 11 Lucide SVGs in `/tmp/brick-preview/icons/` (power, house, settings, wifi,
  signal, battery, search, chevron-right, check, globe, zap, server).
- Flags: 4 round SVG flags in `/tmp/brick-preview/flags/` (sg, jp, de, us) + 4 places.
- Screens: Home (heading, dial, timer, location carousel + stop button, dock) and
  Servers (title, state subtitle, search pill, Smart Auto card, section header with
  count, rows with flag/name/hint/check-or-chevron, empty state). Settings is a stub
  toast ("comes later").
- Layout uses absolute positioning against a fixed 392×844 frame.
- Motion: state glow crossfade (0.75s), card tint crossfade (0.55s), press scale (0.22s),
  city swap (0.34s), ripple (0.6s), connecting pulse (1.4–1.5s), connected breathe (5s),
  reduced-motion media query present.
- Accessibility gaps in the mockup: 13px hint text, stop button 43px, check circle 26px,
  weight 600, muted text contrast not verified yet.

### 2.2 Current Flutter app

- `packages/ui_theme`: `BrickPalette`, `BrickSemanticColors` (ThemeExtension, dark +
  light), `BrickTheme`, `BrickSpacing`, `BrickRadius`, `BrickMotion`, `BrickTypography`
  (Vazirmatn primary + Inter fallback, JetBrains Mono, 4-size scale: 28/18/14/12;
  `uiStyle`, `monoMetricLarge`, `monoMetric`, `monoLog`), `BrickIcons` (subsetted
  Material Symbols Rounded + Filled).
- Widgets: `BrickGlassCard`, `BrickPowerOrb` (164dp, 7 states), `BrickProtocolPill`,
  `BrickSectionHeader`, `BrickStatusDot`, `BrickTelemetryCard`, `BrickSkeletonBox`,
  `BrickEmblemPlaceholder`.
- Screens and widgets that use the theme: Home, Servers (+ `ServerProfileTile`,
  `BrokenServerTile`, `UpdateServersDisclosureSheet`), Settings, LiveLogs, Onboarding,
  AddServer, AddSubscription, AppShell dock, `ConnectionStateBadge`,
  `ThroughputReadout`, `SessionInfoPanel`.
- Functional states beyond the mockup: 7 connection states (disconnected, connecting,
  connected, reconnecting, disconnecting, error, kill-switch), Smart Auto vs country
  target, per-country `urltest` pools, loading/empty/error states, broken servers,
  subscription strip, built-in directory sync banner, persisted prefs, onboarding gate.
- Localisation: EN + FA (RTL), every string via `.tr()`; EN↔FA parity is enforced by test.
- Test contracts that will be affected: `phase11_ui_ux_closeout_test.dart`,
  `p11_t5_accessibility_audit_test.dart`, `p11_t5_fonts_and_reduced_motion_test.dart`,
  `packages/ui_theme/test/*` (5 files), plus screen suites that assert current widgets,
  sizes, colors and ValueKeys.
- Working tree currently has uncommitted changes from the earlier pass (Vazirmatn,
  Material Symbols, green connected orb, Servers redesign). This must be committed by
  the human as a baseline before the migration, or some of it will be overwritten.

---

## 3. What "Same as the Mockup" Requires (Gap Analysis)

### 3.1 Things the mockup cannot be copied literally

| Mockup | Real app | Required adaptation |
|---|---|---|
| Fixed 392×844, absolute pixel offsets | Phones from 360×640, 1.5x/2.0x text scale | Responsive vertical layout; no absolute-positioned screen body |
| Dark only | Light + dark + system mode, tests in both | Light-mode decision (3.2) |
| English LTR only | EN + FA RTL, all strings localised | RTL mirroring + FA typography + new translation keys |
| Inter for Latin, JetBrains Mono for city/timer | Vazirmatn primary, Inter fallback, mono has no Persian glyphs | Persian uses Vazirmatn; mono only for Latin/numeric islands |
| Weight 600, 13px text | Contract forbids `w600` and `13sp` | Map 600 → 500 or 700; 13 → 12 or 14 |
| 11 Lucide icons | ~70 `BrickIcons` entries across the app | Full Lucide icon set for every screen |
| Emoji-free round SVG flags | Country codes + emoji/monogram badges | Flag asset pipeline or keep country badges |
| 3 states | 7 states | Visual mapping for all 7 states |
| No throughput, session info, kill-switch banner | Present on Home and asserted by tests | Placement decision in the new Home layout |
| No loading / empty / error visuals | Present on both screens | New skeleton and empty/error components |
| Dock has no blur | Frosted dock is a tested contract | Replace dock contract deliberately |
| Stop button 43px, check 26px, 13px hint | 48dp minimum touch target, AA contrast | Enlarge hit areas, verify contrast |

### 3.2 Open Decisions (need human answers before coding)

1. **Light mode.** Mockup is dark only. Options: (a) new theme ships dark only and the
   Appearance/Theme setting is removed or disabled; (b) define a new light palette in the
   same language so system/light/dark keeps working. Recommendation: (b), because the
   existing preference, dialogs and tests depend on it.
2. **Persian typography.** The hero heading and city name use Inter/JetBrains Mono in the
   mockup. Persian glyphs will render in Vazirmatn. Confirm this is acceptable, and
   approve the FA copy/line lengths for the 53px heading (it is long in Persian).
3. **Icons.** Recommended: generate a subsetted Lucide icon font (same pipeline as the
   current Material Symbols subset, `/tmp/build_icons.py`) and keep `BrickIcons` as the
   only icon API, with license notice (Lucide is ISC). Alternative: add `flutter_svg` as
   a new dependency and ship SVGs; this needs a supply-chain audit first.
4. **Flags.** Mockup uses round SVG flags. Options: bundle a permissively licensed flag
   set (license audit required), generate round PNGs for the 8 feed countries, or keep the
   current country-code monograms. Recommendation: bundled SVG/PNG flags for known
   countries with monogram fallback for unknown.
5. **Home data on the new cards.** Confirm which live values appear in the new Home:
   duration (mockup), plus where the speed/totals readout and session status go. The
   carousel needs a rule: which countries show, whether Smart Auto is a card, and the
   meaning of the "more" card (proposal: routes to `/servers`).
6. **Switching while connected.** Mockup taps a card to select and disconnect. The app
   has an existing switch/disconnect flow; the new card taps must call the same controller
   path, never local state.
7. **Copy inside the mockup.** Preview has decorative copy ("Connect to / Network",
   "Location", "Available", "Connecting / Time"). Confirm the final EN and FA strings
   before keys are added.
8. **Scope order.** Confirm phased delivery: design system + Home + Servers + dock first
   (screens that have a mockup), then Settings, Logs, Onboarding, entry screens after
   their mockups exist.
9. **Settings.** See Section 5.
10. **Baseline.** Prove/commit the current uncommitted work first (human runs git).

### 3.3 Non-negotiable project standards to keep (from AI_ROLES)

- All code, comments, docs in English; SPDX header on new files.
- No hardcoded user-facing strings; keys in EN and FA with placeholder parity.
- State truth: visual state derives only from engine/safety streams (no optimistic tap).
- 1 Hz rebuild isolation for duration/traffic leaves.
- Preserve every existing `ValueKey`, semantic label and route used by 63 mobile suites.
- `MediaQuery.disableAnimationsOf` honoured by every new animation.
- Touch targets ≥ 48×48 dp; WCAG AA contrast in each mode; no `Colors.white` on accent
  fills (`onAccent`); no `w600`, no `13sp`.
- No new dependency without license + maintenance + transitive audit.
- Tests are updated to the new contract, never deleted, skipped or weakened.
- New governance content goes into a new phase/section; existing Phase 11 statuses stay
  untouched. Docs updated: style guide, ARCHITECTURE, ROADMAP, PROJECT_STATE.
- Agents never run git write commands; task status caps at `Ready for Human Review`.

---

## 4. Target Architecture

### 4.1 `packages/ui_theme` (rewritten internals, stable public role)

- **`brick_colors.dart`** — new `BrickPalette` for the preview theme: screen gradient,
  card, dock, auto card, muted text, ember/amber/emerald, state gradients (idle orange,
  connecting amber, connected emerald), per-state ink and chip tokens, glow RGBs, ring
  borders, stop-button colors. Keep the semantic field names where possible so code
  compiles; add explicit state-token fields for ink/chip/glow instead of hardcoding.
  Provide dark and light sets (pending Decision 1) and `lerp`/`copyWith`.
- **`brick_tokens.dart`** — new radius set (card 31, auto 28, row/pill 25/24, tile 16),
  new spacing rhythm where the mockup differs, new motion set (glow 750ms, tint 550ms,
  press 220ms, city-in 340ms, ripple 600ms, pulse 1400–1500ms, breathe 5s).
- **`brick_typography.dart`** — keep Vazirmatn/Inter/JetBrains Mono and `uiStyle`.
  Replace the 4-size scale with named roles that map the mockup (hero 53→scaled,
  display 44, timer 46, city 31, title 18, body 17/14, label 12) without `13` or `w600`.
  Keep `monoMetric*`/`monoLog` tabular figures.
- **`brick_icons.dart`** — Lucide icon constants (Decision 3). Inventory every icon in
  use today and add the 11 mockup icons (power, house, settings, wifi, signal, battery,
  search, chevron-right, check, globe, zap, server) plus Settings/Logs/Onboarding/
  entry-screen icons.
- **`brick_theme.dart`** — `ThemeData` wired to new tokens (scaffold background, app bar,
  dialogs, buttons, switches, inputs, snackbars) matching the mockup surfaces.
- **Widgets (replace / add):**
  - `brick_power_dial.dart` — 4 concentric rings + 88dp power glyph + state glow + ripple
    + press scale, all motion reduced-motion guarded; exposes all 7 states.
  - `brick_location_card.dart` — 211×203 card with three tint layers, state chip, flag
    circle, "Location" label + city in mono, active/inactive states.
  - `brick_session_timer.dart` — mono timer with state color.
  - `brick_search_field.dart` — search pill.
  - `brick_smart_auto_card.dart` — gradient tile + zap icon + badge.
  - `brick_location_row.dart` — row with flag circle, name, hint, check/chevron.
  - `brick_flag_badge.dart` — round flag with monogram fallback.
  - `brick_glow_layer.dart` — three-layer state glow background.
  - Old widgets (`BrickGlassCard`, `BrickStatusDot`, `BrickSectionHeader`,
    `BrickTelemetryCard`, `BrickSkeletonBox`, `BrickProtocolPill`,
    `BrickEmblemPlaceholder`, `BrickPowerOrb`) — either re-skin to the new language or
    keep temporarily for screens not yet redesigned, then remove. No dead code at the end.
- `pubspec.yaml` (mobile): register icon font + license text; flags assets if chosen.

### 4.2 App layer

| File | Change |
|---|---|
| `lib/main.dart` | System UI overlay style, background color aligned to new theme |
| `lib/core/presentation/widgets/app_shell.dart` | New dock: Home pill, Servers expanding pill, round Settings button; keep routing, keys and tab semantics |
| `lib/features/connection/presentation/screens/home_screen.dart` | Rebuild around heading, glow, dial, timer, carousel; map engine state to all 7 visuals; keep `ValueKey`s and providers |
| `.../widgets/connection_state_badge.dart` | Restyle to the new chip |
| `.../widgets/throughput_readout.dart`, `session_info_panel.dart` | Restyle; placement per Decision 5 |
| `lib/features/servers/presentation/screens/servers_screen.dart` | Rebuild header, search pill, Smart Auto, section label, rows, empty state; keep Update Servers, sync banner, subscription strip, broken servers, disclosure sheet |
| `.../widgets/server_profile_tile.dart`, `update_servers_disclosure_sheet.dart` | Restyle to new cards/rows |
| `lib/features/settings/presentation/screens/settings_screen.dart` | R7 — see Section 5 |
| `lib/features/settings/presentation/screens/live_logs_screen.dart` | R8 restyle |
| `lib/features/onboarding/presentation/screens/onboarding_screen.dart` | R8 restyle |
| `lib/features/connection/presentation/screens/{add_server,add_subscription}_screen.dart` | R8 restyle |
| `assets/translations/en.json`, `fa.json` | New keys for new copy; parity test must pass |
| `assets/fonts/*`, `assets/flags/*` (if approved) | New assets + license notices |
| `android/app/src/main/res/...` splash | Match new background color |
| `docs/design/style-guide.md`, new closeout report | New theme spec and verification ledger |
| `AI_ROLES/ARCHITECTURE.md`, `ROADMAP.md`, `PROJECT_STATE.md` | New phase/section; Phase 11 entries untouched |
| Tests | See Section 6 |

---

## 5. Settings: How to Handle a Screen with No Mockup Yet

This is the answer to the specific question: the app already has a working Settings
screen (Connection & Resilience / Appearance & Language / Diagnostics & About, with 10
rows, dialogs and a bottom sheet). The new mockup only has a stub Settings button.

Recommended method:

1. **Do not remove or break Settings.** Its providers, dialogs, keys and tests stay
   intact. The dock's round Settings button routes to it exactly like today.
2. **First, define the Settings design inside the same mockup** (the mockup is the design
   contract): large page title, mono subtitle, dark grouped cards or stacked rows in the
   new card style, Lucide icons, the same pill/row language as Servers, new-style
   bottom sheets instead of Material dialogs, and a clear active/back state for the dock
   on the Settings page. Until that mockup exists, Settings is out of scope for visual
   changes.
3. **In code, split the work in two layers** so the missing design never blocks Home and
   Servers:
   - Phase A (with the design-system work): make the old primitives used by Settings
     (`BrickGlassCard`, `BrickSectionHeader`, buttons, switches, dialogs) compile and
     behave under the new tokens. Either re-skin them or wrap the new card primitive
     behind the same names. Result: Settings is functional and not broken, using the new
     palette, while Home/Servers already use the new layout widgets.
   - Phase B (after the Settings mockup is approved): rebuild Settings visuals with the
     new widgets, keep every `ValueKey`, provider binding, `.tr()` key and dialog flow,
     and update the Settings tests to the new visuals.
4. **Theme row depends on Decision 1** (dark-only or dark+light). If dark-only, that row
   and its dialog copy must change; this is a product decision, not a code detail.
5. **Same pattern for every screen without a mockup** (LiveLogs, Onboarding, Add Server,
   Add Subscription, Disclosure sheet): mockup first, then restyle in a
   dedicated task; in the meantime they keep working through the compatibility wrappers.

---

## 6. Test and Governance Impact

### 6.1 Tests that must be updated (to the new contract, not weakened)

- `packages/ui_theme/test/*`: palette/contrast math, radii, typography sizes, orb/widget
  behaviour, reduced motion, gradient-vs-color guard.
- `apps/mobile/test/phase11_ui_ux_closeout_test.dart`: source guard list (still no
  `w600`, no `13sp`, no `Colors.white` fills), font/asset list (new icon font and
  licenses), widget-deliverable list.
- `p11_t5_accessibility_audit_test.dart`: dock layout/size assertions, contrast checks,
  overflow at 1.5x/2.0x, RTL, semantics labels.
- `p11_t5_fonts_and_reduced_motion_test.dart`: font asset list and total size ceiling
  (new icon font adds bytes), reduced-motion settle.
- `p11_t2_servers_screen_test.dart`, `p11_t3_home_screen_test.dart`,
  `p11_t3_connection_widgets_test.dart`, `p11_t6_micro_interactions_test.dart`,
  `p11_t4_settings_screen_test.dart`, `app_shell_test.dart`, `servers_screen_test.dart`,
  `server_tile_and_disclosure_test.dart`, localization suites: finders and expected
  widgets/keys that change with the new layout.
- New closeout test for the new theme: token/contrast table, no forbidden values,
  reduced motion for all new animated widgets, all 7 states, 1 Hz isolation, RTL.

### 6.2 New strings to add (EN + FA, parity enforced)

Hero heading, location label, chip text, timer labels, section labels, search
placeholder, Smart Auto subtitle/badge, row hint, empty state, toast/feedback strings
that the mockup shows but the app does not have yet.

### 6.3 Governance

- Add a new roadmap phase/section (name needs approval, e.g. `P14` "Preview Theme
  Migration") with tasks R0–R9; do not edit Phase 11 statuses or the P11 closeout facts.
- Update `docs/design/style-guide.md` to describe the new identity after approval; keep
  the old guide until the switch is complete.
- Record the architectural decision (new theme replaces "Obsidian Glass & Brick Ember")
  in `ARCHITECTURE.md` and update `PROJECT_STATE.md` at the end of each task.

---

## 7. Proposed Task Breakdown (draft)

| Task | Deliverable | Gate |
|---|---|---|
| R0 | Decisions 1–10 answered; mockup + assets copied into repo as a reference/spec; current work committed by human | Human approval |
| R1 | Icon + flag asset pipeline (Lucide subset font, licenses, inventory of every icon) | Build + license test |
| R2 | New tokens, palette (dark + light), typography roles, radii, motion, ThemeData | ui_theme tests green |
| R3 | New ui_theme widgets (dial, rings, glow, timer, location card, search pill, smart auto, row, flag) with reduced motion + semantics | Widget tests green |
| R4 | Home rebuild: all 7 states, location target mapping, resolved country, timer, telemetry placement, loading/empty/error | Home + a11y + isolation tests |
| R5 | Servers rebuild: header, search, Smart Auto, rows, active state, update/disclosure, subscriptions, broken servers | Servers + E2E tests |
| R6 | Dock, splash, system UI, shell | Shell + a11y + RTL tests |
| R7 | Settings redesign after its mockup | Settings tests |
| R8 | Logs, Onboarding, Add Server/Subscription, disclosure sheet after their mockups | Screen tests |
| R9 | Closeout: contract suite, style guide, architecture, roadmap, state, device walkthrough | Human review |

Each task follows `DEFINITION_OF_DONE.md`: `dart format`, `flutter analyze`, relevant
tests, self-review, final report, status capped at `Ready for Human Review`.

---

## 8. Risks

- **Visual drift from the mockup** if responsive conversion, Vazirmatn fallback or the
  w600/13px replacements are not reviewed side by side. Mitigation: a checklist per
  screen against the mockup and a Pixel/phone screenshot comparison on a real device.
- **RTL layout issues** in the carousel, timer row, dock and stop button that the LTR
  mockup hides.
- **Test debt**: many Phase 11 tests freeze the old layout; each must be updated with a
  clear reason, and the new suite must cover the same guarantees.
- **Asset weight**: new icon font and flags add to the APK; the existing 5 MB font
  ceiling test needs a reviewed update.
- **Half-themed screens** during migration if Settings/Logs/Onboarding are delayed.
  Mitigation: compatibility wrappers so every screen uses the new palette from R2.
- **Settings has no mockup**: the biggest open design gap; treated as R7 and blocked on
  a Settings mockup by design.
