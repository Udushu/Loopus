# Handover: implement the "Field guide" interface in SwiftUI

Status: implemented on branch `phase-0/field-guide-build` (one commit per §8 step), waiting for CI. Owner approved the direction on 2026-12-13. See §11.
Audience: the next coding agent. Read this file, then the sources below, before you change code.

## 1. Sources of truth (read in this order)

| File | What it gives you | Authority |
|---|---|---|
| `AGENTS.md` | Invariants: read-only, privacy, data correctness, current phase | Overrides everything below |
| `SPECIFICATION.md` | Screen requirements (§2), metrics (§6), phases (§9) | Product source of truth |
| `docs/adr/0003-configurable-in-range-and-tight-range.md` | Standard bands fixed; "your range" and "your tight range" | Accepted decision |
| `DESIGN.md` | Tokens (light, dark, five palettes), type ramp, components, named rules | Visual source of truth |
| `.impeccable/design.json` | Same tokens as data, including all palette values | Machine-readable copy of DESIGN.md |
| `mocks/screens.html` | Ten approved screens. Open in a browser and use the review bar to switch Light/Dark and Palette | Visual reference only |
| `PRODUCT.md` | Users, jobs, voice, principles | Product intent |

Rules for using the mock:
- The mock is a **picture**, not data. Never copy its numbers (94.2 %, 24.6 U, and so on) into the app. All values come from `DemoStore` or `AnalyticsCore`.
- Where the mock and `SPECIFICATION.md` or an ADR disagree, the spec or ADR wins. Known disagreements are listed in §9.
- Where the mock shows a feature that belongs to a later phase, build only what §3 allows.

## 2. Invariants that this work must keep

- No network code. The project is in **Phase 0**. Do not start Phase 1 (real Nightscout connection). The Connect sheet and the "Connect Nightscout" button are visual only, or are left out (see §3).
- The UI never computes clinical statistics. It calls `AnalyticsCore`. If a metric does not exist in `AnalyticsCore`, the UI does not show it.
- Missing data is never zero. Unavailable values show "—" with the word "unavailable" (or the existing explicit texts).
- Glucose stays in mg/dL. Convert only for display with `GlucoseValue.formatted(in:)`.
- Forecasts are dashed and labelled "Loop forecast". Never style a forecast like a measurement.
- Freshness labels are display only. Keep the text "Display only, not an alarm" on the freshness line when it shows (§7.1).
- Demo data must stay labelled as synthetic on every screen (see §6.1, demo marker).
- Colour never carries meaning alone. Every colour has a label, an icon, a pattern or a position.
- Keep these accessibility identifiers and texts, because `UITests/DemoScreenshotTests.swift` uses them: `demoBadge`, `currentGlucose`, `freshness`, `glucoseChart`, `unitPicker`, `demoStateMenu`, `bandsUnavailable`, "No glucose data", "No readings in this range", and the five tab names.

## 3. Scope by phase

| Area | Build now (Phase 0) | Later |
|---|---|---|
| Design tokens, palettes, appearance | Yes, all of it | — |
| Live (screens 1–3) | Full redesign on demo data | Treatment markers from real data: Phase 1 |
| First launch (screen 4) | Yes, with "Explore with synthetic data" only. Show "Connect Nightscout" disabled with the footnote "Available in a later build", or leave it out | Working connect: Phase 1 |
| Reports (screen 5) | Restyle what exists: window, coverage strip, standard band bar and rows from `SampleBandSummary` (24 h). Keep the footer saying it is sample-weighted demo data | Duration-weighted metrics, "Your ranges" metrics, stats strip, AGP, 1d–90d windows: Phase 2 |
| Insulin (screen 6) | Restyle the placeholder in the new visual language | Real content: Phase 3 (§7.4) |
| Analysis (screen 7) | Restyle the placeholder | Real content: Phase 4 |
| Settings (screen 8) | Display group: unit, time zone, your range, your tight range, freshness labels (read-only display of 10/15 min), Appearance, Palette. Demo group. Privacy text. About with the app icon | Nightscout and Data groups: Phase 1–2 |
| Palette picker (screen 9) | Yes, all of it | — |
| Connect sheet (screen 10) | No | Phase 1 |

