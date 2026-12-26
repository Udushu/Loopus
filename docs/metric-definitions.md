# Metric definitions

Authoritative definitions are in `SPECIFICATION.md` §6. This file records the implemented version of each metric.

| Metric ID | Version | Status | Definition |
|---|---|---|---|
| Gap policy | 1 | implemented | Adjacent readings more than 10 minutes apart are not connected. Readings with the same timestamp count once (lowest source ID kept). |
| `glucose.report` | 1 | implemented (Phase 2) | Duration-weighted report over a window. See below. |
| `glucose.agp` | 1 | implemented (Phase 2) | Ambulatory glucose profile. See below. |
| `glucose.hourly` | 1 | implemented (Phase 2) | Band time per local hour of day, added up over the window. |
| `glucose.daily` | 2 | implemented (ADR 0015, ADR 0021) | Time in bands per local day and per week. See below. |
| `insulin.basal` | 1 | implemented (Phase 3) | Basal timeline from temp basals, suspensions and the schedule. See below. |
| `insulin.report` | 1 | implemented (Phase 3) | Insulin per local day and period, with evidence. See below. |
| `glucose.episodes` | 1 | implemented (Phase 4) | Stretches below 70 or above 180 mg/dL. See below. |
| `analysis.windows` | 1 | implemented (Phase 4) | Recurring local time windows. See below. |
| `analysis.meals` | 1 | implemented (Phase 4) | Glucose after logged meals. See below. |
| `analysis.mealentries` | 1 | implemented (ADR 0011) | Boluses and carbs around one meal, together only when entered together. See below. |
| `insulin.onboard` | 1 | implemented (ADR 0010) | Estimate of insulin still active at one moment, by source. See below. |
| `analysis.mealbasal` | 1 | implemented (ADR 0010) | Meals in three groups by the basal still active before them. See below. |
| `analysis.forecast` | 1 | implemented (Phase 4) | Loop's forecast error. See below. |
| `replay.grouping` | 1 | implemented (ADR 0017) | Anchors of cycle replay from device-status uploads. See below. |
| `replay.outcome` | 1 | implemented (ADR 0017) | A cycle's own forecast against later readings. See below. |
| `replay.context` | 1 | implemented (ADR 0017) | Profile, schedule, override and temp basal at a cycle, from the cache. See below. |
| `analysis.changes` | 1 | implemented (Phase 4) | Days before and after a settings change. See below. |
| `analysis.sites` | 1 | implemented (ADR 0012) | Pod sites compared with each other. See below. |
| `live.pod` | 1 | implemented (ADR 0018) | Reservoir and remaining pod life on Live. See below. |
| `analysis.quality` | 1 | implemented (Phase 4) | Patterns in the CGM data worth a second look. See below. |
| Freshness | 1 | implemented | Display only: warning at ≥10 min, stale at ≥15 min from source timestamp. |

Standard bands (mg/dL): very low <54; low 54 to <70; in range 70–180 inclusive; high >180 to 250 inclusive; very high >250. mmol/L = mg/dL ÷ 18.018.

## `glucose.report` v1 (`AnalyticsCore/GlucoseReport.swift`)

Timeline: each pair of adjacent readings at most 10 min apart is a straight piece from value *a* to *b* over *dt* seconds, cut at the window edges. Nothing is extrapolated past the first or last reading.

- Requested time *T* = elapsed time of the window (23 or 25 h on a DST day). Observed time *O* = Σ *dt*. Missing = *T* − *O*.
- Coverage = *O* / *T* × 100. Below 70% the report is low confidence (reporting rule, not a clinical cutoff).
- Band time: on each piece, the time with the value inside the band's limits, solved exactly on the line. Band % = band time / *O* × 100. The five bands add up to 100 before rounding when *O* > 0.
- Your range and your tight range (ADR 0003): same method, both limits included. Separate metrics.
- Mean = Σ *dt*(*a*+*b*)/2 / *O*. E[G²] = Σ *dt*(*a*²+*ab*+*b*²)/3 / *O*. SD = √max(0, E[G²] − mean²). CV = 100 × SD / mean.
- GMI (%) = 3.31 + 0.02392 × mean (mg/dL). Only for windows ≥ 14 days (one hour less for DST) with coverage ≥ 70%. An estimate, not HbA1c.
- *O* = 0: mean, SD, CV, band % and GMI are unavailable (nil), never 0.
- Comparison: current minus previous window of equal elapsed length; percentages in percentage points, glucose in mg/dL (converted for display).

