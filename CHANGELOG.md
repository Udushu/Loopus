# Changelog

## Unreleased: cycle replay, journal and export (PR 6 of 6)

- My note: a short note on a cycle (up to 500 characters), shown apart from Loop's values as your own words. Kept only on this iPhone in a protected file left out of backups, never sent, never used in a calculation, and deleted when the site is disconnected.
- Export of this cycle or this day from the replay toolbar, after a health-data warning: cycles, original forecasts, outcomes with method, and a summary with coverage, as CSV in mg/dL. No host, token, record ID, device name or raw notes; failure text only as replay shows it. Notes only with "Include my notes", off each time.
- `AnalyticsCore`: `ReplayNoteBook` and `ReplayExport`. `ReplaySource.forecasts` takes the number of values to read.
- Tests: RP22 and RP23 in `ReplayJournalExportTests.swift`; UI test `testReplayNoteAndExport`.
- Limits: the backup exclusion and file protection are set as for weights but not checked by a test (iOS only); export covers one cycle or one day.

## Unreleased: cycle replay, searchable episodes (PR 5 of 6)

- "Search cycles", from Analysis and from replay: saved cycles of the last 1–90 days (14 by default) that meet any chosen criterion: failure reported, upload without a cycle time, forecast off by at least a chosen amount at a chosen time, pump reported suspended, uploaded more than once, no reading in the 10 minutes before. Oldest first, at most 500 listed; a result opens replay at its time.
- Off the main actor, 3 days at a time, with Stop; another range, criteria or site cancels it. No ranking, no clinical labels, no search of notes or failure text.
- `AnalyticsCore`: `ReplaySearch` (`replay.search` v1) and `SyntheticReplay.forecasts`. `ReplaySource.forecasts` reads stored forecasts by upload time.
- Tests: RP21 in `ReplaySearchTests.swift` (exact anchors per criterion, stable order, cancellation, range bounds, 90 days timed); UI test `testReplaySearch`.
- Limits: matches any chosen criterion, not all; the forecast criterion needs forecasts stored with their first 30 values.

## Unreleased: cycle replay, forecast history and IOB/COB lanes (PR 4 of 6)

- Earlier forecasts (off by default): the forecasts of the 1–6 reported cycles before the chosen one, each from its own start, lighter and labelled by cycle time. Uploads without a cycle time, forecasts not stored and rejected forecasts are left out and counted. Only those forecasts are read. Shown for comparison, not scored.
- IOB and COB lanes under the chart (on by default): the values Loop reported, one step per cycle at their own times. Time without a value is hatched, never filled with zero or bridged. IOB below zero is drawn below the zero line.
- `AnalyticsCore`: `ReplayForecastHistory` and `ReplayReportedLanes` in `ReplayHistory.swift`.
- Tests: RP19 and RP20 with the bound on earlier cycles and repeated uploads in `ReplayHistoryTests.swift`; the UI test takes the lanes and the earlier forecasts in light, dark and the largest text size.
- Limits: the lanes use the uploads read for the day, 6 hours on either side, so a long view of an early cycle is hatched before that; a lane value cannot be tapped yet.

## Unreleased: widget colours in System appearance

- Fix: with the app's appearance set to System, the widget drew its light colours on a dark Home Screen, and iOS dimmed them (grey plate, dark text, pale band). In System it now uses adaptive colours, which iOS resolves to the phone's mode when it shows the widget. Light and Dark in the app still fix the widget to that mode.

## Unreleased: Home Screen widget redesign

- Insulin on board on both sizes: "IOB 1.25 U · Loop 3m", as Loop reported it. When Loop's cycle is stale, a warning icon, because the value may be out of date. Not reported: "IOB not reported", never zero.
- Loop's forecast after a dotted now line: 1 hour on the medium widget with its end value, 30 minutes on the small one, dashed, in the colour of the zone where it ends. Hidden when the reading or Loop's cycle is stale.
- Redesign (ADR 0019 amendment): the freshness ring of Live around the trend arrow; change per 5 minutes; a flag outside the range; the in range with hairline edges and its limits, and the tight range inside it, instead of a dark box; the line in the colour of its zone; gaps hatched; time labels to "+1 h". The small widget gets a chart of the last hour.
- The widget follows the app's palette, Light/Dark/System setting and chart colours (monochrome too). On Clear and Tinted Home Screens the bands are outlines.
- `NightscoutClient`: `LatestLoop`, one read-only GET for the newest device statuses. It skips failed cycles and uploads without Loop. `Domain`: `LoopReport`. `AnalyticsCore`: `LoopGlance`.
- Tests: `LoopGlanceTests` (age, stale, negative and missing IOB, 1 hour of forecast) and `LatestLoopTests` (query, one GET, failed cycle skipped).
- Limits: iOS still decides when the widget reloads; the forecast spacing of 5 minutes is assumed; how it looks on the owner's Home Screen is checked on the phone, CI only builds it.

## Unreleased: cycle replay, context and diagnostics (PR 3 of 6)

