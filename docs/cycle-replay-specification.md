# Loopus — Historical Cycle Replay (Black Box)
**Proposed feature specification · v1.2 · 2026-12-21**

v1.1: the former "Later" items (successive forecasts, IOB/COB lanes, searchable episodes, annotation journal, cycle export) move into this feature (§9, §11). v1.2: they are split into PR 4, PR 5 and PR 6. Controller simulation, counterfactual dosing and long-term archival stay out.

Target: Udushu/Loopus, native iOS (SwiftUI), existing read-only Nightscout cache. This is a standalone implementation brief for the coding agent, not authorization to modify the repository or therapy. Owner approval is required before opening the new Phase 5 scope under AGENTS.md. Approved for PR 1 on 2026-12-23 (ADR 0017).

## 1. Product goal

Answer: **What did Loop report at a particular historical instant, what was its forecast, what commands did it report, and what actually happened afterward?**

The feature is a retrospective diagnostic recorder, not a simulator or replacement controller. It does not calculate a hypothetical dose, infer a hidden decision rule, alter settings, send treatments, provide alarm functionality or claim that a reported command was delivered. It cannot reconstruct all internal Loop inputs or its exact knowledge from Nightscout alone.

Primary jobs:
- Inspect an unexpected excursion, manual intervention, apparent controller interruption or unexplained glucose response.
- Compare the original forecast from one cycle against later measured glucose, without replacing that forecast with a newer one.
- Inspect the historical reported insulin, carbohydrate, profile and pump context with provenance and timestamps.

## 2. Existing implementation to reuse

Read SPECIFICATION.md, AGENTS.md, PRODUCT.md and docs/metric-definitions.md before coding.
- Persistence/Sources/Models.swift: DeviceSnapshot already contains sourceID, createdAt, device, hasLoop, loopAt/name/version, IOB/COB and their timestamps, eventual glucose, enacted rate/duration/time/received/bolus volume, failure reason, and optional pump fields. StoredPrediction contains the original forecast values, start time and interval.
- Persistence/Sources/LoopusDatabase.swift: existing latestDeviceSnapshot, prediction, forecasts and reportedIOB reads; forecasts is an aggregate helper that filters on createdAt, drops no-forecast snapshots, and limits values. Do not use it as the cycle list.
- Packages/Domain/Sources/Analysis.swift: LoopForecast and LoggedEvent; LoopForecast currently falls back to upload time when cycle time is absent. Replay must retain that distinction.
- Packages/AnalyticsCore/Sources/GlucoseTimeline.swift, ForecastEvaluation.swift, BasalReconstruction.swift and settings/profile helpers: reuse established, versioned policies where appropriate.
- App/Data/LiveData.swift: ReportLoader is the existing credential-free, Sendable adapter boundary. NightscoutStore and DemoStore must both provide replay data.
- App/Analysis/AnalysisView.swift: existing navigation pattern includes a dedicated Atlas detail row. Add a Replay row in the same section, not a sixth tab.
- Packages/NightscoutClient/Sources/DTOs.swift and docs/capability-matrix.md: verify optional fields, timestamp and units semantics. Forecast spacing is presently an assumption; enacted duration units remain unverified.
- Existing database schema has site/createdAt index and prediction keyed by site and snapshot ID. Reuse schema; a site/loopAt index may be added if profiling warrants it.

Read-only GET allowlist, local processing, synthetic fixtures, privacy rules and existing analytical invariants remain binding. No new server or endpoint is required for MVP.

## 3. User experience

### 3.1 Navigation

Primary: Analysis → **Cycle replay**.
Default: latest cached day, newest available timestamp, 6-hour visible history; immediately show historical date and cache state. Date picker/calendar bounded by known cached data (up to the current cache horizon); previous/next day controls. Within selected day, choose a cycle using chart selection, previous/next arrow buttons or a scrubber. Initially snap to a real cycle timestamp, not an evenly spaced invented cycle.
Secondary (follow-up): from a meal episode, forecast error, quality flag, reported event or day detail, open replay with its historical anchor; from Live, open replay around historical reading selection without changing Live behavior.

### 3.2 Screen layout (portrait)