Do not show controls for options that do nothing. For example, the Reports segmented control shows only the windows that `AnalyticsCore` can compute today.

## 4. Architecture

### 4.1 New library `DesignSystem` (pure Swift)
Add a fourth library to `Packages/Package.swift`: `DesignSystem`, depending on nothing (Foundation only). It must not import SwiftUI or UIKit, so that `swift test` on Linux can test it. Record this in **ADR 0004** (ADR 0001 defines the package layout).

Contents:
- `RGB` (hex string to sRGB components) and `contrastRatio(_:_:)` using WCAG 2.x relative luminance.
- `PaletteID: String, CaseIterable, Codable` with cases `sage` (default), `harbour`, `heather`, `dune`, `graphite`.
- `PaletteTokens` with `light` and `dark` `TokenSet`s. A `TokenSet` has: `ground`, `plate`, `ink`, `ink2`, `hair`, `accent`, `accentSoft`, `range`, `tight`.
- `GlucoseMeaningTokens` (fixed, the same in every palette): `low`, `lowWash`, `high`, `highWash`, each with light and dark values.
- Copy the values exactly from the `PALETTES` list in `mocks/screens.html` (also in `.impeccable/design.json` → `extensions.palettes.options`). The Sage values must equal the DESIGN.md frontmatter.

Tests (`Packages/DesignSystemTests`):
- For every palette and both modes: `ink2` and `accent` reach at least 4.5:1 on `ground` and on `plate`; `ink` reaches at least 7:1 on `ground`.
- `tight` differs from `range`, and `range` differs from `ground` (ratio > 1.05), so the two range tints stay visible.
- Low and high values are identical across palettes.
- Default palette is `sage`.

### 4.2 App-side theme
In `App/Theme/`:
- `Theme`: maps the `DesignSystem` tokens to SwiftUI `Color`s. Use dynamic colours (`Color(UIColor { traits in … })`) so each token resolves to light or dark from the current trait collection.
- Provide the theme through the environment: `@Environment(\.theme)`. Views never use `.green`, `.blue`, `.purple`, `.orange`, `.red`, `.yellow` or other system colours for content. Replace every current use (`FreshnessLabel`, `GlucoseChart`, `BandRow`, `DemoBadge`, `StatCard`).
- Settings storage: `@AppStorage("appearance")` with values `system`, `light`, `dark` (default `system`), and `@AppStorage("palette")` with a `PaletteID` raw value (default `sage`). These are display preferences and may live in UserDefaults. Nothing secret goes there.
- `LoopusApp` applies `preferredColorScheme` from the appearance setting. The UI test launch arguments `-UITestLightMode` and `-UITestDarkMode` still win. Add `-UITestPalette <id>` so tests can force a palette.
- Set `.tint(theme.accent)` at the root so native controls (toggles, pickers, links, the selected tab) use the palette accent.

### 4.3 User ranges (ADR 0003)
- Add `UserRange` to `Domain`: `lower` and `upper` as `GlucoseValue` (mg/dL), with `contains(_:)` and `isInside(_ other: UserRange)`. Defaults: in range 70–180 mg/dL, tight range 70–140 mg/dL. Add unit tests.
- Store both in `@AppStorage` as mg/dL Doubles. Settings rejects a tight range that is not inside the in range, with an inline message (no alert).
- Phase 0 uses the ranges only for chart shading. The time-in-range metrics for them are Phase 2 (`AnalyticsCore`).

## 5. Visual language (summary; DESIGN.md has the details)

- **Ground and plate:** screen background is `ground`; grouped lists and sheets use `plate`. No shadowed cards. Replace `StatCard` backgrounds with ruled strips.
- **Hairlines:** one-pixel (`1 / displayScale`) rules in `hair` divide content.
- **Type:** SF Pro, Dynamic Type everywhere. Map the CSS weights to SwiftUI: 200 → `.thin`, 400 → `.regular`, 600 → `.semibold`, 700 → `.bold`.
  - Numeral (current glucose): 96 pt `.thin`, tracking −0.045 em, tabular figures. Scale it with `@ScaledMetric(relativeTo: .largeTitle)` and cap it so that at the largest accessibility sizes it wraps the unit below instead of truncating.
  - Big number (Insulin, summary screens): 56 pt `.thin`.
  - Strip value: `.title2` regular, tabular figures. Plate label: `.caption2` (11 pt) `.semibold`, uppercase, tracking +0.08 em, colour `ink2`.
  - Body, subheadline and footnote use the system text styles.