- Cycle replay shows "Context from the saved data" under what the upload reported: the profile then in effect, its scheduled basal and correction range, and the override and temp basal logged then (`replay.context` v1). A profile uploaded after the cycle is marked, because Loop may not have had it. Before the first known profile nothing is shown, never today's settings.
- The basal lane adds the scheduled basal of that time, dashed, labelled as scheduled, not delivered. The temp basal steps are now called logged, which they are.
- Evidence lists the source: Loop name and version, device, pump model. "Other uploads" compares each later upload of the cycle with the shown one, field by field, without merging.
- Outcome: a second table names the readings behind each measured value.
- Open in cycle replay from a meal, an Atlas day and a data-quality flag. The nearest cycle is chosen, and the screen says how far it is from the time asked for.
- `NightscoutClient`: `ProfileDecoding.versions` keeps each profile's upload time (`srvCreated`, else `created_at`).
- Demo: a profile copy that starts 30 hours ago but was uploaded 30 minutes ago, so the last day shows the mark.
- Tests: RP11, RP12, scheduled steps, field comparison and outcome evidence in `AnalyticsCore`; profile upload time in `NightscoutClient`; UI tests for context, the late profile, other uploads and the links from Quality and Meals.
- Limits: the override is the logged treatment, not Loop's own override section; no link from Live; the owner's check on a device is still to do.

## Unreleased: more time for ios-ci

- `ios-ci` may run for 90 minutes instead of 60. Runs took up to 58 minutes on slow Macs, so a run could be stopped with nothing wrong in the code. The tests are the same, and they are not faster.

## Unreleased: cycle replay, replay MVP (PR 2 of 6)

- Analysis › Cycle replay (ADR 0017): choose a day and a Loop cycle, and see the glucose before it, its own forecast, the temp basals, boluses and carbs reported up to it, and what that upload reported: cycle and upload time, IOB and COB with their times, forecast, temp basal command, pump state and failure. Commands are labelled as commands, not as delivered.
- Reveal outcome (off by default) adds the next two hours of readings and entries, and a table of forecast against measured at +15/30/60/120 min (`replay.outcome` v1). Later carbs and boluses are listed, not blamed.
- Choosing a cycle: slider, cycle before and after, or a tap on the chart. A tap in a gap says so and chooses nothing. Evidence and timestamps lists every time and the later uploads of the same cycle.
- Empty and partial states: no Loop upload on the day, uploads without a Loop section, a day not yet fully downloaded, a read cut at its limit, offline.
- `AnalyticsCore`: `ReplayOutcomeEvaluation`, `ForecastMatching` (now shared with `analysis.forecast`, unchanged results), `ReplayBuilder.pick` and `displayableFailure`, and `SyntheticReplay` for the demo.
- Demo: uploads made on request, with a duplicate upload, a failure without a cycle time, a stale repeat and a cycle without a forecast.
- Tests: RP08–RP10, RP16 (90 days, one day under a second) and pick and failure-text tests in `AnalyticsCore`; UI test `testCycleReplay` (light, dark, largest text) and `testCycleReplayNoData` (RP17, RP18).
- Limits: no scheduled basal or profile yet (PR 3); forecast spacing is still assumed to be 5 minutes; times show in the phone's time zone; only the earliest upload of a cycle is shown, with the later ones' times listed.

## Unreleased: chart colours

- The Live glucose line and the chart of a meal are amber above your range and red below it. The colour changes where the line crosses the limit (ADR 0020).
- The whole Loop forecast has one colour, set by where it ends: amber above your range, red below it. A peak on the way does not count. Eventual says "above range" or "below range" in words, because the chart may cut the forecast before its end.
- Closest days: the three days are blue, plum and green, with thicker lines. Each keeps its own dash.
- Settings › Display › Chart colours: Colour (default) or Monochrome. Monochrome draws these lines as before.
- `Domain`: `RangeLine.runs`, which splits a line at the limits of a range. `DesignSystem`: `ChartLineTokens`, with tests for contrast on every palette and for colour blindness. No metric changes. No migration.

## Unreleased: stacked columns for each day

- Reports, Each day: each day is now a 100% stacked column of very low, low, in range, high and very high, with the patterns of the bar in Time in bands (ADR 0021). Before, lows hung under the line and highs were not drawn.
- The running 7-day line and its figure are gone.
- From 41 days the columns have plain colours, because patterns do not fit.
- `AnalyticsCore`: `glucose.daily` v2 without the running figure. The other figures are the same. No migration.

## Unreleased: Home Screen widget

