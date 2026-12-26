# ADR 0017: Cycle replay, one past Loop cycle as it was reported

Status: accepted. PR 1 merged (PR #40), PR 2 merged (PR #41), PR 3 merged (PR #47), PR 4 merged (PR #48). PR 4 was asked for on 2026-12-25, before the owner's check of PR 3 on a device. PR 5 merged (PR #51). PR 6, journal and export, asked for on 2026-12-26.

## Context
The owner wants to look at one moment in the past and see what Loop reported then: the cycle time, IOB and COB, the forecast, the commands and the pump state, and afterwards what was measured. The owner's brief is in `docs/cycle-replay-specification.md` (v1.2).

Nightscout holds what was uploaded, not what Loop knew. One cycle can be uploaded more than once, an upload can lack a cycle time, two devices can report the same instant, and a failed upload can repeat an old cycle time. A forecast element that is not a number was dropped by the decoder until now, which moved every later value 5 minutes earlier.

Phase 5 was open for Atlas only (ADR 0014). The owner opened it for cycle replay too. The Atlas steps "kinds of days" and "findings" stay planned and are not started by this ADR.

## Decision
A retrospective recorder in Analysis, never a simulator. It does not compute a dose, guess why Loop dosed, send anything or claim that a command was delivered.

Delivery in six pull requests, each started only after the one before is merged:
1. **Data foundations** (this one): Domain types, grouping rules, a bounded cache read, the forecast decoding fix, synthetic fixture and tests. No UI.
2. **Replay MVP**: Analysis › Cycle replay, date and cycle selection, chart, inspector, the original forecast, the outcome toggle, empty states, UI tests.
3. **Context and diagnostics**: historical profiles and overrides, alternate uploads, outcome matching method, links from other screens.
4. **Forecast history and IOB/COB lanes.**
5. **Searchable episodes.**
6. **Annotation journal and cycle export**, with its own privacy decision.

Rules of PR 1 (`replay.grouping` v1, `docs/metric-definitions.md`):
- An upload with `loop.timestamp` is a reported cycle. Without it, it is upload-only: shown at its upload time and not counted as a cycle. Without a Loop section it is context only.
- Uploads are one cycle only with the same `device` and the exact same cycle time. Without a device they are never merged. Different devices at one instant stay apart and are flagged.
- The original is the earliest retained upload (upload time, then record ID). A later upload with more fields does not replace it, and fields are never merged. The others are kept as alternates.
- A later upload of the same cycle time with a new failure reason is shown at its upload time with "repeats an earlier cycle time", not as a cycle.
- The reading at an anchor is the latest one measured at or before it, at most 60 minutes earlier, with its age and display-only freshness. Never a later reading, never interpolated.
- IOB and COB show their own time, or the upload time labelled as such. A value timed after the anchor is "reported later".
- A forecast belongs to its own upload and is read from its own start and interval. A forecast with a bad element is rejected whole. The 5-minute interval is still an assumption and is marked so.
- Days are local calendar days, `[start, start of next day)`, 23 or 25 hours on a clock change.
- The cache is read by upload time, 6 hours either side of the interval, through the existing `createdAt` index. Forecast values are read for the selected upload only. No new endpoint, index or table.
- The decoder now rejects a forecast with a bad element (parser version 2). Rows cached by version 1 are marked "spacing not checked" until they are downloaded again.

## Approaches considered
- **Group by cycle time only.** Merges different devices and uploads without a device. Rejected.
- **Pick the fullest upload of a cycle.** Shows something that may not be the first report. Rejected; the earliest is kept and the rest are listed.
- **Keep missing forecast positions as gaps.** Would need a new storage format. Rejecting the forecast is simpler and never draws a value at a wrong time.
- **A new `loopAt` index.** Not needed while cycle and upload times are close. PR 2's 90-day synthetic test builds a day of 288 cycles well under a second; the database read itself is still to be measured on a device.

## PR 2: replay MVP

- Analysis › Cycle replay, a row under Atlas, not a new tab. One local day at a time, from the oldest downloaded Loop upload to today; the day before and after with buttons.
- The chart shows measured glucose before the cycle, the cycle's own forecast (dashed), the cycle line and the reported temp basals, boluses and carbs. Reveal outcome, off by default, adds readings and entries of the next two hours, never past now. A gap is shaded and never bridged.
- Choosing a cycle: a slider over the day's anchors, buttons for the cycle before and after, or a tap on the plot (nearest anchor; a gap says so and chooses nothing).
- The inspector keeps reported values (cycle and upload time, IOB and COB with their own times, forecast, command, pump, status) apart from context read now (the reading before the cycle). A failure reason is shown on one line, cut at 120 characters, and not at all when it looks like it holds an address or a key. Record IDs and the site are never shown.
- `replay.outcome` v1 compares the forecast with readings at +15/30/60/120 min. It shares its matching rule with `analysis.forecast`.
- `ReplayModel` reads one day off the main actor, keeps the last three, and drops everything when the site changes. The demo makes uploads on request, with a duplicate, a failure without a cycle time, a stale repeat and a cycle without a forecast in the last four hours.
- Not yet: the scheduled basal and profile, overrides and Loop settings of the time (PR 3), the forecast history and IOB/COB lanes (PR 4).

## PR 3: context and diagnostics

- A second layer under the inspector, "Context from the saved data", read now: the profile with the latest start at or before the cycle, its scheduled basal and correction range, the logged override and the logged temp basal running then (`replay.context` v1). A profile uploaded after the cycle is marked: it describes the time, but Loop may not have had it (RP11). Before the first known profile the context is unknown, never today's.
- The logged temp basal stays apart from the command in the upload. Nothing is added up, and the uploaded duration is not converted (RP12).
- The chart's basal lane adds the scheduled basal of the version in effect at each time, dashed, labelled as scheduled and not delivered.
- Source details (Loop name and version, device, pump model) in Evidence. Other uploads of a cycle get their own screen, compared field by field with the shown one.
- Each outcome names the readings its measured value comes from. The values of `replay.outcome` v1 do not change.
- Deep links: a meal (at its first carbs), an Atlas day (at noon) and a data-quality flag (at its start) open replay at the nearest cycle and say how far it is. Across a gap, the nearest on either side is shown and called a gap.
- Not in this PR: Loop's own override and settings sections of the device status are not decoded yet; the override shown is the logged treatment. A link from Live is not added, so Live does not change.
- Owner check on device: a few cycles against Loop and Nightscout, by match or mismatch category only (spec §8).

## PR 4: forecast history and IOB/COB lanes

- Earlier forecasts, off by default: the forecasts of the 1–6 reported cycles before the chosen one (3 by default), each from its own start and spacing, lighter and dotted, labelled by cycle time. The chosen forecast stays dashed and dark. Upload-only anchors are passed over, and forecasts not stored or rejected are left out; each is counted under the chart (RP19). Only those few forecasts are read, by upload. Displayed, never scored, averaged or blended.
- IOB and COB lanes, on by default: one point per cycle (the upload shown in replay), at the value's own time, as steps with a dot per value. A value with only an upload time has a hollow dot. Runs break where points are more than 10 minutes apart, and the time without a value is hatched: no zero fill, no bridging (RP20). IOB below zero is drawn below the zero line. Labelled "reported by Loop".
- The lanes come from the uploads already read for the day (`replayTelemetry`), not from a new query. That read covers the day and 6 hours on either side, so a 12 or 24 hour view of an early cycle is hatched before it.
- Not in this PR: values of later uploads of a cycle in the lanes; a tap on a lane value.

## PR 5: searchable episodes

- "Search cycles", from Analysis and from replay: the saved cycles of the last 1, 3, 7, 14 (default), 30 or 90 days, never before the oldest saved Loop upload, that meet any chosen criterion of `replay.search` v1: failure reason reported, upload without a cycle time, forecast error at a chosen horizon at least a chosen size, pump reported suspended, more than one upload, no reading in the 10 minutes before the cycle.
- Oldest first, the criteria met listed on each row; at most 500 listed, the rest counted. A row opens replay at its time, with the focus note. No ranking, no clinical label, no search of notes or failure text.
- Off the main actor, 3 local days at a time, each a bounded cache read (uploads with the 6-hour margin, readings, and forecasts only when the forecast criterion is chosen). Stop, another range, other criteria, another site or leaving the screen cancels it; nothing found for another range or site is shown (RP21).
- The forecast criterion uses `replay.outcome` itself on the readings after each cycle, so search and replay never disagree.
- The bulk forecast read keeps the first 30 values (145 minutes), enough for the 120-minute horizon.

## PR 6: journal and export

### My notes
- A short note (at most 500 characters, trimmed) on one cycle, in "My note" under the context. Shown apart from Loop's values: an accent bar, italic, labelled "your words, not from Loop". Never read by any calculation.
- The key is the site's opaque scope, the anchor time, the anchor kind and the source discriminator, not the opaque record ID: a cycle synced again under a new ID keeps its note, and an upload-only anchor at the same time is another cycle.
- Stored like the weights (ADR 0008): `LoopusPersonal/replay-notes.json` in Application Support, complete file protection, the folder excluded from backups, never sent. Disconnecting deletes the file, so a note of one site is never shown for another. A site can only be connected after a disconnect, and notes are looked up by site as well (RP22).
- Demo notes stay in memory and go with the app.

### Export
- From the replay toolbar: this cycle or this day. A sheet says what the files hold and warns that they contain health data and leave the app's protection once shared; "Export and share" opens the share sheet. No automatic destination. The temporary folder is deleted when the share sheet closes, as in ADR 0007.
- Four CSV files in the `CSVExport` conventions (RFC 4180, formula-safe text, UTC and local times): cycles (reported values with their times and how each time is known, commands labelled "not proof of delivery", failure text only as replay shows it), forecasts (every original point from its own start), outcomes (with method, measured-from times or the reason none), summary (format, policies, synthetic flag, range, coverage, display unit; values in mg/dL).
- Never written: tokens, the host or address, opaque record IDs, the device name, raw JSON, treatment notes. Notes only when "Include my notes" is on; it is off each time the sheet opens. Demo exports say `synthetic, true` and are named `loopus-demo-replay-…` (RP23).
- Forecasts are read for the range at once, up to 1,000 values each.

- Nightscout keeps the latest revision of a record. "Earliest retained upload" may not be the first version Loop sent.
- `device` is the only source discriminator. Two phones uploading under the same name cannot be told apart.
- A rejected forecast and no forecast both show as "not stored".
- A repeat uploaded more than 6 hours after its cycle is not grouped with it.
- Enacted duration stays as uploaded; its unit is unverified (`docs/capability-matrix.md`).
- Tested with synthetic data only. Glucose and insulin validation gates stay open.