- **Accent:** `accent` for the freshness ring, the selected tab, navigation buttons, action rows and toggles. Do not fill large areas with it.
- **Glucose meaning:** `low` and `high` only for low/high bands, warnings and errors, always with a label or hatching.
- **Missing data:** diagonal hatching (45°, 1 pt lines, 4 pt spacing, `ink2` at about 35 % opacity) plus a text label.

## 6. Components

### 6.1 Demo marker (keeps `demoBadge`)
The mock omits it, but the app must keep it. Replace the yellow capsule with a quiet plate-label line under the navigation title: "DEMO · SYNTHETIC DATA, NOT A REAL PERSON", plate-label style in `ink2`, with an outlined 4 pt-radius border in `hair`. Keep `accessibilityIdentifier("demoBadge")`.

### 6.2 Freshness ring
- Size 68 × 68 pt (scale with Dynamic Type up to 1.3×). Radius 29 pt in a 68 pt box.
- An arc in `accent`, with an open gap taken from the logo. Angles are measured clockwise from 3 o'clock (SwiftUI and SVG both have y pointing down). The gap is centred at 215°, which is the upper left (about 10 o'clock).
- Gap size and stroke by `Freshness` (from `FreshnessPolicy`):
  - `.current`: gap 48°, stroke 3.5 pt, trend arrow inside (an `ink` arrow at the trend angle; use the `GlucoseTrend` direction).
  - `.warning` (≥ 10 min): gap 95°, stroke 3.5 pt, trend arrow inside.
  - `.stale` (≥ 15 min): gap 150°, stroke 2 pt, dashed (3, 4), and the age text ("23m") in place of the arrow. No trend arrow.
  - `.noData`: no ring; show the existing "No glucose data" header.
- Decorative for VoiceOver (`accessibilityHidden(true)`). The header's combined label already says the trend and age.

### 6.3 Live chart (Swift Charts)
- Plot height 120 pt, with the lanes below it and no label lane above (ADR 0006). Right-side y labels only at your range limits, your tight range upper limit and 13.9 mmol/L (250 mg/dL), in the current unit.
- Shading: full-width `RectangleMark` for your range in `range`, and your tight range in `tight` drawn on top.
- Observed line: `ink`, 1.8 pt, solid, one series per `ContinuousSegment`, so gaps stay open.
- Gaps: a hatched rectangle over the gap interval. Swift Charts has no pattern fill, so draw it in `chartOverlay` with `Canvas`, using `ChartProxy.position(forX:)` for the gap edges. Label it "NO DATA 35 MIN" with a leader into the marker lane.
- Forecast: `ink`, 1.4 pt, dashed (3, 3), starting at the latest reading. No label on the chart: the Eventual cell gives the last forecast value. The forecast is drawn up to half the window past now, so it never takes more than a third of the plot width (ADR 0006).
- Under the plot, in this order: hour labels, treatment markers, basal panel. The hour labels touch both the plot and the markers.
- Live has no title bar. Problems (offline, failed refresh, stale reading) are notes at the top of the content; the normal state says nothing.
- Latest reading: a filled `ink` dot, ringed in `ground`, without a label: the header states it.
- Only gaps have leader labels, two at most. Labels use plate-label style with a 1 px `ink` leader line.
- X axis: whole-hour ticks only, labelled "04", "05", and so on, in `ink2`.
- Legend under the chart: Observed, Loop forecast, Range a–b, Tight a–b, each with its line or swatch, `nowrap` items.
- Keep `accessibilityIdentifier("glucoseChart")` and the existing accessibility summary. Add the range limits to the summary.
- Meal and bolus markers (triangles in the marker lane) only when the store provides treatment events. The demo store has none now. Do not invent them in the view.