- A small and a medium Home Screen widget (ADR 0019). Small: the latest glucose, the trend arrow, the range words ("In range", "Above range", ...) and the age of the reading. Medium: the same, plus the last 3 hours over your in range. Tapping it opens Loopus.
- Stale is marked: after the stale threshold, the numeral is struck through and grey, with "Stale" and "Measured 12:31", and no trend or range words. While the reading is getting old, the age has a clock icon. The widget redraws each minute from its own timeline, so the mark appears on time. Display only, not an alarm.
- The widget fetches the glucose of the last 3 hours itself, one GET through the same read-only `NightscoutAPI`, when iOS reloads it. If the fetch fails, it shows its own last fetch, which soon reads as stale. No site: "Connect Nightscout in Loopus". No reading: "No recent reading", never zero.
- The app and the widget share one Keychain group, `<team>.loopus.shared`. The token moves there on the first launch after the update. The widget settings (site, unit, in range, freshness thresholds, palette) are a second Keychain item. There is no App Group and no step on the Apple Developer portal. Disconnecting removes both, and the widget forgets the site.
- The app asks WidgetKit for a reload when a newer reading arrives or a widget setting changes.
- `AnalyticsCore`: `GlucoseGlance`, with the reading, freshness, range status, trend, change per 5 minutes, chart readings and redraw times. `NightscoutClient`: `RecentGlucose`, the widget's one request. `Domain`: `RangeStatus.shortTitle`. All tested on Linux with synthetic data.
- Signing: `certs` registers `<prefix>.loopus.widget` and makes its profile, and `beta` signs both targets. **Run `certs` once before the next `beta`** (docs/BUILD.md 1.6).
- Limits: iOS decides when the widget reloads, usually every 15 to 60 minutes. The reading can be older than on Live, and the age always shows it. No Lock Screen widget, IOB, carbs or Loop status. CI builds the widget but cannot show it on a Home Screen, so there are no widget screenshots. How often it reloads can be checked only on the phone.

## Unreleased: reservoir and pod life on Live

- Fix: the Pod cell always said "not reported", because Loop uploads no expiry and nothing replaced it. It now shows the time left and when the pod expires, estimated as the last site change + 72 h. After that it shows "Expired" and when the pod stops (80 h) (ADR 0018).
- Fix: the Reservoir cell said "not reported" above 50 U, where Loop sends no number. It now shows "50+ U", but only when the data supports it. When Loop leaves the number out on a lower pod, the last number of that pod stays, with its time.
- Loop's pump message, such as "Signal Loss" or "No Insulin", shows under the pump cells while it is recent. Display only, not an alarm.
- `AnalyticsCore`: `PodStatus` (`live.pod` v1). `NightscoutClient`: reads the pump message and lists site changes. `Persistence`: reads for the newest pump section, the newest reservoir number and one raw record. No migration or new endpoint.
- Limits: needs "Site Change" uploads, which are not yet verified on the owner's site. Without them the Pod cell and "50+ U" stay "not reported". Pod times can be some minutes off from Loop's.

## Unreleased: cycle replay, data foundations (PR 1 of 6)

- The owner opened Phase 5 for cycle replay (ADR 0017). The brief is in `docs/cycle-replay-specification.md`. This PR has no UI. Analysis › Cycle replay comes in PR 2.
- `Domain`: `CycleReplay.swift` with the anchor, the telemetry of one upload, the cycle with its alternate uploads, the window of a day, the reading at an anchor and a checked forecast. Unknown stays nil, and negative IOB is kept.
- `AnalyticsCore`: `ReplayBuilder` (`replay.grouping` v1). Groups repeated uploads of one cycle only when the device and the cycle time match. Picks the earliest upload as the original and never merges fields. Keeps uploads without a cycle time apart from cycles, and shows a repeated cycle time with a new failure at its upload time. Also finds the reading at or before an anchor and gives local days across clock changes.
- `Persistence`: `replayTelemetry(site:uploadedFrom:to:limit:)`, a bounded read by upload time that leaves out forecast values. It keeps uploads without a forecast or a cycle time, and says when the limit cut the read short. No migration, index or new endpoint.
- Fix: a forecast with an element that is not a number is now rejected whole. Before, that element was dropped, so the values after it were drawn 5 minutes too early. Such a forecast now also has no eventual value on Live. The parser version is now 2. Forecasts cached by an older build are marked "spacing not checked" in replay until they are downloaded again.
- Tests: synthetic fixture `nightscout-v3-devicestatus-replay.json`, with tests RP01–RP07, RP13 and RP14 in `AnalyticsCore`, `Persistence` and `NightscoutClient`.
- Limits: `device` is the only source discriminator. Nightscout keeps only the latest revision of a record. Forecast spacing and enacted duration units are still unverified.

## Unreleased: screenshots in the README

- `README.md` has a Screenshots section: 14 demo-mode screens (Live, Reports, Insulin, Analysis, Atlas, Settings; light and dark) from the `ios-ci` UI tests, stored in `docs/screenshots/` at 390 px wide. Synthetic data only. Docs only, no code change.

## Unreleased: plan and README brought up to date

- `SPECIFICATION.md` §9 has a status column: what is merged in each phase, with PRs and ADRs, and which exit gates are still open.
- `AGENTS.md` names the current work: Phase 4 merged, Phase 5 open for Atlas only (step 1 merged), and the later owner requests (ADR 0013, 0015, 0016).
- `README.md` no longer says Phase 0. It gives the current status, what each tab does, and the main documents. Docs only, no code change.

## Unreleased: tap on the reading callout works