```text
‹ Analysis       Cycle replay
Sat, Dec 19    ‹  date picker  ›
[3h] [6h] [12h] [24h]       [Reveal outcome]

 mmol/L       Historical glucose + selected forecast
 12 ┤               ···············  original forecast
 10 ┤           ╭──●┊      ────────  later observations (optional)
  8 ┤     ╭─────╯   ┊
  6 ┤─────╯         ┊
    └───────────────┼───────────────────── time
       carbs  ○     │  ○
       bolus   ▮    │      ▮
 basal (U/h) ──┐ ┌──┊──┐    ┌─   separate axis
 quality      ░░    │
                 09:20 selected

 [‹ cycle]  ──────●────────  [next ›]
 Reported cycle 09:20:00 · uploaded 09:20:32
 Source: Loop • original uploaded snapshot
 | Glucose   | IOB       | COB       |
 | 8.7 mmol  | 1.35 U    | 38 g      |
 | Forecast  | Command   | Pump      |
 | 6.5 mmol  | 1.2 U/h   | Reported… |
 Context: historical profile / override, when available
 Outcome comparison        +15 / +30 / +60 / +120 min
 [Evidence and timestamps]  [Other uploads]
```

Illustrations are synthetic; no real patient values. Use existing Field guide design tokens, typography, colors, Dynamic Type and chart components. Do not add decorative badges or permanent explanations where labels suffice.

Chart:
- Left: measured glucose through the selected cycle. Right: that cycle's original forecast, dashed and labelled. Reveal outcome toggle (default OFF) optionally reveals later measured glucose as solid thin line and later events. Distinguish actual, future-from-anchor, gap and forecast by style as well as color.
- Align chart lanes for carb, bolus, enacted basal and optional reconstructed basal with independent U/h axis. Label reported command vs estimated basal. Unknown spans hatched; no bridging CGM gaps beyond the existing 10-minute rule.
- Anchor is a vertical selection line. Tapping a reading or dragging selects nearest eligible cycle in the visible range; show offset when not simultaneous. A tap in a cycle gap must not imply a cycle existed there. If distance exceeds half the expected nominal cycle period, present nearest previous/next actual upload or explicit gap. Seek by index using slider; accessible buttons always available.
- Keep selected anchor on changing zoom or reveal state. Crossing between days is explicit. Default viewing window ends at anchor for past observations, with available forecast extending the right edge; allow outcome window up to 120 minutes for MVP. Future wall-clock readings never shown.
- Avoid drawing all historical forecasts simultaneously. Only selected forecast is rendered by default; successive-forecast comparison is PR 4 (§11.1).
- Support large text, VoiceOver reading selected cycle time, source, status and key values; touch targets ≥44pt. No blinking or alarm colors/semantics.

### 3.3 Cycle inspector

Use compact rows, expandable evidence rather than raw technical JSON.

| Field | Display and semantics |
|---|---|
| Cycle time | Reported loop.timestamp, or explicitly “upload time only; cycle time not reported” |
| Upload time | Nightscout created_at, separate from cycle time |
| Source | Device/uploader discriminator where available, Loop name/version |
| Glucose/trend | Closest measured sample at or before anchor; age and source; label “preceding CGM reading”, not guaranteed Loop input |
| IOB and COB | Exact snapshot values, their own timestamps/ages, negative IOB preserved |
| Original prediction | Forecast start, horizon, eventual forecast value when reported; no extrapolation |
| Enacted basal | Reported rate, enacted timestamp, receipt flag, duration only if units verified; command, not proof of delivery |
| Enacted automatic bolus | Reported command volume, never counted as insulin delivered |
| Cycle status | Explicit failure reason if associated with the snapshot; otherwise “status reported / no failure reason reported / unknown”, not implied success |
| Pump state | Optional suspended/bolusing, reservoir and battery; source timestamp or unknown; false vs nil distinct |
| Context | Profile in effect retrospectively, schedule, override, logged carbs / boluses; evidence and timestamps |
| Outcome | Actual glucose and signed forecast error per available horizon; later events and gaps |

No fake explanation of why Loop dosed. Distinguish two layers explicitly: **reported in the snapshot** and **historical context reconstructed from current cache**. A profile uploaded after the anchor can describe retrospective context but must not be presented as information known to Loop at that instant. A later corrected treatment must not be claimed to have been known then. Do not imply a pump receipt flag confirms delivery.

## 4. Data contract and temporal semantics

### 4.1 Conceptual immutable Domain models

Names and exact signatures may be adapted to repository conventions. Do not pull Persistence or SwiftUI into AnalyticsCore.