### 6.3a Live follow-up (ADR 0006, mock `mocks/live-followup.html`)
- **Range status line** under the numeral, above the trend line: `.subheadline` semibold, an SF Symbol (`arrow.up.to.line` high, `arrow.down.to.line` low) and words from `RangeStatus`. Colour `high` or `low`. Very low and very high add a `lowWash` or `highWash` background with a 4 pt radius. In range: "In your range (a–b)" in `ink2` medium, no icon. Hidden when stale. The numeral stays `ink` (the owner chose the ink numeral).
- **Concise chart** (`SettingsKey.conciseChart`, off by default): no `ChartLegend` and no gap leader labels; the gap hatching and the accessibility summary stay. UI tests force it with `-UITestConciseChart`.
- **Basal panel** (PR C): under the plot, same x scale, own U/h scale (0 at the floor, labelled at the right). Temp basals set by Loop: stepped area, `ink` at about 13 % with a 1.2 pt `ink` edge. Scheduled: dashed (2, 2.5) `ink2` step line. Own plate label "Basal U/h · set by Loop ···· Scheduled". Suspensions hatched across the lane. No rate labels on steps; a tap outlines the step in `accent` and uses the same detail line as the markers. As built (50 pt), it sits under the hour labels and above the marker lane; the scale grows past 2 U/h only when a rate needs it.
- **Treatment markers** (PR B): a lane under the hour labels on the plot’s time axis (34 pt; the mock drew them inside the plot foot, but a real lane under Swift Charts keeps taps reliable and labels off the glucose line). Row 1: carbs △ (`ground` fill, `ink` edge) with "45 g". Row 2: manual bolus ▼ (`ink`) with "4.0 U", unknown type ▽ (outlined), automatic boluses as short `ink2` ticks without labels. Labels that would collide are skipped. A tap rings the marker in `accent` and shows one detail line under the lanes, between hairlines: "Bolus 4.0 U · manual" and "07:08 · uploaded by Loop"; tap it to close. The legend adds Carbs, Bolus and Automatic bolus when markers are shown.
- **Reading dots** (`SettingsKey.readingDots`, on by default): `ink` dots of about 4 pt on each reading in the 3 h view only, with a 1.2 pt line.
- **High and low values** (`SettingsKey.highLowValues`, on by default): `.caption2` semibold `ink` numbers, 5 pt above the highest and below the lowest reading, no leader line, kept inside the plot.
- **Glucose scale** (`SettingsKey.chartScale`, auto by default): auto, 2–16 or 2–22 mmol/L. No custom scale. A fixed scale stretches for values past it. Axis labels closer than about 14 pt are left out.
- **Time axis** (`SettingsKey.chartTime`, clock by default): clock hours, or hours from the current reading ("−3h", "0", "+1h"). On a stale reading 0 is now.
- **Key rows** for Basal, Loop target and Profile: one line each. A 92 pt plate-label column, the value in `.subheadline` semibold, and beside it a `.footnote` detail in `ink2` ("until 6:44 · scheduled 0.25", "scheduled", "override · until 7:30 PM"). The detail drops below the value when it does not fit, and the label stacks on top at accessibility sizes. VoiceOver gets the full wording with the source.

### 6.4 Ruled strip
A grid of two to four equal columns, a hairline above and below, vertical hairlines between columns. Each cell: plate label, value with a smaller unit in `ink2`, and a footnote line (for example "negative is valid", "27 min old", "unavailable"). The first column has no leading padding; other cells have 12 pt. 11 pt vertical padding. Combine each cell for VoiceOver ("IOB, minus 0.15 units, negative is valid").

### 6.5 Note (status, offline, error)
A hairline above, a 20 pt icon, a bold subheadline line and a footnote. No box or fill. Icon colour: `high` for warnings and offline, `low` for errors.

### 6.6 Native controls
- Segmented controls: system `Picker(.segmented)`. Do not restyle beyond tint.
- Settings: `Form` with inset grouped style. Row values in `ink2` with the system disclosure chevron. The destructive row uses `low`.
- Tab bar: system `TabView`. Selected tint is `accent`. Use SF Symbols close to the mock's icons: `waveform.path.ecg` (Live), `chart.bar` (Reports), `drop` (Insulin), `magnifyingglass` (Analysis), `slider.horizontal.3` (Settings).