- A tap on the Live or meal chart now opens the reading callout, and a tap on an open callout closes it. Before, the hold-and-slide gesture swallowed the tap, so a tap did nothing (ADR 0016).
- VoiceOver reads the open callout after the chart summary.
- The UI test now checks that the callout opens and closes, instead of only taking screenshots.

## Unreleased: one tap closes the reading callout

- A short tap on an open reading callout, or anywhere else on the chart, closes it, and the high and low values come back (ADR 0016). Before, a tap could move the callout to the next reading instead. To move it, hold and slide. Live and meal charts.

## Unreleased: reading callout on the Live and meal charts

- Touch and hold the Live glucose chart, then slide your finger: a small callout latches to the nearest reading and shows its value and time (ADR 0016). A quick swipe still scrolls the screen.
- The callout stays open when you lift your finger. Tap the same reading to close it, or tap another reading to move it. It closes when you change the chart window.
- Only measured readings are picked. In a gap the callout shows the reading at the edge of the gap, with its own time. Nothing is interpolated, and the forecast is not picked.
- The chart of a meal in Analysis has the same callout. It also shows the time from the first carb entry, such as "45 min after".
- `Domain`: `GlucoseSample.nearest(to:in:)`. `AnalyticsCore`: `GlucoseTimeline.readings(in:)`, the measured readings in an interval. No metric changes. No migration.

## Unreleased: TestFlight run ends after upload

- The `testflight` workflow no longer waits for App Store Connect to process the build. Before, Apple's processing could take more than the 30-minute limit and mark a successful upload as failed (build 27). TestFlight emails you when a build is ready. Runs are also shorter on macOS minutes.
- `AnalysisModel.siteDays` and `atlasDays` are `nonisolated`, which removes two Swift 6 concurrency warnings. No behaviour change.

## Unreleased: time in range each day

- Reports has a new section, Each day, under Time in bands: a column for each day with its time in range, and time below range under the line. A running line shows the time in range of the last 7 days (ADR 0015).
- Yesterday is open under the chart. Tap a column or use the arrows for another day. All days lists every day with its bands, and a figure for each week.
- Today and days with low coverage are marked as partial. A day without readings is hatched, never 0%.
- `AnalyticsCore`: `glucose.daily` v1. No other metric changes. No migration.

## Atlas (merged, PR #32)

- Analysis has a new screen, Atlas. It compares every whole day of the last 90 with every other by glucose, insulin and carbs, and draws them as a map on which days that were alike lie close together (ADR 0014).
- Tap a day, or step from day to day, to see its glucose and its three closest days, each with the night that followed. The map can mark night lows, weekends or the last 14 days. Days unlike all others are marked.
- Everything is calculated on the phone when the screen opens. Nothing new is downloaded, stored or sent. It describes past days. It predicts nothing and gives no advice.
- `AnalyticsCore`: `analysis.atlas` v1. Demo data has more varied days. No other metric changes.

## Quieter Live screen (merged, PR #31)

- The glucose chart on Live has no more labels for the latest reading and the Loop forecast. The big number and the Eventual cell already show them. The sensor name is gone with them.
- The line "Current · Synced · Display only, not an alarm" shows only when something is wrong: the reading is getting old, is stale, or is missing. The last sync time is always in Settings.
- The Basal, Loop target and Profile rows are one line each: what applies now, then when it ends and what is scheduled. Profile shows its name only. While an override runs, it shows the override and its end.
- The chart shows the values of the highest and lowest reading next to the line, and a dot on each reading in the 3 h view. Both have a switch in the new Settings › Live chart group, which now also holds Concise chart.
- The scale of the chart is a setting: Auto (as before, the default), 2–16 mmol/L or 2–22 mmol/L. A fixed scale stretches only when a reading or the forecast goes past it. Axis labels that would touch are left out.
- The time axis of the chart is a setting: Clock time (as before, the default) or Relative, with hours counted from the current reading (−3h, 0, +1h).
- `Domain`: `ChartScale` and `ChartTimeAxis`. `AnalyticsCore`: `GlucoseExtremes`, the lowest and highest reading. No metric definition changes.
- The chart and the Loop values move up by about 55 points. No metric changes.

## Faster opening and background refresh (merged, PR #30)

- Live shows new glucose as soon as it arrives. Before, it waited until device status, treatments and the profile were also fetched.
- When the app opens, and on pull to refresh, a quick sync first gets the glucose since the last reading and the newest device status. The full sync follows and fills everything else.
- Background refresh: iOS may let Loopus run the quick sync while it is closed, at times iOS chooses (ADR 0013). No notifications and no alarms. Turn it off in iOS Settings › General › Background App Refresh.
- Opening the app while another sync is ending no longer waits a full refresh interval.
- `Persistence`: `SyncEngine.quickSync`. No new endpoint, no migration. No metric changes.

## Dark logo (merged, PR #29)

- Dark version of the logo: a dark Home Screen icon (iOS 18 and later) and a dark logo on first launch and in Settings › About. Asset catalog only, no code change. See `docs/brand/README.md`.

## Pod sites (merged, PR #28)