```swift
enum ReplayAnchorKind: Sendable { case reportedCycle, uploadOnly }

struct ReplayAnchor: Sendable, Hashable {
    let sourceID: String          // opaque local ID, never displayed in logs
    let anchorAt: Date
    let uploadedAt: Date
    let kind: ReplayAnchorKind
    let sourceDiscriminator: String?
}

struct ReplayTelemetry: Sendable {
    let anchor: ReplayAnchor
    // Domain fields mapped from existing DeviceSnapshot, all optional
    // Include iobAt, cobAt, enactedAt, pumpClock, and original forecast.
}

struct ReplayWindow: Sendable {
    // Ordered anchors + bounded CGM/treatment/profile context + coverage.
    // Immutable result scoped to one local cache/site and input revision.
}

struct ReplayOutcome: Sendable {
    let horizonMinutes: Int
    let targetAt: Date
    let forecastMgdL: Double?
    let actualMgdL: Double?
    let signedErrorMgdL: Double?
    // exact / interpolated / nearest observation, actual timestamps;
    // unavailable reason (not yet observed, gap, no forecast, no match).
}
```

Use canonical mg/dL (Double), U, U/h, g, UTC Date. Convert glucose only at display using existing 18.018 conversion. Use half-open queries [start,end), calendar-aware local-day boundaries including DST. Timezone defaults to the existing report calendar, visible in date selection. The past is not reinterpreted with current therapy settings.

### 4.2 Selecting snapshots and cycles

1. For the chosen range query by reported loopAt where present; separately query upload-only records by createdAt. Do not silently treat those records as real cycles. Include failures/no-forecast records.
2. Group repeated uploads only if they share a demonstrated cycle identity (site, stable uploader/device discriminator, exact reported loopAt). Do not merge different known devices at the same timestamp; if discriminator missing/conflicting, conservatively retain records and indicate ambiguity. Distinct uploads are not necessarily distinct cycles.
3. Deterministically choose earliest complete *original report* with stable tie-break on createdAt then sourceID. “Complete” here means identity/timestamp present, not all optional values. In practice prefer earliest recorded snapshot in the group, even if some fields absent. Do not select a later snapshot just because it has more populated fields. Show duplicate count; allow inspection of alternate uploads in evidence detail. Never merge fields from different reports into a synthetic original. Conflicting forecast/command values remain separate. If server edits overwrote earliest revision, label “earliest retained upload”; immutable original payload history is not guaranteed.
4. A stale repeated loop timestamp plus subsequent failure is an alternate upload/event, not proof that a new cycle happened at the old timestamp. Reveal it separately at upload time with association uncertainty.
5. No-loop device-only records may be shown as context, not as confirmed cycles.
6. Do not use reported upload success or missing records as proof of actual pump operation. Negative IOB is valid; unknown stays nil.

### 4.3 Time anchors and context join

- Compare actual preceding CGM against anchor: latest valid measuredAt ≤ anchor. No interpolation using a future reading for anchor glucose. Include reading age and future/clock-skew flags, and suppress stale values or label age using existing freshness definitions. Acquisition/ingestion time is not sensor time.
- Inspect IOB/COB of the selected upload, no cross-snapshot forward fill; show explicit field time if available, otherwise snapshot time as fallback labelled. If field timestamp is after anchor, mark later-reported rather than known at anchor.
- A prediction belongs to exactly its source snapshotID. Use stored startAt and interval, not the cycle timestamp as the forecast origin. Check finite values and valid spacing. Current DTO's compactMap of malformed forecast values may shift time indices: reject malformed forecast rather than compressing holes, or preserve explicit missing positions. Test before claiming exact traces; existing 5-minute spacing assumption must be disclosed until verified.
- Profile and override lookup uses historical effective intervals and event times. Distinguish record's event time, availability/creation time and upload/modification metadata when reliably available. Where provenance insufficient, label reconstructed context and unknown applicability. Never backfill today's profile into historical gaps.
- Treatment lanes show reported/logged events only with existing deduplication policy and evidence classification. A later-uploaded record with earlier event time does not prove prior availability. No delivered total calculated from command volumes.
- Do not expose raw note text, raw credentials, host, raw records or opaque IDs in screenshots or exports. Failure reasons must be sanitized, truncated and presented as reported; unknown/sensitive content can be replaced by a generic message.

## 5. Outcome comparison