## `glucose.agp` v1 (`AnalyticsCore/AGP.swift`)

- 288 slots of 5 min of local clock time. Each local day is read at each slot's clock time from the timeline; no value in a gap.
- Percentiles 5, 25, 50, 75, 95: Hyndman–Fan type 7 (*h* = (*n*−1)*p*; linear between the order statistics around *h*).
- A slot needs at least 5 days; with fewer it has no percentiles.
- DST: a clock time that does not exist that day gives no value; a repeated clock time is read at its first occurrence.

## `glucose.daily` v2 (`AnalyticsCore/DailyRange.swift`, ADR 0015, ADR 0021)

- One `glucose.report` per local day, midnight to midnight, cut at now. Coverage of today is of the time up to now.
- v2 removes the running 7-day figure of v1. The other figures are the same.
- Week: `glucose.report` over the days of a week, Monday to Sunday, that lie in the window.
- Partial day: cut by the window, or coverage below 70%.
- Below range = very low + low. Above range = high + very high.

## Windows (`AnalyticsCore/ReportWindow.swift`)

- Presets 1, 3, 7, 14, 30, 90 days: end now, start at the same local clock time N calendar days before.
- Each day: today, cut at now, and the N − 1 whole local days before.
- Custom: whole local days, first to last, cut at now. All windows are half-open [start, end).

- Insulin: whole local days, today included and partial.

## `insulin.basal` v1 (`AnalyticsCore/BasalReconstruction.swift`, ADR 0008)

Segments without overlap over [start, end). First match wins:

1. Suspension with a reported end: 0 U/h. Without one: unknown until the next temp basal, resume or bolus.
2. Temp basal, cut by the next temp basal or suspension. Rate = `amount` / time when the record ran uncut and the amount is plausible, else the uploaded rate.
3. Schedule of the profile version in effect (estimate), only between signs of Loop activity ≤ 30 min apart, neither with a suspended pump, inside the downloaded time.
4. Unknown. It has no rate and adds no units.

Units = Σ rate × seconds / 3600. Records from 48 h before the window are read, so doses running at its start count.

## `insulin.report` v1 (`AnalyticsCore/InsulinReport.swift`, ADR 0008)

- Known units of a day = basal (reported + estimated) + boluses with an amount. An event at an end belongs to the next day.
- Basal coverage = known basal time / elapsed time × 100 (23 or 25 h on a DST day). Nil without time.
- Complete day: ended, fully downloaded, basal coverage ≥ 95%, an amount for every bolus. Only then is there a total.
- Daily averages = Σ over complete days / number of complete days. Nil without one, never 0.
- Basal and bolus share = part of the complete days' units × 100.
- Bolus count, total and mean: all boluses with an amount in the window, by kind (automatic, manual, unknown).
- Net basal = reconstructed − scheduled, over time where both are known.
- Hourly means: whole local hours with fully known basal and no bolus of unknown amount. Nil without one.
- Units per kg per day = mean over complete days of total / weight in effect that day. Nil without a weight.

Golden tests: I01–I05, T01 and T02 for insulin in `Packages/AnalyticsCore/Tests/InsulinReportTests.swift`.

## `glucose.episodes` v1 (`AnalyticsCore/GlucoseEpisodes.swift`, ADR 0009)

