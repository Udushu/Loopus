# Loopus

A native, **read-only** iPhone app for looking at Nightscout data from a DIY Loop setup (Dexcom G7, Omnipod 5): a live dashboard and trustworthy historical reports, with provenance, coverage and uncertainty always visible.

Loopus never sends commands to Loop, changes pump settings, creates treatments or recommends doses. It is not a replacement for CGM or pump alarms.

## Status

Phases 0 to 4 are merged, and Phase 5 is open for Atlas only. The app connects to a Nightscout site with a read-only token, or runs in demo mode with synthetic data. Builds go to TestFlight. See `SPECIFICATION.md` §9 for the status of each phase and `CHANGELOG.md` for details.

Open exit gates (owner checks on the phone): the glucose and insulin comparisons in `docs/validation/external-comparison.md`, and `docs/capability-matrix.md`. Until then insulin reporting is labelled partial.

## What it does

- **Live:** current glucose with its age, trend and range status; a 3–24 h chart with gaps, boluses, carbs, the Loop forecast and a basal panel; IOB, COB, eventual glucose, Loop target, profile and pump status. Touch and hold the chart for a callout with the value and time of a reading. Refresh in the foreground, and an occasional background refresh when iOS allows it. Never an alarm.
- **Reports:** 1 to 90 days and custom days; time in bands, coverage, mean, SD, CV and GMI; time in range for each day with a running 7-day line; AGP, daily overlays, hourly distribution, weekdays and weekends, period comparison; CSV export.
- **Insulin (partial):** daily insulin, basal and bolus split, boluses by kind, scheduled and reconstructed basal, hourly insulin, U/kg with weights kept on the phone, and a Data check.
- **Analysis:** time windows, meals (rise, peak, return, insulin on board before the bolus, every bolus and carb entry), Loop forecast error, settings changes, pod sites, data quality, and Atlas, a map of days with the closest days of each.
- **Settings:** connection, units, your range and tight range, refresh and freshness, Live chart options, insulin type, appearance and five palettes.

All analytics run on the phone. They describe the past and give no advice.

## Screenshots

Demo mode with synthetic data, iPhone 17 simulator. They come from the UI tests in `ios-ci` (artifact `screenshots`), which capture every screen in light, dark and the largest text size.

| Live | Reading callout | Live, dark | Settings |
|---|---|---|---|
| <img src="docs/screenshots/live.png" width="200" alt="Live"> | <img src="docs/screenshots/live-callout.png" width="200" alt="Reading callout"> | <img src="docs/screenshots/live-dark.png" width="200" alt="Live, dark"> | <img src="docs/screenshots/settings.png" width="200" alt="Settings"> |

| Reports | Each day | AGP | Insulin (partial) |
|---|---|---|---|
| <img src="docs/screenshots/reports.png" width="200" alt="Reports"> | <img src="docs/screenshots/reports-each-day.png" width="200" alt="Each day"> | <img src="docs/screenshots/reports-agp.png" width="200" alt="AGP"> | <img src="docs/screenshots/insulin.png" width="200" alt="Insulin (partial)"> |

| Analysis | A meal | Pod sites | Atlas |
|---|---|---|---|
| <img src="docs/screenshots/analysis.png" width="200" alt="Analysis"> | <img src="docs/screenshots/analysis-meal.png" width="200" alt="A meal"> | <img src="docs/screenshots/analysis-sites.png" width="200" alt="Pod sites"> | <img src="docs/screenshots/atlas.png" width="200" alt="Atlas"> |

| Closest days | Atlas, dark |
|---|---|
| <img src="docs/screenshots/atlas-closest.png" width="200" alt="Closest days"> | <img src="docs/screenshots/atlas-dark.png" width="200" alt="Atlas, dark"> |

To refresh them, download the `screenshots` artifact of a green `ios-ci` run on `main`, look up the names in `manifest.json` and replace the files in `docs/screenshots/` (390 px wide).

## Repository

- `SPECIFICATION.md`: product and engineering specification (source of truth)
- `AGENTS.md`: invariants and structure for contributors and coding agents
- `docs/BUILD.md`: CI, signing and TestFlight setup (owner steps)
- `CHANGELOG.md`: what changed, newest first
- `PRODUCT.md` and `DESIGN.md`: users, purpose and the "Field guide" design system
- `docs/screenshots/`: the screenshots above
- `docs/adr/`: architecture decisions (0001–0020)
- `docs/metric-definitions.md`: how each metric is calculated
- `docs/nightscout-api-mapping.md` and `docs/capability-matrix.md`: what Loopus reads from Nightscout
- `docs/validation/external-comparison.md`: exit-gate comparisons for glucose and insulin

## Development

No Mac is needed. GitHub Actions builds and tests everything:

| Workflow | Trigger | What it does |
|---|---|---|
| `core-test` | push / PR | `swift test` for the Swift packages on Linux |
| `ios-ci` | push / PR | XcodeGen, unsigned simulator build, package + UI tests, screenshot artifacts |
| `testflight` | manual, `main` only | signs with fastlane match and uploads to TestFlight; ends after the upload, TestFlight emails when the build is ready |

The Swift packages (`Domain`, `AnalyticsCore`, `NightscoutClient`, `DesignSystem`) build and test on Linux. `Persistence` (GRDB) and the app need macOS and run in `ios-ci`. With a Swift 6 toolchain you can run the package tests locally:

```
swift test --package-path Packages
```