For selected reported cycle c, evaluate horizon t = c.anchorAt + h; h ∈ {15, 30, 60, 120} minutes. The forecast must actually span t; no extrapolation or substitution with later forecasts. Upload-only records may show a forecast trace but suppress cycle-relative error unless its issuance time can be established.
- If t ≥ captured review-now, show “not yet observed”.
- Reuse existing ForecastEvaluation/GlucoseTimeline matching rules: actual interpolated from permitted adjacent readings (gap ≤10 min) or nearest valid reading within ±150 s, with explicit match method and timestamps. Do not combine sources ambiguously. Preserve target vs measured time and ensure actual observation is after anchor and before review-now.
- error = forecast(t) − actual(t). Show signed deviation in selected display units. Positive means forecast was higher than later measurement, negative means lower.
- Show later carbs, manual/automatic boluses, overrides and gaps as context; presence is descriptive, not attribution. Absence means “none logged” if the download is covered, else unknown. Later treatment and controller action may affect measured outcome.
- Default Reveal outcome OFF; when turned on, chart and outcome panel show only measured values that actually exist after the anchor. No confidence band invented.
- Forecast error is a retrospective comparison, not a measure of treatment efficacy, nor a pure measurement of model calibration.

## 6. Implementation architecture

1. **Domain**: add CycleReplay.swift for immutable telemetry/anchor/outcome types; reuse glucose and time types. Establish distinct statuses for reported, reconstructed, unknown, no data, future.
2. **Persistence**: add bounded snapshot list and selected snapshot/prediction read (LEFT JOIN or dedicated lookup, preserving snapshots without forecasts). Use site scope in every query. Query reported loopAt and separate createdAt fallback; add index only if EXPLAIN/profiling supports need. Never fetch 90 days of full predictions on screen load. Retrieve all forecast points for selected record via existing prediction. Fetch day metadata and selected chart window; include boundary samples and necessary preceding context. Preserve optional booleans. Use consistent read snapshot where possible; transactional consistency or revision check/retry if separate queries race.
3. **AnalyticsCore**: add pure ReplayBuilder.swift and ReplayOutcomeEvaluation.swift, optionally extract shared forecast matching utility so existing report and replay agree. Deterministic ordering/grouping, timestamp checks, preceding CGM association, context join and outcome computation. No UI/network/GRDB imports. Version replay metric/policy.
4. **App data layer**: extend ReportLoader (or a sibling ReplayLoader with same design) with credential-free Sendable closures; map Persistence data to Domain in NightscoutStore. Add deterministic DemoStore fixture with multiple cycles, duplicate upload, missing cycle time, failure, gap, later treatment and negative IOB. Add ReplayModel @Observable with immutable result, load task cancellation, cache keyed by site/source revision, chosen date, timezone and visible window. Selection and outcome toggle should not trigger whole-history recomputation. Clear on disconnect/site switch and guard against outdated async results.
5. **UI**: App/Analysis/CycleReplayView.swift, ReplayChart.swift, CycleInspectorView.swift. Use existing chart lanes, reading picker, theme, DetailRow, note and range patterns. Format only in views; calculation in AnalyticsCore. Navigation via dedicated Analysis detail row.
6. **Documentation**: new ADR accepting replay scope and explicit limitations, SPECIFICATION.md requirements/milestone, docs/metric-definitions.md (replay.outcome v1), capability-matrix rows for timestamps and command semantics, changelog. Do not silently change the existing Phase 5 freeze.

Performance proposed for owner verification: cached list for a day <1s; select a cycle and update chart <250 ms on supported iPhone; no blocking SwiftUI main actor; cache bounded by selected day/window, no unbounded raw reads. No additional Nightscout network traffic for replay. Cancel on navigation/date changes; demonstrate with 90-day synthetic fixture containing approximately 26k five-minute cycles plus repeated uploads and treatments.

## 7. Empty, partial and error states

| Condition | Required behavior |
|---|---|
| CGM available, device status unavailable | “No Loop telemetry in this period”; show CGM without fabricated cycles |
| Device status, no prediction | Inspector works; forecast/outcome unavailable |
| Upload time only | Explicit fallback marker, not counted as a cycle; no cycle-relative error |
| Failed or stale cycle | Show reported reason or age, never imply confirmed success |
| Insufficient context | Individual missing fields, no blanket replacement with zero |
| Recent cache sync incomplete | Label partial/loading; separate per-collection coverage and cache revision |
| Offline | Use cached historical data with last sync; no network-error overlay blocking inspection |
| No past readings or outcome gap | No interpolated line across gap; outcome unavailable |
| Disconnect or site switch | Cancel tasks, discard displayed result and cached selection; no cross-site leakage |
| Demo | Clearly labelled synthetic throughout |

## 8. Acceptance and test matrix