### 6.7 Band bar and band rows (Reports)
- A horizontal bar 22 pt high, divided by band fraction, from very low on the left to very high on the right.
  - Low and very low: `lowWash` fill with `low` hatching. Very low uses denser hatching.
  - In range: `range` fill with an `ink` outline.
  - High and very high: `highWash` fill with `high` hatching. Very high uses denser hatching.
- Rows: a 14 pt swatch with the same pattern, band name and limits, the percentage (in-range row bold) and the duration. When the summary is empty, keep the existing "Unavailable" text and `bandsUnavailable`.

## 7. Screens

### 7.1 Live (mock screens 1–3)
Order, top to bottom, all in the first viewport on an iPhone 15/16/17 at the default text size:
1. Toolbar: the demo state menu in demo mode (keep `demoStateMenu`). No refresh button (ADR 0006): pull to refresh, and a VoiceOver "Refresh" action on the current-glucose header. Large title "Live". Demo marker.
2. Offline or stale note (§6.5), only in those states. Offline text: "Offline, showing saved data" plus the last sync time.
3. Header row: numeral + unit on the left, freshness ring on the right. When stale, strike through the numeral (keep the current `strikethrough`).
3a. Range status line (§6.3a), not when stale.
4. Trend line: "Rising slowly" (semibold) + measured slope "+0.3 per 5 min" + age "2 min ago". Hide the trend words when stale.
5. Freshness line, only when the reading is not current: an icon, the status ("Getting old: 10 min or more", "Older than 15 min — check the Dexcom app", "No data"), "Synced 9:40" and "Display only, not an alarm". Keep `freshness` on this line.
6. Chart (§6.3), then the 3/6/12/24 h segmented picker.
7. Loop strip: IOB, COB, Eventual, Loop (cycle age). Then the Basal, Loop target and Profile key rows (PR C). Then a strip: Reservoir, Pod (ADR 0018), and Loop's pump message when there is one. Values the demo does not have show "—" and "unavailable" or "not reported". A device-status footnote follows the strips.

### 7.2 First launch (mock screen 4)
Shown when no connection is set up and demo mode has not been chosen. Use a 112 pt app icon (`Image("AppIcon")` does not work for app icons; add a separate image asset `BrandMark` made from `AppIcon-1024.png`). Below it: the wordmark "Loopus" (40 pt `.thin`), a one-sentence description, the buttons (primary: ink fill and ground text; secondary: ink outline; both 50 pt high with a 12 pt radius) and the safety footnote. See §3 for the connect button.

### 7.3 Reports (mock screen 5)
Phase 2 (ADR 0007): window picker (1d 3d 7d 14d 30d 90d Custom; 3d is added to the mock because spec R01 lists it), then Time in bands (§6.7) with duration-weighted percentages and band times. Then the window footnote with the time zone, the coverage strip (Coverage %, Observed time and readings, Missing time) and the low-coverage note. Then Your ranges, the statistics strip (Mean, SD, CV, GMI "estimate, not HbA1c" or the reason it is unavailable) and the AGP plate (5–95 and 25–75 bands, median line, dashed standard limits, empty slots where fewer than 5 days). Then the detail rows: Daily overlays, Hourly distribution, Weekdays and weekends, Compare with the period before, Definitions and method. The toolbar has the Export button (an alert first: the files contain health data). Every value comes from `ReportModel`, which calls `AnalyticsCore` off the main actor.

### 7.4 Insulin (mock screen 6)
Phase 3 (ADR 0008): window picker (7d 14d 30d 90d Custom, whole local days). Then the daily average with the number of complete days, and the Basal / Bolus strip. Then the day tiles: seven columns (two at accessibility sizes), each with the date, the units and a stacked bar on one shared scale. Basal is solid ink, automatic bolus a dense hatch, manual bolus plain with an outline, unknown type a wide hatch the other way, so the parts differ without colour. The glucose low and high colours are not used. An incomplete day has a dashed outline and "known" or "so far"; a day without evidence has the missing hatch and "unknown". Tapping a day shows its amounts and why it is incomplete. Then the bolus table, the evidence strip (2 × 2: Basal known, Estimated, Suspended, Carbs logged) and the detail rows: Scheduled vs reconstructed basal, Hourly insulin, Units per kg per day, Data check, Definitions and method.