- Analysis › Changes has a new screen that compares the pod sites of the last 90 days. A site is marked "possible poor site" only when glucose ended clearly higher than Loop forecast away from meals and Loop also used clearly more insulin than the settings give for the carbs (ADR 0012). It is a pattern with several possible causes, with no advice.
- Each site shows both signs next to your usual values, each day at the site, glucose, insulin and carbs, and what else happened. Sites that cannot be compared are listed with the reason.
- A table shows the two signs on day 1, 2 and 3 over all compared sites.
- `AnalyticsCore`: `analysis.sites` v1. No other metric changes. No migration.
- Demo data: two sites at which insulin works less.

## Boluses and carbs of a meal (merged, PR #27)

- The chart of a meal shows every bolus and carb entry on the time axis, with the markers of Live. Tap one for details.
- The meal lists them in time order with the clock time. Carbs and a bolus share a row when they were entered together. Carbs that count as another meal are marked, and a bolus without an amount is listed as unknown (ADR 0011).
- The top of the screen says that its time is that of the first carbs.
- Data check counts the time of saving carbs and the insulin names that Loop uploads. ADR 0010 said that Loop does not upload the insulin type; corrected.
- `AnalyticsCore`: `analysis.mealentries` v1. No other metric changes. No migration.

## Insulin on board before meals (merged, PR #26)

- Each meal shows the insulin still active just before its bolus: earlier manual boluses, automatic boluses, scheduled basal and basal above or below the schedule. The meal bolus is separate, and Loop's own value is next to it (ADR 0010). An estimate; unavailable when basal is unknown or a bolus has no amount.
- Each meal has a chart of the basal and the schedule in the 6 hours before.
- Meals has a new screen that groups meals by the basal still active before them and counts how many went low, next to carbs, meal bolus, start value and earlier boluses.
- Settings has the insulin type (Fiasp by default, Lyumjev, or Humalog and NovoRapid). It is used only for this estimate.
- `AnalyticsCore`: `insulin.onboard` and `analysis.mealbasal`, both v1. `Persistence`: query for the insulin on board reported by Loop. No migration.

## Phase 4 (merged, PR #25; analysis)

- Analysis tab in one PR (owner request, ADR 0009; spec A01, A02, §6.3). Descriptive only: no causes, no dose, timing or settings advice.
  - Windows: time in range, lows, highs and the change over each recurring time window, with insulin and carbs. You can edit, add, delete and restore windows.
  - Meals: rise, time to peak and return to the start value after logged carbs, with a chart per meal and the reason when a meal is not compared.
  - Forecast: error of Loop's forecast at 15, 30, 60 and 120 minutes, for all forecasts and for those without later carbs or manual boluses.
  - Changes: old and new settings as uploaded, and the same number of days before and after side by side, with what else differed.
  - Quality: gaps, repeated or conflicting readings, future times, unchanged values, jumps, and fast drops with a rebound. Nothing is removed.
  - `AnalyticsCore`: `analysis.windows`, `glucose.episodes`, `analysis.meals`, `analysis.forecast`, `analysis.changes` and `analysis.quality`, all v1. Golden tests P01 and T02.
  - `NightscoutClient`: reads sensitivity and carb ratio from profiles, and the kind and time of sensor changes, site changes, exercise and notes. Data check counts the new profile fields.
  - `Persistence`: forecast query. No migration.
- Demo data: glucose now rises after the demo meals, and there are overrides, events, a settings change and made-up sensor artefacts.

## Phase 3 (merged, PR #24; partial insulin reporting)

- Insulin reports in one PR (owner request, ADR 0008; spec I01, I02, §6.2). Partial reporting: the owner's schema check and comparison are still to do.
  - Insulin tab: daily average over complete days, basal and bolus split, a tile per day, boluses by kind, and how much of the basal is known. An incomplete day shows its known part and the reason, never a total.
  - Detail screens: scheduled vs reconstructed basal, hourly insulin, units per kg with weights you enter, definitions, and a Data check that counts which fields your records have.
  - `AnalyticsCore`: `BasalReconstruction` (`insulin.basal` v1) and `InsulinReport` (`insulin.report` v1). Golden tests I01–I05, T01 and T02.
  - `NightscoutClient`: reads Loop's suspensions, `amount`, `programmed` and `syncIdentifier`; counts repeated uploads once; keeps boluses without an amount as unknown; reads profile history and `ETC/GMT±N` time zones.
  - `Persistence`: Loop activity query, and one extra GET for the newest profile older than the sync window.
  - Weights stay on the phone in a protected file, outside backups and exports.
- Fixed: Live now shows a suspension uploaded by Loop as a suspension, not as a zero temp basal.
- Fixed: the next scheduled basal change was an hour off on a clock-change day.

## Phase 2 (merged, PR #23)