Add pure Swift golden tests, Persistence tests and UI tests using only synthetic data. Use existing CI workflows (core-test and ios-ci); inspect synthetic screenshots at standard and accessibility text sizes.

| ID | Fixture / expected |
|---|---|
| RP01 | Same cycle three uploads, same known source → one reported cycle, three originals/alternates retained; earliest upload selected deterministically |
| RP02 | Same timestamp different sources → separate anchors; missing source ambiguity not silently merged |
| RP03 | Missing loopAt → upload-only; failure without forecast still visible; no fabricated successful cycle |
| RP04 | Negative IOB, missing COB, false suspended vs missing suspended → -IOB preserved; unknown never zero or false |
| RP05 | Forecast start differs from cycle time; sample exact forecast at horizon based on cycle anchor, do not shift start |
| RP06 | Invalid internal forecast element, nonfinite data, invalid interval → reject/retain missing index, never compress time |
| RP07 | Pre-anchor glucose 100, subsequent 110 → anchor context 100; later reading only in outcome |
| RP08 | Forecast 120 mg/dL, actual 100 at +30min → +20 mg/dL or +1.11 mmol/L; no use of newer forecast |
| RP09 | Actual in 30-min gap outside ±150s → unavailable; future target unavailable; no extrapolation |
| RP10 | Later carb logged and later manual bolus → markers only when revealed, context flags; no causal claim |
| RP11 | Current profile differs from historical profile → historical schedule; late upload flagged reconstructed |
| RP12 | Enacted command and reported actual treatment coexist → command not added as delivered; unverified duration not converted |
| RP13 | UTC midnight, DST spring/fall and exact boundary → one correct local display/report membership, no duplicate selection |
| RP14 | Site A/B share same record IDs → strict isolation, disconnect cancels outstanding tasks and clears view |
| RP15 | Sync revision changes, rapid date switches → latest request wins, no stale async result shown |
| RP16 | 90-day dense fixture → bounded fetch, responsiveness target measured, scrubbing reuses data |
| RP17 | UI opens Analysis → Cycle replay, selects date/cycle, previous/next, toggles outcome, shows field evidence; accessibility equivalent controls |
| RP18 | No telemetry, offline cache, partial fields, failed cycle and demo → each screenshot and VoiceOver labels truthful |

Owner validation on device: inspect a few historical cycles against actual Loop/Nightscout records, only record match/mismatch categories, field availability and whether timestamps/commands agree. Do not share raw data, values or credentials in repository or AI prompts. Existing glucose and insulin validation gates stay open until independently completed. No claims of clinical validation.

## 9. Delivery plan

**PR 1 — Data foundations:** ADR approval, domain models, bounded repository query, synthetic replay fixtures, grouping/provenance tests. No new endpoint, no UI required.
**PR 2 — Replay MVP:** navigation, date selection, chart/slider, inspector, selected original forecast, optional outcome layer, empty states and UI tests. TestFlight owner review.
**PR 3 — Context and diagnostics:** historical profiles/overrides, source details and alternate uploads, outcome matching method, deep links from existing historical screens; validate on owner device.
**PR 4 — Forecast history and IOB/COB lanes (§11.1, §11.2):** successive-forecast comparison and reported IOB/COB lanes in the replay chart. Tests RP19, RP20. Starts after PR 3 is merged and reviewed on device.
**PR 5 — Searchable episodes (§11.3):** structured local search of cycles that opens replay at the anchor; `replay.search v1`. Test RP21. Starts after PR 4 is merged.
**PR 6 — Annotation journal and cycle export (§11.4, §11.5):** local notes per anchor and the read-only export with the health-data warning, together because the export's note opt-in depends on the journal. ADR for journal storage and export privacy. Tests RP22, RP23. Starts after PR 5 is merged; owner reviews the export file on device.
**Out of scope, unchanged:** no deterministic controller simulation or counterfactual dosing (AGENTS.md read-only invariant). Long-term archival of immutable snapshots needs explicit privacy/retention approval and is outside this feature.

Definition of done (per PR, and for the feature after PR 6): both CI workflows green, synthetic screenshots, documented assumptions, no secrets or live data, no write requests, owner installs TestFlight and checks a representative historical cycle; limitations remain visible.

## 10. Coding-agent handoff