Crossings of 70 or 180 mg/dL are solved on the line. An episode starts with ≥ 15 min in a row outside the limit. A return of < 15 min does not end it. A return of ≥ 15 min or a gap does. Exactly 70 or 180 is not outside.

## `analysis.windows` v1 (`AnalyticsCore/TimeWindows.swift`, ADR 0009)

- Occurrences: whole, finished, inside the range, on the chosen start days, at local clock times (DST safe).
- Glucose: `glucose.report` over all occurrences together. Coverage is of their total time.
- Change = glucose at the end − at the start. Nil in a gap. Median over occurrences with a value.
- Windows with a low or a high: occurrences with ≥ 1 episode, of those with ≥ 70% coverage.
- Insulin and carbs: sums with the rules of `insulin.basal` and `insulin.report`. An event exactly at the end is not in the window (T02).
- Manual bolus without carbs: no carb entry within ± 30 min.

## `analysis.meals` v1 (`AnalyticsCore/Meals.swift`, ADR 0009)

- Meal: carb entries ≤ 15 min (or 0, 30) after its first entry. Followed for *L* = 3 h (or 2, 4).
- Start value = median of readings in [meal − 15 min, meal]. Nil without one.
- Peak = highest value on the observed line in [meal, meal + *L*), first time it is reached. Rise = peak − start value.
- Area = ∫ max(0, glucose − start value) d*t*, exact on the line, mg/dL · min (shown in glucose unit × h). Only with full observation.
- Return = first time after the peak at or below the start value: "at" when all time since the peak was observed, else "by". "Not in this time" only when the rest was observed.
- Medians: finished meals with a start value, full observation and no other meal within *L* before or after.

## `analysis.mealentries` v1 (`AnalyticsCore/MealEntries.swift`, ADR 0011)

- Time: [meal − 30 min, end of the window), the same as for the boluses of `analysis.meals`. No sum or result of that metric changes.
- Entries: manual and unknown-type boluses, boluses without an amount (unknown, not zero) and carb entries. Automatic boluses are only counted.
- Together: one bolus and one carb entry with the bolus in [saved − 5 s, saved + 2 min], where "saved" is `userEnteredAt` of the carbs. The closest pair first, one to one. Also one record that holds both. Never from the time of the carbs alone.
- A partner outside the time is shown with its entry, and is not in the sums.
- Another meal: carbs that are not part of the meal by the grouping rule.

## `insulin.onboard` v1 (`AnalyticsCore/InsulinOnBoard.swift`, ADR 0010)

- Part left after *e* minutes, with *t* = *e* − 10, *D* = 360 and peak *P* = 55 (Fiasp, Lyumjev) or 75 (Humalog, NovoRapid): 1 for *t* ≤ 0, 0 for *t* ≥ *D*, else 1 − *S*(1 − *a*)((*t*²/(τ*D*(1 − *a*)) − *t*/τ − 1)e^(−*t*/τ) + 1), where τ = *P*(1 − *P*/*D*)/(1 − 2*P*/*D*), *a* = 2τ/*D*, *S* = 1/(1 − *a* + (1 + *a*)e^(−*D*/τ)). Loop's curve and presets.
- Moment: the first manual bolus in [meal − 30 min, meal + 15 min), else the meal. Doses at that moment or later are not included.
- Boluses: Σ units × part left, by kind, over the 370 min before. Basal: ∫ rate × part left, from `insulin.basal`, in steps of at most 5 min. The same with the scheduled rate gives the scheduled part; the difference is "above or below schedule".
- Meal bolus: the sum of manual boluses in the same time around the meal. Never in the total.
- Unavailable: basal when more than 1 s of the 370 min is unknown; boluses when one has no amount; both when treatments for the time are not downloaded. The total needs both.
- Loop's own value: the last one for a time, and uploaded, in the 15 min before. Loop counts scheduled basal as zero.

## `analysis.mealbasal` v1 (`AnalyticsCore/MealBasalComparison.swift`, ADR 0010)