Differences from the mock: "reported by Loop" and "estimated" replace "confirmed", and tiles show the date instead of the weekday, because windows reach 90 days.

### 7.4a Analysis (mock screen 7)
Phase 4 (ADR 0009): a segmented picker with five parts (Windows, Meals, Forecast, Changes, Quality), then one range menu for all of them (last 14, 30 or 90 days). Each part is a section title, a ruled strip or a small table, and rows between hairlines that open a detail screen. No cards. Windows rows reuse the band bar of Reports at 12 pt. A missing result is a thin note in words, never a 0. Low and high colours appear only on low and high episodes, and always with an arrow and a word. Flags use an outline flag icon and text in `ink2`. Tables become blocks of text at accessibility sizes.

Boluses and carbs of a meal (ADR 0011): the treatment lane of Live under the glucose chart of a meal, on the same time axis. Below the results, rows between hairlines in time order: clock time and offset, a `footnote` line with what was entered, and the amount in semibold on the right (under it at accessibility sizes).

Pod sites (ADR 0012): a row at the top of Changes opens the screen. A ruled strip with three counts, a `ValueTable` by day, then rows between hairlines, newest first. Only a possible poor site has the warning icon in the high colour, always with words.

Atlas (ADR 0014, mock `mocks/atlas.html`): a row above the parts opens the screen. The map is drawn straight on the ground: 1 pt height lines in the accent, days as ink dots, days unlike the others as open dots, night lows as triangles in the low colour, and the chosen day in an open ring. Below it the lens picker, then the chosen day with steps to the day before and after. Closest days are told apart by dashes and a line sample in the list, not by colour. The map has a spoken value and can be stepped with VoiceOver.

Insulin before meals (ADR 0010): in the meal detail, rows between hairlines with the total in semibold, then a 130 pt basal chart with its own U/h axis (solid `ink` for basal, dashed `ink2` for the schedule, a break where it is unknown). It is never drawn over glucose. The comparison by basal is a `ValueTable` on its own screen.

Differences from the mock: Changes is a fifth part, and insulin is labelled partial.

### 7.5 Settings (mock screen 8)
Groups in this order:
- **Display:** Glucose unit (keep `unitPicker`), Time zone, Your range, Your tight range, Freshness labels "10 / 15 min" (read-only), Appearance (System/Light/Dark), Palette (accent dot + palette name, pushes to the Palette screen). The group footer reads: "Charts shade your range lightly and your tight range darker. Standard time in range in Reports stays 3.9–10.0."
- **Demo:** the demo state picker as today.
- **Nightscout:** keep the current Phase 0 text.
- **Privacy and safety:** keep the current text.
- **About:** a 30 pt app icon (`BrandMark`) with "Loopus" and version (build).

### 7.6 Palette (mock screen 9)
- A pushed screen titled "Palette".
- A specimen at the top: two panels side by side (light version, dark version) of the selected palette. Each panel shows a small "8.4" numeral, a ring, a hairline and a mini chart with range and tight tints. Draw both panels with explicit tokens from both modes, regardless of the current appearance. Hide the specimen from VoiceOver and give it a summary label instead.
- A list of the five palettes. Each row: a 46 × 30 pt swatch (left half the light ground with the light accent dot; right half the dark ground with the dark accent dot), the name, a one-line description, and a check mark on the selected row. Rows act as one picker: VoiceOver reads "Harbour, cool slate and sea mist, selected".
- Footer: "A palette sets the background, text, accent and range shading. Low and high colours stay the same in every palette, so their meaning never changes. Light, dark or system is set under Appearance."
- Selecting a row applies the palette at once, with no restart.

## 8. Work plan: small PRs

Each PR: tests, a CHANGELOG entry, updated docs, and screenshots from the `ios-ci` artifact. Verify with CI (`core-test`, `ios-ci`); the owner has no Mac. Do not claim a PR works without a green run.