> Read AGENTS.md and SPECIFICATION.md in full. Treat this brief as a proposed addition requiring the owner's scope approval; preserve all read-only, privacy and evidence invariants. Inspect existing DeviceSnapshot, StoredPrediction, LoopForecast, ReportLoader, database access and historical analytics. Implement PR 1 only, with deterministic synthetic tests and an ADR draft; do not add new Nightscout endpoints or modify therapy logic. Keep original uploaded forecasts distinct from later measurements and unknown values distinct from zero. Do not infer delivery from enacted commands. Report fields whose real availability remains unverified. Run core-test and ios-ci and report actual evidence; keep changes small and do not start PR 2 until review. Update documentation as appropriate.

Reference repository: https://github.com/Udushu/Loopus
Source files cited above correspond to the reviewed repository structure; confirm current main before implementation.

## 11. PR 4–6 — Extended review tools

Same invariants as §1–§8: read-only, local processing, original forecasts kept distinct from later measurements, unknown never zero, commands never delivery. All calculation in AnalyticsCore; no new Nightscout endpoint or network traffic.

### 11.1 Successive-forecast comparison (PR 4)
- Toggle in the replay chart: show the forecasts of the N cycles before the anchor (default 3, max 6), each tied to its own snapshot and drawn from its own startAt/interval. Lighter, labelled by cycle time; selected forecast stays prominent.
- Only reported cycles (§4.2); upload-only records and rejected forecasts (RP06) excluded with a count shown.
- No averaging, blending or "trend of forecasts" metric. Read predictions only for the visible cycles (bounded, by snapshot ID).

### 11.2 Historical IOB/COB lanes (PR 4)
- Lanes under the chart from each snapshot's reported IOB/COB at its own field timestamp (reuse `reportedIOB` and add a COB equivalent). Step or point markers, no smoothing.
- No forward fill across snapshots beyond the existing gap rule; gaps hatched. Negative IOB drawn below zero on its own axis. Label "reported by Loop", not reconstructed.

### 11.3 Searchable episodes (PR 5)
- Local search of cycles in the cache by structured criteria only: failure reason reported, upload-only, forecast error at a horizon above a chosen threshold, pump suspended reported, duplicate uploads, CGM gap at anchor. Results list opens replay at that anchor.
- Deterministic, versioned criteria (`replay.search v1` in metric-definitions). No ranking by "badness", no clinical labels, no free-text search of notes or failure-reason text.
- Bounded: search one selected range (default 14 days, max the cache horizon), cancellable, off the main actor; meets the 90-day fixture target.

### 11.4 Local annotation journal (PR 6)
- The owner can attach a short text note to a cycle anchor (site + anchor time + source discriminator, not the opaque sourceID alone).
- Storage follows the WeightStore precedent: local file with complete file protection, excluded from backups, never sent; scoped per site and cleared on disconnect/site switch per §7. No sync, no upload to Nightscout.
- Notes are the owner's words, visually distinct from reported data and never fed into any calculation.
- Excluded from export unless the owner turns on "include my notes" for that export (§11.5).

### 11.5 Read-only cycle export (PR 6)
- Export a selected cycle or range: anchors, reported fields with timestamps and provenance, original forecast points, matched outcomes with method, coverage. Reuses CSVExport conventions (ADR 0007); mg/dL with the display unit noted.
- Before sharing: an explicit warning that the file contains health data and leaves the app's protection. Share sheet only, user-initiated; no automatic destination.
- Never included: tokens, Nightscout host or URLs, opaque record IDs, raw JSON, raw treatment notes. Failure reasons sanitized as in §4.3. Journal notes only on explicit opt-in.
- Demo exports carry "synthetic": true.

### 11.6 Additional tests
| ID | Fixture / expected |
|---|---|
| RP19 | Three successive forecasts with different startAt → each drawn from its own start; upload-only and rejected forecasts excluded and counted |
| RP20 | IOB/COB lanes with negative IOB, missing COB and a gap → no zero fill, no bridging, negative preserved |
| RP21 | Search criteria on a fixture → exact expected anchors, stable order, cancellation on range change; 90-day fixture within target |
| RP22 | Journal note on site A not visible on site B; cleared on disconnect; not in backups; not in export without opt-in |
| RP23 | Export of a synthetic range → expected rows; no host, token, opaque ID, raw note or unsanitized failure text; warning shown before share |

### 11.7 Documentation per PR
- PR 4: capability-matrix rows for COB timestamps; metric-definitions note that successive forecasts are displayed, not scored; CHANGELOG.
- PR 5: metric-definitions entry `replay.search v1`; CHANGELOG.
- PR 6: ADR amendment (or new ADR) for journal storage and export privacy rules; CHANGELOG.
- Each PR: SPECIFICATION.md milestone status, screenshots, limitations and next steps.