- Meals as in `analysis.meals`, always followed for 4 h. Used: comparable, start value ≥ 70 mg/dL, total insulin on board known.
- Sorted by basal on board (equal values by time) and cut in three groups of equal size, give or take one. No result with fewer than 15 meals.
- Went low: lowest observed value < 70 mg/dL. All other values are medians.

## `analysis.forecast` v1 (`AnalyticsCore/ForecastEvaluation.swift`, ADR 0009)

- Error = forecast − measured, at 15, 30, 60 and 120 min after the forecast was issued. Mean error (MAE) = mean |error|, RMSE = √mean(error²), bias = mean error with its sign.
- Forecast value: linear between its points. Nil outside them. Measured value: the timeline, else the nearest reading within 150 s.
- Eligible: target time before now and inside the forecast. Coverage = compared / eligible × 100.
- One forecast per issue time. "No later entries": no carbs and no manual, unknown-type or unknown-amount bolus in (issue time, target].

## `replay.grouping` v1 (`AnalyticsCore/ReplayBuilder.swift`, ADR 0017)

- Reported cycle: an upload with a Loop section and `loop.timestamp`; anchor = that time. Upload-only: a Loop section without it; anchor = `created_at`, not counted as a cycle. No Loop section: context only.
- One cycle = same non-empty `device` and exactly the same cycle time. Original = earliest upload time, then lowest record ID; the others are alternates, oldest first. Without a device every upload is its own anchor.
- A later upload of the same cycle with a failure reason different from the original's: upload-only at its upload time, flagged as repeating the earlier cycle time.
- Flags: no device; another anchor at the same cycle time; uploaded more than 60 s before its cycle time.
- Order: anchor time, reported before upload-only, record ID. An anchor belongs to `[start, end)`; a day is a local calendar day.
- Cache read by upload time, `[start − 6 h, end + 6 h)`.
- Reading at the anchor: latest measured at or before it, at most 60 min earlier; freshness from the display-only policy (10 / 15 min).
- Forecast: rejected when empty, when an element is not finite or when the interval is not a positive finite number. Read from its own start; nil outside its points.

