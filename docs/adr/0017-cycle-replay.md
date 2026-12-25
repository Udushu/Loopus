# ADR 0017: Cycle replay, one past Loop cycle as it was reported

Status: accepted for PR 1 (owner approved the scope and asked for PR 1 on 2026-12-23). PR 2–6 are planned, each reviewed before the next starts.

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
- **A new `loopAt` index.** Not needed while cycle and upload times are close; to be measured with the 90-day fixture in PR 2.

## Limits
- Nightscout keeps the latest revision of a record. "Earliest retained upload" may not be the first version Loop sent.
- `device` is the only source discriminator. Two phones uploading under the same name cannot be told apart.
- A rejected forecast and no forecast both show as "not stored".
- A repeat uploaded more than 6 hours after its cycle is not grouped with it.
- Enacted duration stays as uploaded; its unit is unverified (`docs/capability-matrix.md`).
- Tested with synthetic data only. Glucose and insulin validation gates stay open.
