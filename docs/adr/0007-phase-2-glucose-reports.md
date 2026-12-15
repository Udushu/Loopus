# ADR 0007: Phase 2 glucose reports, AGP and CSV export

Status: accepted (owner, 2026-12-14).

## Context
Phase 2 (spec §9) delivers glucose reports, export and the AGP. Its exit gate is "golden tests pass; documented external comparison". Spec §6.1 defines the metrics, but leaves some rules open: the report window, duplicate readings, the AGP quantile method and DST, the GMI rule, and the export contents (spec §10: the owner decides whether CSV export is on). This ADR records those choices.

## Decision

### Delivery
- **One PR for all of Phase 2** (owner decision). This is a deliberate exception to the AGENTS.md "small PRs" rule. The PR keeps its parts apart: pure metrics in `AnalyticsCore` (tested on Linux), then the app.

### Timeline and metrics (`glucose.report` v1)
- One timeline for every metric (`GlucoseTimeline`). Readings at most 10 minutes apart are joined by a straight line (gap policy v1). Longer gaps are missing time. Pieces are cut at the window edges. Nothing is extrapolated past the first or last reading.
- **Equal timestamps:** one reading is kept, the one with the lowest source ID, so the result does not depend on input order. The others are counted (`duplicateCount`) and listed in the export summary. They are not flagged as errors; data-quality flags are Phase 4.
- Band times are solved exactly on each line. On a flat line the boundary rules of the standard bands decide (54 low, 70 and 180 in range, 250 high).
- **GMI** needs a window of at least 14 days (one hour less is allowed for a DST change) and at least 70% coverage. Otherwise it is unavailable, with the reason.

### Windows
- Presets 1, 3, 7, 14, 30 and 90 days end now and start at the same local clock time N calendar days before. A DST change inside a window makes it one hour shorter or longer in elapsed time. All durations use elapsed time.
- The mock (screen 5) shows 1d, 7d, 14d, 30d, 90d and Custom. Spec R01 also lists 3 days, so 3d is added.
- Custom windows are whole local days, first to last, cut at now.
- "Compare" uses the window of equal elapsed length just before (spec §6.3).
- The time zone is the device's. A Settings time-zone picker (S01) is not part of Phase 2.

### AGP (`glucose.agp` v1)
- 288 slots of 5 minutes of local clock time. Each local day is read at each slot's clock time from the timeline; a slot in a gap gives no value.
- Percentiles 5, 25, 50, 75 and 95 use linear interpolation between order statistics (Hyndman–Fan type 7, the R and NumPy default).
- A slot needs at least 5 days. With fewer, it has no percentiles and the chart leaves it empty.
- DST: a clock time that does not exist on a day gives no value for that day. A clock time that occurs twice is read once, at its first occurrence.

### R02 detail screens
- Daily overlays draw at most the last 14 days of the window, so the chart stays fast; the footnote says so. Every other screen uses the whole window.
- Hourly distribution adds up band times per local hour over the window.
- Weekdays and weekends split the window by local calendar day (`Calendar.isDateInWeekend`).

### CSV export (owner decision: glucose and treatments)
- Three files for the selected window: `glucose` (every reading, UTC and local time, mg/dL and mmol/L, trend, source), `treatments` (boluses, carbs, temp basals, suspend and resume, overrides, as uploaded by Loop) and `summary` (every report value, "unavailable" where there is none).
- An alert warns before export that the files contain health data. Files are written to a new temporary folder with complete file protection and are deleted when the share sheet closes.
- No site address, host or token is written. Treatments are never called delivered and are never added up (spec §6.2): notes say "uploaded by Loop" or "set by Loop; not proof of delivery".
- Spreadsheet safety: a text field that starts with `=`, `+`, `-`, `@`, a tab or a carriage return gets a leading apostrophe. RFC 4180 quoting, CRLF line ends.
- Demo exports say "demo" in the file name and "synthetic demo data" in the summary.

## Consequences
- The Phase 0 demo metrics `SampleBandSummary` and `SampleCoverage` are removed.
- Reports are only as complete as the cache. The 90-day backfill runs a few windows per sync, so a new connection fills in over several refreshes; coverage shows what is missing.
- Treatment shapes are still "to verify on device" (`docs/capability-matrix.md`). The export carries them as uploaded.
- The exit gate needs the owner's comparison with Nightscout and Glooko: `docs/validation/external-comparison.md`.