- Choosing a time: the nearest anchor, the earlier of two equally near. More than 2.5 min (half of Loop's 5-minute cycle) from every anchor: a gap, and no cycle is chosen.

Golden tests: `Packages/AnalyticsCore/Tests/ReplayTests.swift`, `Persistence/Tests/ReplayTelemetryTests.swift`.

## `replay.outcome` v1 (`AnalyticsCore/ReplayOutcomeEvaluation.swift`, ADR 0017)

- Horizons: +15, +30, +60 and +120 min after the anchor of a reported cycle. Upload-only anchors have no outcome.
- Forecast value: the cycle's own forecast at that time, read from the forecast's own start. Never a later forecast, never past its last value.
- Measured value: on the glucose line (readings at most 10 min apart joined), else the nearest reading within 150 s, the earlier on a tie. Same rule as `analysis.forecast`, one shared function.
- Only readings before the review time are used, also for the line. A target at or after it is "not yet observed" and keeps the forecast value.
- Error = forecast − measured, in mg/dL; converted only for display.
- Order of reasons: no cycle time, no forecast, past the forecast, not yet observed, no reading.
- Later entries: carbs, boluses (manual, automatic, without amount) and overrides in `(anchor, min(anchor + 2 h, now)]`. Listed, never blamed. "None" only when the treatment download covers that time.
- Evidence (PR 3, values unchanged): the times of the readings behind each measured value, the reading at the target or the two around it on the line, or the nearest reading.

Golden tests: `Packages/AnalyticsCore/Tests/ReplayOutcomeTests.swift`, `ReplayContextJoinTests.swift`.

Earlier forecasts (PR 4, `AnalyticsCore/ReplayHistory.swift`) are displayed, not scored: no error, average or trend is computed from them. The forecasts of the 1–6 reported cycles before the chosen one, each from its own start; upload-only anchors, forecasts not stored and rejected forecasts are left out and counted. Reported IOB and COB lanes: one point per cycle at the value's own time, runs broken after more than 10 minutes, nothing filled in. Golden tests: `ReplayHistoryTests.swift`.

## replay.search v1

Lists the cycles (`replay.grouping` anchors) of a range that meet any chosen criterion, oldest first, cycles at the same time by ID. Each criterion is a fact of the cache, never a ranking or a clinical label:

- **Failure reported**: the shown upload of the cycle has a failure reason that is not blank. The text is not searched.
- **Upload without a cycle time**: an upload-only anchor.
- **Forecast error**: the `replay.outcome` v1 signed error at the chosen horizon (15, 30, 60 or 120 min) is at least the chosen size either way (inclusive). A target not yet observed, without a reading, beyond the forecast, without a forecast or on an upload-only anchor never matches.
- **Pump reported suspended**: `suspended` is true. Not reported is not suspended.
- **More than one upload**: the cycle has alternates.
- **No reading in the 10 minutes before**: the latest reading at or before the anchor is more than 10 minutes older (`GapPolicy` bridged gap), or there is none.

Range: the last N local days up to today (default 14), never before the oldest saved Loop upload; read 3 days at a time. At most 500 results listed. Golden tests: `Packages/AnalyticsCore/Tests/ReplaySearchTests.swift` (RP21, with a 90-day fixture of about 26,000 cycles).

## Cycle export v1

`ReplayExport` (ADR 0017, PR 6): a description of the cache, not a metric. Cycles, forecasts and outcomes exactly as replay shows them (`replay.grouping` v1, `replay.outcome` v1); nothing is added up or ranked. Missing values are empty, never 0. Golden tests: `ReplayJournalExportTests.swift` (RP23).

## `replay.context` v1 (`AnalyticsCore/ReplayContextJoin.swift`, ADR 0017)

Reconstructed from the cache when the cycle is shown, and labelled as such. Not what Loop knew at the time.

- Profile: the version with the latest start at or before the anchor; of equal starts, the one listed later. Versions without a start are left out. Before the first known version: unknown. A later version never fills an earlier time.
- Upload time of a profile: `srvCreated`, else `created_at`. More than 60 s after the anchor: marked "uploaded after the cycle". None reported: "upload time not reported".
- Scheduled basal and correction range: from that version's schedule at the anchor, in the profile's time zone. The chart's scheduled basal uses the version in effect at each time.
- Override: the latest logged override running at the anchor (no end logged: still running).
- Logged temp basal: the latest started at or before the anchor, if its planned end is after it. Kept apart from the command in the upload; nothing is added up or converted.
- "None logged" only when the treatment download covers the anchor; else unknown.
- Other uploads of a cycle: compared field by field with the shown one (IOB, COB, eventual, forecast, command, automatic bolus, failure, pump). Never merged.

## `analysis.changes` v1 (`AnalyticsCore/SettingsChanges.swift`, ADR 0009)

- Change: profiles that differ in a field both report. One per local day. Changed and changed back on one day is no change.
- Windows: *n* whole local days before and after the day of the change, *n* = min(asked, days to the next or previous change, today, first known settings, downloaded time).
- Values: `glucose.report` and `insulin.report` on each side. Difference = after − before.

## `analysis.sites` v1 (`AnalyticsCore/Sites.swift`, ADR 0012)

- Site: [site change, next site change). Changes ≤ 30 min apart are one, at the last time. The last site ends now and is in use.
- Above forecast = mean of (measured − forecast) 60 min after issue, over forecasts issued at the site whose target is there too. One per issue time. Left out: carbs in (issue − 3 h, target], a manual, unknown-type or unknown-amount bolus in (issue, target], no measured value on the timeline. Nil with fewer than 48 forecasts (24 for one day).
- Insulin used = (reconstructed basal + boluses) / (scheduled basal + Σ carbs / carb ratio at that time) × 100. Nil when basal is known for < 90% of the time, a bolus has no amount, or a carb ratio is missing.
- Compared: ended, 24 h to 5 days, both values known, and ≥ 5 other such sites.
- Limit = median of the others + max(floor, 2 × 1.4826 × median distance from that median). Floors: 10 mg/dL and 10 points.
- Possible poor site: both values above their limit. From the start: the first 24 h and the rest are above the glucose limit. Got worse: the first 24 h are not, the rest is, and the difference is ≥ 10 mg/dL. Otherwise no clear pattern.
- Days: 24 h each from the change, at least 20 h. By day of wear: medians over compared sites, nil with fewer than 5.

## `analysis.atlas` v1 (`AnalyticsCore/Atlas.swift`, `AtlasMap.swift`, ADR 0014)

- Day: a whole local day that is over, with ≥ 70% coverage. Night after: 00:00–06:00 of the next day, unknown when not over or < 70% covered. Low: a `glucose.episodes` low in it.
- Glucose: mean per clock half hour, nil when < 15 min of it was observed. Difference of two days = mean over the half hours of both of |value − closest value of the other day within ± 1 h|. A half hour counts only when the other day is known for that whole time, so a gap is not a difference.
- Insulin: running sum by clock hour of (reconstructed − scheduled basal + boluses). Nil when basal is known for < 90% of the day or a bolus has no amount. Carbs: running sum of logged grams. Nil without an entry. Difference = mean over 24 hours of |difference of the sums|.
- Total difference = weighted mean (0.6 / 0.2 / 0.2) of the three, each divided by its median over all pairs. A part that is nil for a pair is left out of it.
- Closest days: the 3 smallest total differences, from 14 days. Unlike the others: smallest difference > max(1.5 × median, median + 2 × 1.4826 × median distance from it), over all days.
- Map, from 28 days: FastMap start, then 300 SMACOF steps, turned so the widest direction is horizontal and higher mean glucose is on the right. Lines: Gaussian density at 10, 25, 40, 55, 70 and 85% of its peak.

Golden tests: `Packages/AnalyticsCore/Tests/AtlasTests.swift`.

## `live.pod` v1 (`AnalyticsCore/PodStatus.swift`, ADR 0018)

- Omnipod: `pump.manufacturer` is "Insulet". Start of the pod: the newest site change that is not in the future, changes ≤ 30 min apart counted as one. Unknown when it is 80 h old or older.
- Expires = start + 72 h. Stops = start + 80 h. Only for an Omnipod with a known start. An estimate.
- Reservoir, the first that applies: the number in the newest upload with a pump section; the last number of this pod, with its time; "50+ U"; not reported.
- A number uploaded ≤ 15 min after the start belongs to the pod before.
- "50+ U" only when: Omnipod with a known start, upload since the start and ≤ 15 min old, no pump message, and all device statuses since the start downloaded.

Golden tests: `Packages/AnalyticsCore/Tests/PodStatusTests.swift`.

## `analysis.quality` v1 (`AnalyticsCore/DataQuality.swift`, ADR 0009)

| Flag | Rule |
|---|---|
| Gap | > 10 min between readings, also at the edges of the range |
| Repeated / conflicting | Readings < 30 s apart with the same / a different value |
| Future | > 5 min after now |
| Unchanged | The same value for ≥ 60 min, between 41 and 399 mg/dL |
| Jump | One reading ≥ 30 mg/dL from both neighbours, in the same direction |
| Fast drop and rebound | Fall ≥ 3 mg/dL/min over ≥ 10 min, then a rise as fast, within 60 min |

No reading is changed or removed.

Golden tests: P01, T02 and the rules above in `Packages/AnalyticsCore/Tests/AnalysisTests.swift`.

Golden tests: G01–G06, T01, T02 in `Packages/AnalyticsCore/Tests/GlucoseReportTests.swift`, with fixtures in `Tests/Fixtures`.