- Glucose reports, AGP and CSV export in one PR (owner decision, ADR 0007; spec R01, R02, §6.1).
  - `AnalyticsCore`: `GlucoseTimeline` (readings up to 10 min apart joined by straight lines, cut at the window edges, never extrapolated; equal timestamps counted once). `GlucoseReport` (`glucose.report` v1: coverage, five standard bands with exact crossing times, your range and your tight range, duration-weighted mean, SD and CV, and GMI only for 14+ days with 70%+ coverage). `GlucoseReportComparison`. `ReportWindow` (1/3/7/14/30/90 days and custom whole days; DST days are 23 or 25 h). `AGP` (`glucose.agp` v1: 5-minute local slots, type 7 percentiles, at least 5 days per slot, DST rules). `HourlyDistribution`, `WeekdayWeekendSplit`, `DailyTrace`. `CSVExport` (RFC 4180, formula guard, no "delivered", no totals, no site address). The Phase 0 `SampleBandSummary` and `SampleCoverage` are removed.
  - Tests on Linux: golden G01–G06, T01 and T02 with synthetic fixtures (`g02-linear-60-80-10min.json`, `g03-gap-30min.json`), plus AGP, breakdown and CSV tests.
  - App: `ReportLoader` reads any window off the main actor, from the cache or from 90 days of synthetic demo data. `ReportModel` computes reports in a cancellable background task and caches them.
  - Reports: window picker, time in bands with band times, coverage strip, your ranges, statistics strip, AGP plate, and detail screens for daily overlays, hourly distribution, weekdays and weekends, comparison with the period before, and definitions.
  - Export (toolbar): an alert warns that the files contain health data. Then three CSV files (glucose, treatments, summary) go to the share sheet. They are deleted when it closes.
  - UI tests: Reports at 1, 14 and 90 days in light and dark, each detail screen, and the export warning.
  - Docs: ADR 0007, `docs/metric-definitions.md`, `docs/validation/external-comparison.md` (exit gate), field guide §7.3, spec §10 (CSV decision), `AGENTS.md` current phase.

## Phase 1 (merged; follow-up PRs #18–#22)

- Live polish after the owner's first build (ADR 0006): the hour labels sit directly under the glucose plot and the treatment markers directly under them, before the basal panel; a marker label is drawn only where it clears the next marker, so clustered boluses no longer overprint, and labels are 11 pt. The forecast is drawn up to half the window past now (at most a third of the plot width); a cut forecast's label gives the time of its drawn end, and Eventual keeps Loop's last value. Live has no title bar; problems still show as notes at the top, and the demo badge and demo state menu sit in the content. UI test: no title bar on Live, demo menu present, 3 h screenshot.

- Live follow-up, PR C (ADR 0006, L02, L05): `ProfileDecoding` (NightscoutClient) reads the profile in effect (newest record whose start is not in the future; basal, target_low/high, time zone, units). `BasalTimeline` and `LoopTarget` (AnalyticsCore) give temp-basal steps as they ran (ended by the next temp, a cancel or a suspend), scheduled steps in the profile's time zone, suspensions, the current basal state (suspended, temp, scheduled) and the Loop target (active override, else the profile). Live: a basal panel under the chart (temp area, dashed scheduled line, hatched suspensions, own U/h scale, tap to inspect) and Basal, Loop target and Profile key rows. The Temp basal cell is gone; the pump strip is Reservoir and Pod. Wording is "set by Loop", "scheduled", "from the profile · not your range"; never "delivered". Synthetic demo profile, temp basals and an "Exercise" override in the low state. Tests: profile decoder (Linux), basal and target logic (Linux), UI test with screenshots.

- Live follow-up, PR B (ADR 0006, completes L02): `TreatmentDecoding` (NightscoutClient) turns Loop's treatment uploads into boluses (manual, automatic or "type not reported"), carbs, temp basals, pump suspend/resume and overrides. Shapes are expected, not verified, and marked "to verify on device" in `docs/nightscout-api-mapping.md` §8 and `docs/capability-matrix.md`. Missing or non-numeric amounts give no event, never zero. `LoopusDatabase.records` and `latestRecords` read raw records back. Live: a marker lane under the plot on the same time axis (△ carbs, ▼ manual bolus, ▽ unknown type, ticks for automatic boluses); tap a marker for one detail line ("uploaded by Loop"). A "Boluses and carbs" row opens the last 24 h, newest first, by day, with automatic boluses folded into one row with a count. No totals. Synthetic demo treatments. Tests: decoder (NightscoutClient, Linux), raw read-back (Persistence), UI test with screenshots of the lane and the list.

- Live follow-up, PR A (ADR 0006, `docs/phase-1b-handover.md`, approved mock `mocks/live-followup.html`): a range status line under the numeral says "Below your range", "In your range" or "Above your range" with the limit, or "Very low (below 3.0)" / "Very high (above 13.9)" by the standard limits. Words and an icon carry it, and the low and high colours only support them. It is hidden when the reading is stale, read by VoiceOver in the header, and never an alarm. `RangeStatus` in `Domain` compares values as shown, so "10.0" is never "above 10.0" (tests on Linux). New Settings › Display › Concise chart (off by default) hides the chart legend and the "No data" labels; hatching and the VoiceOver summary stay. The toolbar refresh button is gone; pull to refresh stays, with a VoiceOver "Refresh" action. Demo states "Above your range" and "Below your range". UI tests: range status in the spoken header, concise chart in light and dark, no refresh button, and Live screenshots for the two new demo states. Spec §2 gains L04–L06; field guide §6.3a and §7.1 updated; `AGENTS.md` names the follow-up as current work.