1. **DesignSystem library + ADR 0004.** Tokens, palettes, contrast tests (§4.1). No UI change. Gate: `core-test` green.
2. **Theme plumbing.** `Theme`, environment value, appearance and palette storage, root tint, `-UITestPalette`. Replace system colours in existing views with tokens. Gate: screenshots in light and dark look like Sage; UI tests green.
3. **UserRange (ADR 0003).** `Domain` type + tests; Settings rows with validation; Live chart shading uses it.
4. **Live redesign.** Header, freshness ring, status line, note, chart (§6.3), strips. Gate: all four demo scenarios match mock screens 1–3; largest-text screenshot has no clipping.
5. **Settings + Palette screen.** §7.5 and §7.6. Gate: UI test switches palettes and captures one screenshot per palette in light and dark.
6. **Reports restyle + Insulin/Analysis placeholders + first launch.** §7.2–7.4.

Add to `DemoScreenshotTests`:
- One test that opens Settings › Palette and selects each palette, attaching a screenshot.
- One test that launches with `-UITestScenario stale` and checks that the trend arrow is absent and the stale text exists.

## 9. Known differences between the mock and the rules

| Mock shows | Do this instead | Why |
|---|---|---|
| Tight range 4.0–8.0 mmol/L | Default 70–140 mg/dL (3.9–7.8 mmol/L); the user can set 4.0–8.0 | ADR 0003 defaults |
| In range 4–10 | Default 70–180 mg/dL (3.9–10.0) | ADR 0003 |
| No demo marker | Keep the demo marker (§6.1) | Synthetic data must be labelled; UI tests check `demoBadge` |
| Reports: Your ranges, stats strip, AGP, 1d–90d | Built in Phase 2 (ADR 0007) | `AnalyticsCore` metrics |
| Insulin and Analysis content | Placeholders | Phases 3 and 4 |
| Working Connect button and Connect sheet | Disabled or left out | Phase 1 is not started |
| Meal and bolus markers | Only from store data | Demo has no treatments; never invent them in a view |
| Freshness labels row with a chevron | Read-only value | Thresholds are not editable yet |

## 10. Definition of done for the whole handover

- All five tabs and the Palette screen use tokens only. A search for `.green`, `.blue`, `.purple`, `.orange`, `.red` and `.yellow` in `App/` finds nothing.
- Every palette works in light and dark, and the contrast tests pass.
- Live passes the first-viewport check: reading, age, trend, ring, chart and Loop strip are visible without scrolling at the default text size on a 6.1-inch iPhone.
- The largest accessibility text size has no truncated values. Strips may stack to two columns.
- VoiceOver reads the header as one element, the chart summary, each strip cell, and the palette rows as a picker.
- `CHANGELOG.md` and `docs/BUILD.md` (if the build changed) are updated. ADR 0004 is merged.
- No network code, no secrets, no real data.

## 11. Implementation notes (2026-12-13)

Built without a local Swift toolchain, so CI (`core-test`, `ios-ci`) is the first compile. Decisions made during the build:

- **Refresh button (§7.1):** shown only when a Nightscout site is connected (Phase 1, PR 6). Demo data does not change on refresh, and §3 says not to show controls that do nothing, so demo mode keeps only the demo state menu. While a refresh runs, the button becomes a spinner.
- **"Synced 9:40" and last sync time:** shown on the status line only when connected (Phase 1, PR 6), from the last successful glucose sync. The demo has no sync; its status line and notes say "Demo mode" or "Offline (demo)" instead of inventing a time.
- **Device-status age (Phase 1, PR 6):** the strip footnote gives the upload time and age. When the device status is older than the stale threshold, a note above the strips says IOB, COB, the forecast and pump values may be out of date. Glucose and device status age separately.
- **Band rows (§6.7):** show the band time from `GlucoseReport.bandDurations` (Phase 2). Phase 0 showed a reading count. Low hatches rise ("/"), high hatches fall ("\\"), so the two read apart without colour.
- **Missing time:** `GlucoseReport.missingDuration` comes from `AnalyticsCore`, so Reports does not subtract in the view.
- **Gaps on the chart:** gaps between segments, plus the time after the newest reading when it exceeds the gap policy and there is no forecast (stale state). At most two gap labels, newest first.
- **Reports window picker:** added in Phase 2, with every preset `AnalyticsCore` computes.
- **First launch:** stored as `demoChosen` in UserDefaults. UI tests pass `-UITestSkipFirstLaunch` (and `-UITestPalette sage`) by default.