- Phase 1 handover for the coding agent: `docs/phase-1-handover.md` (scope, exit gate, unverified API questions, suggested PR sequence, owner actions, known gaps). `AGENTS.md` now names Phase 1 as the current phase.
- Transport hardening (PR 1 of Phase 1): the token exchange `GET /api/v2/authorization/request/{accessToken}` is allowlisted with its own rule (exactly one segment of unreserved characters under the base path, no query). The policy now accepts only the exact method `GET` and rejects user info and body streams. New `Redaction` helper for URLs and free text (exchange token, bearer and JWT-shaped strings, sensitive query values). New `URLSessionTransport` (Apple platforms): ephemeral session without cookies, cache or credential storage; every redirect is refused and a response from another origin is an error. Policy and transport errors never contain a URL or a credential. Tests cover malformed exchange paths, non-GET methods, other origins, token-shaped strings in error text, and redirects to another host, to HTTP and to the same origin.
- Auth and API v3 client (PR 2 of Phase 1): `docs/nightscout-api-mapping.md` records the token exchange (JWT, 8 h default, `exp` in epoch seconds), the `{status, result}` envelope, query syntax, `identifier`/`srvModified`, HISTORY and the Loop devicestatus fields, with sources and "to verify on device" marks. `NightscoutAPI` wraps every transport in `PolicyEnforcingTransport` itself; `TokenProvider` shares one exchange between concurrent callers, refreshes 60 s before `exp` and retries a 401 once. `NightscoutError` covers 401, 403, 404, 429 and 5xx with `Retry-After`, malformed JSON, network loss and cancellation, with no URL or credential in any description. Tolerant decoding: `JSONValue` keeps unknown fields; `EntryDTO` (mg/dL, mmol/L converted with 18.018, implausible values rejected, never clamped) and `DeviceStatusDTO` (IOB including negative, COB, prediction, enacted, pump) report a `ParseWarning` per bad record instead of failing the page. Absent fields stay nil. Allowlist gains `/api/v3/version`, `/api/v3/status` and `/api/v3/lastModified`. Synthetic fixtures for the exchange, entries, devicestatus and status. S02 tests run against a scripted transport.
- Local cache (PR 3 of Phase 1, ADR 0005): new `Persistence` package with GRDB 7.12.1 pinned exactly. It is the first third-party dependency, kept out of `Packages/` so that package still builds on Linux. SQL migration `v1` creates `rawRecord`, `glucoseSample`, `deviceSnapshot`, `prediction` and `syncState`, each scoped to a `SiteID` (a hash of the origin and base path; the URL is not stored), with unique (site, collection, source ID). `ingest` writes raw records, derived rows and the sync checkpoint in one transaction. A newer `srvModified` wins over an older one. Records without an ID are keyed by a content fingerprint. Only `isValid: false` deletes; an empty page never does. Missing values stay `NULL`. The on-disk cache is excluded from backups and protected `completeUntilFirstUserAuthentication` on iOS. Delete per site, or delete everything with `VACUUM`. Tests run on macOS in `ios-ci`. The app links the package but does not use it yet.
- UI tests: the palette tour waits up to 20 s for the Settings row and the Palette screen. A slow CI simulator made `testPalettesDark` time out on `main` after #12.
- Sync engine (PR 4 of Phase 1): the `SyncEngine` actor runs one pass per call. Each collection first re-reads a recent window: the last 24 h on the first run, otherwise the newest cached record minus an overlap of 24 h (entries) or 48 h (devicestatus, treatments, profile). Then backfill moves backwards in 3-day windows to the 90-day limit, a few windows per pass. Each window's cursor is saved in the same transaction as its last page, so a restart resumes without gaps. Pages advance from the newest time of the previous page (inclusive), so equal timestamps across pages are not lost. A short page never deletes anything. Errors are recorded per collection as a redacted `lastError`, cached data is kept, and the error is rethrown. HISTORY is not used in Phase 1 (decision in `docs/nightscout-api-mapping.md` §5). New `NightscoutReading` protocol and `NightscoutRecord.eventAt`. S01 tests run against a fake server.
- Connection UI and data-source switch (PR 5 of Phase 1): screens read one `LiveData` object in front of a `LiveDataSource`, which is either the synthetic `DemoStore` (default, unchanged) or `NightscoutStore` (reads the GRDB cache, runs `SyncEngine`). The demo badge, demo state menu and Demo section show only in demo mode. Settings › Nightscout: connect (site address and read-only token, "Test connection" with server version, readable collections and newest glucose), last successful sync, "Sync now", and "Disconnect and delete local data" (Keychain token and this site's cache). The token is stored only in the Keychain (this device only, after first unlock) and never shown again; the address is in UserDefaults. Only https addresses are accepted. First launch: "Connect Nightscout" opens the same form. Settings › Refresh and freshness (owner decision): refresh every 30 s, 60 s (default), 2 or 5 min, and editable "getting old" and "stale" thresholds (5–60 min, stale after warning; `FreshnessPolicy(warningMinutes:staleMinutes:)`, `PollingInterval` in Domain). Live labels follow the thresholds. Pull to refresh on Live. UI tests stay in demo mode and add screenshots of the empty connection form and the new Settings sections.
- Live on real data and foreground refresh (PR 6 of Phase 1): while a Nightscout site is connected and the app is in the foreground, Loopus refreshes now and then every polling interval (30 s to 5 min, Settings). After a failure it backs off exponentially with full jitter between the interval and 15 min, and honours `Retry-After` up to 1 h (`RefreshBackoff` in NightscoutClient, unit-tested on Linux). Leaving the foreground cancels the loop; nothing runs in the background and it is not an alarm. Live gets a refresh button (connected only), "Synced HH:MM" on the status line, and a note when the last refresh failed while saved data is still shown. The device-status footnote gives its upload time and age, and a separate note appears when the device status is older than the stale threshold. Demo mode is unchanged.
- Capability matrix and status (PR 7 of Phase 1): `docs/capability-matrix.md` is a template for what the owner's site actually sends, field by field (shapes only, never values). `docs/phase-1-handover.md` §9 lists the merged PRs and the owner's on-device checks for the exit gate; §6 records the settled decisions (90-day cache, editable polling and freshness). `AGENTS.md`: Phase 1 is code complete and waits for the owner's verification on a TestFlight build.
- CI: `ios-ci` retries a failed UI test once (`-retry-tests-on-failure -test-iterations 2`). Hosted simulators failed to launch or terminate the app on the runs after #12 and #13. A test that fails twice still fails the job.

## Phase 0 (complete: TestFlight 0.1.0 build 5 installed by the owner)

- Repository structure, `AGENTS.md`, `SPECIFICATION.md` (moved from `requirements.md`).
- Swift package with `Domain` (units, bands, trends, half-open intervals, freshness), `AnalyticsCore` (deterministic synthetic CGM, gap segmentation, demo band summary, coverage) and `NightscoutClient` (GET-only allowlist policy and enforcing transport; no network calls yet).
- SwiftUI demo app with five tabs, synthetic data, explicit fresh/stale/no-data/offline states, mmol/L and mg/dL.
- UI tests that capture screenshots in light, dark and largest accessibility text size.
- XcodeGen project, fastlane `certs` and `beta` lanes, workflows `core-test`, `ios-ci`, `testflight`.
- Tooling pinned: Xcode 26.6 on `macos-26`, XcodeGen 2.49.1, fastlane 2.243.0, Swift 6.2 container for Linux tests, GitHub Actions pinned to commit SHAs.
- ADR 0003: standard time-in-range bands stay fixed; separate configurable "your in range" and "your tight range" for chart shading and their own metrics.
- App icon: owner's wolf artwork (`docs/brand/loopus-source.png`), cropped to centre the artwork and scaled to an opaque 1024 px PNG.
- Design: "Field guide" direction approved. `DESIGN.md` (tokens, five palettes, light and dark), `.impeccable/design.json`, redrawn `mocks/screens.html`, and the SwiftUI build handover `docs/design/field-guide-implementation.md`.
- `DesignSystem` library (ADR 0004): five palettes in light and dark, fixed low and high colours, WCAG contrast tests that run on Linux.
- Theme: `App/Theme` maps the tokens to dynamic SwiftUI colours, provided as `@Environment(\.theme)`. Appearance (System, Light, Dark) and palette are stored display preferences; the root tint is the palette accent. UI tests can force a palette with `-UITestPalette <id>`. No system colours remain in `App/`.
- `UserRange` in `Domain` (ADR 0003) with tests. Settings edits "your range" and "your tight range" with steppers and an inline message when the tight range is not inside the in range. The Live chart shades both.
- Live redesign: thin numeral, freshness ring (gap widens at 10 and 15 min; age replaces the arrow when stale), status line, offline and stale notes, plate chart with hatched gaps and leader labels, and ruled Loop and pump strips. Demo device values now come from `DemoStore`.
- Settings in the Field guide style: your ranges, read-only freshness labels (10 / 15 min), Appearance, Palette, About with the app icon (new `BrandMark` image asset). New Palette screen with a light and dark specimen and five palettes that apply at once. UI tests capture every palette in light and dark.
- Reports restyled: band bar and rows with hatched low and high patterns, coverage strip (new `SampleCoverage.missing`), low-coverage note. Insulin and Analysis placeholders in the new style. First launch screen with "Explore with synthetic data"; "Connect Nightscout" is disabled until Phase 1. UI tests skip it with `-UITestSkipFirstLaunch` and capture it with `-UITestFirstLaunch`; new screenshots for every Live demo state.
- Tooling: impeccable design skill for GitHub Copilot (`.github/skills`, `.github/agents`, `.github/hooks`) and Claude Code (`.claude/skills`), with an agent handoff in `docs/design/impeccable-agent-handoff.md`.
