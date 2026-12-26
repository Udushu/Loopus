# Nightscout Analytics — iOS product and engineering specification

Version 1.0 | 2026-12-11 | Working name: Nightscout Analytics

## 1. Instructions to the coding agent

Build a native, read-only iPhone application for a parent monitoring a person using DIY Loop with Dexcom G7 and Omnipod 5. The existing Nightscout Pro instance is the data source. The developer works on Windows and has an Apple Developer membership and experience distributing Loop via GitHub Actions/TestFlight. No physical Mac is available. Build incrementally; do not attempt all phases in one pull request. Start with the infrastructure milestone and demonstrate a signed TestFlight build before adding complex features. This specification is the source of truth; document deviations in ADRs. Do not require any real patient data or credentials for CI. Use synthetic fixtures.

### Goals and non-goals
- Provide a fast, readable live dashboard and trustworthy historical reporting, including Glooko-style insulin consumption and time-of-day analysis.
- Make the provenance, completeness and uncertainty of every analytical result visible.
- Run analytics locally; no mandatory additional server, account, subscription, telemetry or AI service.
- Never send commands to Loop, change pump settings, create treatments, deliver insulin, or calculate recommended doses. Retrospective analytics are descriptive and investigational, not treatment recommendations.
- Not a replacement for primary CGM/pump alarms. No claims of continuous background monitoring.
- Initial scope: single patient/site, iPhone, English, mmol/L default, mg/dL option, local timezone configurable (default device timezone). iOS 17+ proposed baseline; confirm supported dependencies before implementation.

## 2. User experience

Five tabs: Live, Reports, Insulin, Analysis, Settings. Native SwiftUI navigation, system light/dark mode, Dynamic Type, VoiceOver, accessible chart summaries, no reliance on colour alone. Use consistent time axes and units. Empty, partial, stale, error and offline states must be explicit. Never render a missing measurement as zero. All charts support tap/drag inspection and date range selection as appropriate. Use synthetic demo mode without requiring login.

| ID | Screen | Requirements | Priority |
|---|---|---|---|
| L01 | Live | Current glucose, source timestamp, age, trend arrow, measured slope, connection state | P0 |
| L02 | Live chart | 3/6/12/24h glucose, shaded configurable reporting range, gaps, meal and bolus markers (tap to inspect; last 24 h list without totals); distinct future Loop prediction | P0 |
| L03 | Loop telemetry | IOB (including negative values), COB, eventual glucose, loop cycle age, delivered/enacted basal where present (current basal row, and a basal panel aligned in time with its own U/h axis: temp basals set by Loop and the scheduled rate), pump reservoir/battery/pod status if available | P1 |
| L04 | Live | Range status under the current reading, in words and an icon: below, in or above your range; very low and very high by the standard limits. Hidden when stale. Display only, not an alarm (ADR 0006) | P0 |
| L05 | Loop telemetry | Loop target (correction range) with its source, profile schedule or override; active profile name and start, or "none found" (ADR 0006) | P1 |
| L06 | Live | Concise chart setting: hides the chart legend and gap labels, keeps the gap hatching and the accessible summary (ADR 0006) | P1 |
| L07 | Live | Chart settings: a dot on each reading in the 3 h view, and the values of the highest and lowest reading in view; vertical scale auto, 2–16 or 2–22 mmol/L, never cutting off a reading; time axis as clock hours or hours from the current reading (ADR 0006) | P1 |
| R01 | Reports | 1/3/7/14/30/90 days and custom date ranges; mean, SD, CV, GMI, TIR/TAR/TBR, coverage | P0 |
| R02 | Reports | Time in bands for each day as stacked columns (ADR 0015, ADR 0021), daily glucose overlays, AGP percentiles, hourly distribution, weekday/weekend and period comparison | P1 |
| I01 | Insulin | Total daily insulin, basal and bolus breakdown, automatic/manual/unknown boluses, daily stacked bars, coverage and estimation status | P1 |
| I02 | Insulin | Scheduled vs reconstructed basal, hourly delivery, suspension time, auto-bolus counts, carbohydrate totals, optional user-entered weight for U/kg | P1 |
| A01 | Analysis | Configurable recurring time windows, overnight and school-day analysis, meal excursion summaries | P2 |
| A02 | Analysis | Loop prediction error, settings-change comparison, data quality flags, retrospective response analysis (the last one in Phase 5, ADR 0009; pod sites earlier, ADR 0012) | P2 |
| A03 | Analysis | Atlas: whole days compared with each other on the phone, a map of days and the closest days of each (ADR 0014). Kinds of days and checked findings follow. Descriptive only, no prediction | P2 |
| A04 | Analysis | Cycle replay: one past Loop cycle as it was uploaded (cycle and upload time, IOB/COB, original forecast, reported commands, pump state), then what was measured. Never a simulation, a dose or proof of delivery (ADR 0017, `docs/cycle-replay-specification.md`) | P2 |
| S01 | Settings | Site URL, read-only token, connection test, units, timezone, reporting ranges, refresh and cache preferences | P0 |
| S02 | Settings | Data coverage by collection, last successful sync, diagnostics without secrets, CSV export, delete local data | P1 |
| X01 | Extras | Home Screen widget, small and medium: latest glucose, trend, range words, age, stale mark, insulin on board with Loop's age, chart with Loop's forecast, the app's colour settings (ADR 0019). Watch companion and Live Activities; optional supplementary notifications only after delivery limitations tested | P3 |

Live layout: glucose and age at top, trend and graph next, followed by IOB/COB/eventual glucose cards and pump/Loop status. Distinguish observed glucose from forecasts using dashed lines and explicit labels. Insulin chart uses separate units/axis or aligned panel; never overlay misleadingly scaled units. Reports show date window, coverage and definitions alongside metrics. Use manual refresh (pull to refresh; no toolbar button, ADR 0006) plus foreground polling (configurable, default 60 seconds), exponential backoff and jitter on errors. On opening, the newest glucose and device status come first and each collection shows as it arrives. iOS may also run an occasional background refresh, at times it chooses; it is never monitoring or an alarm (ADR 0013). Proposed stale thresholds: warning after 10 minutes, stale after 15 minutes from source timestamp; configurable display-only thresholds, not clinical alarms. Device-status freshness independent of glucose freshness.

## 3. Architecture and repository

Use Swift, SwiftUI, Swift Charts, URLSession with async/await, GRDB/SQLite, Keychain, Swift Testing or XCTest, XcodeGen and fastlane. Pin dependencies and CI tool versions. Prefer structured concurrency and actors for synchronization. Separate pure Swift analytics from iOS-only UI/storage so core tests can run on Linux/Windows where supported. No third-party chart or analytics dependency without justification.

```text
NightscoutAnalytics/
  AGENTS.md
  README.md
  SPECIFICATION.md
  project.yml
  App/                     # SwiftUI composition, navigation, view models
  Packages/
    Domain/                # normalized types, units, clocks
    NightscoutClient/      # HTTP, auth, version adapters, DTOs
    AnalyticsCore/        # deterministic, pure Swift calculations
  Persistence/             # GRDB, migrations, queries, sync checkpoints
  Tests/Fixtures/          # synthetic JSON and expected results
  Tests/Integration/
  UITests/
  fastlane/
  .github/workflows/       # core-test, ios-ci, testflight
  docs/                    # ADRs, API mapping, metric definitions, validation
```

Dependency direction: UI → application services → domain interfaces; adapters implement interfaces; AnalyticsCore depends only on Domain. Use injectable clock, HTTP transport and repository interfaces. UI must not calculate clinical statistics directly. Analytics inputs and outputs should be immutable, deterministic and versioned. Cache derived reports by input revision, metric version, range and timezone; invalidate on late updates or changed preferences. Perform expensive queries off main actor; cancellable report computation. No microservices.

## 4. Nightscout integration

Prefer API v3, support v1 through explicit adapters only when tested. Validate against the deployed instance's version and OpenAPI documentation. Nightscout Pro documents exchange of a read-only access token at `GET /api/v2/authorization/request/{accessToken}` for API3 authentication on supported deployments. Treat the resulting bearer token as sensitive; refresh according to server response and retry a failed authentication at most once. Confirm exact response and expiry semantics against real server documentation. Do not assume v1 and v3 share query syntax or response envelopes.

| Collection | v3 path | Use |
|---|---|---|
| Glucose | /api/v3/entries | CGM samples, source, trend |
| Treatments | /api/v3/treatments | Carbs, boluses, temp basal events, notes, profile changes where present |
| Device telemetry | /api/v3/devicestatus | Loop status, IOB/COB, predictions, pump data where present |
| Profiles | /api/v3/profile | Historical therapy schedules when available |
| Capabilities | /api/v1/status | Server version, capabilities and configuration hints; verify availability |

Implement only allowlisted GET requests. No generic write API; no direct database access. HTTPS only, normal certificate validation, reject cross-origin redirects carrying credentials, preserve any legitimate base URL path, redact credentials from URL logs (especially token exchange), errors, crash reports and exports. Store access token in Keychain, never UserDefaults or CI. Do not request admin secret. Use separate site identifiers to prevent mixing data when site changes.

### Sync and schema discovery
1. Establish connection, discover available collections and permissions. Record server and uploader versions if exposed.
2. Initial backfill: latest 24h first, then up to 90 days in bounded pages, cancellable and resumable. Allow manual older backfill subject to retention.
3. Verify pagination, sort order, response envelopes and filter syntax using the server schema. Use stable cursors or timestamp plus identifier where supported; never assume timestamp alone is unique.
4. Incremental synchronization with overlapping time windows (initial proposal: 48h for treatments/telemetry, 24h for entries), modification timestamps where supported, and periodic reconciliation of older cached ranges. Persist per-collection checkpoints transactionally with upserts. Handle edits/deletions when server exposes reliable evidence; otherwise flag limitations and allow explicit re-sync. Never infer deletion from a truncated response.
5. Handle 401/403, 429 with Retry-After, 5xx, malformed records, empty pages, out-of-order arrivals and network loss. Preserve cached data on failures, show last successful sync. Server retention may differ by collection; report coverage separately.
6. Produce a capability matrix from redacted representative records before enabling insulin analytics: field path, type, units, event semantics, uploader/version, availability and confidence. No patient-specific JSON in GitHub, AI prompts or CI artifacts. Provide a local diagnostic/export with explicit consent.

## 5. Data model

Store canonical glucose in mg/dL (Double), insulin in U, basal rate in U/h, carbohydrates in grams, timestamps as UTC instants. Convert glucose at display boundary using 18.018 mg/dL per mmol/L, consistent throughout. Use half-open intervals [start,end), calendar-aware local days, IANA timezone identifiers; handle 23/25-hour DST days and travel. Retain original units and raw provenance. Never reinterpret old records with today's settings.

| Entity | Essential fields |
|---|---|
| RawRecord | site, collection, source ID, modification time, ingestion time, payload, schema version, parse warnings |
| GlucoseSample | ID, measuredAt, glucoseMgDL, trend, source, quality flag, raw reference |
| TreatmentEvent | ID, eventAt, type, optional carbs/insulin/rate/duration, source, raw reference |
| InsulinDose | ID, start/end, kind (basal/manual bolus/auto bolus/unknown), intended amount, confirmed amount optional, evidence level, source links |
| BasalSegment | start/end, scheduled rate, enacted rate optional, delivered amount optional, evidence level, profile version |
| ProfileVersion | effective interval, timezone, basal/ISF/ICR schedules, targets, insulin model metadata when available |
| DeviceSnapshot | timestamp, cycle time, IOB, COB, eventual BG, status fields optional, raw reference |
| Prediction | cycle ID, generatedAt, timestamped forecast points, provenance |
| SyncState | site, collection, checkpoint, last success, errors, coverage intervals |
| AnalysisResult | metric ID/version, value optional, units, interval, sample count, coverage, evidence level, assumptions, warnings |

Store source IDs with uniqueness constraints scoped to collection/site; content fingerprints only as fallback, never merge different legitimate events merely because amounts/timestamps match. Preserve unknown fields and reject invalid values without crashing. Negative IOB is valid in Loop; it is not negative delivered insulin. Use database migrations, indexes on site/time/type and transactional batches. Use iOS file protection, exclude sensitive cache from backups by default, avoid network telemetry, provide local delete/reset. Exports must be user-initiated with warning that they contain health data.

## 6. Analytics requirements and mathematical definitions

### 6.1 Glucose statistics

Use a common quality-filtered timeline for all metrics. Proposed initial policy: connect adjacent valid measurements by linear interpolation only if separated by at most 10 minutes; longer gaps unknown. Clip segments to report bounds; do not extrapolate beyond first/last observation. Calculate threshold crossing times analytically for duration-weighted TIR. Publish policy/version. Show valid observation count, observed duration and percentage coverage; flag <70% coverage as low confidence (proposed reporting rule, not clinical cutoff). Preserve raw data and offer an explicit quality-filter toggle; do not silently remove suspected compression lows.

Default standard reporting bands (mg/dL, exact boundary rules): <54 very low; 54 to <70 low; 70 to 180 inclusive in range; >180 to 250 inclusive high; >250 very high. Display conventional mmol/L labels approximately 3.0, 3.9, 10.0, 13.9. Custom target range is a separate metric, never confused with standard TIR or Loop correction target.

- Coverage = observed duration / requested duration × 100%.
- TIR/TBR/TAR = duration in band / observed duration × 100%; missing time excluded and shown separately. Five bands must sum to 100% before rounding if observed duration >0.
- Mean = integral of glucose over observed duration / observed duration. For linear segment endpoints a,b and duration dt: first moment dt(a+b)/2; second moment dt(a²+ab+b²)/3. SD = sqrt(max(0, E[G²] − E[G]²)); CV = 100 × SD/mean. Explicitly label duration-weighted convention; external reports may use sample-weighted conventions.
- GMI (%) = 3.31 + 0.02392 × mean glucose (mg/dL). Label as estimate, not HbA1c; only show for at least 14 days with adequate coverage (initial 70% rule).
- AGP: interpolate to fixed 5-minute local-time bins without bridging gaps; compute 5th/25th/50th/75th/95th percentiles across days with documented quantile interpolation. Display day count per bin; suppress sparse percentiles (proposed minimum 5 contributing days), warn about DST repeated hours and document how they are aggregated. Use 14+ days for default AGP.
- Date comparison: absolute difference in percentage points for TIR, absolute glucose differences, comparable coverage and identical metric settings. No claims of causality.

### 6.2 Insulin accounting (critical validation gate)

Distinguish **confirmed delivered**, **reconstructed estimate**, **unknown** and **recommended/commanded only**. Never label an enacted recommendation or a scheduled rate as confirmed delivered insulin. Loop can upload bolus records before delivery is confirmed; reconcile against later evidence when present. Build an event precedence/state machine only after verifying uploader semantics. Do not count IOB, recommended bolus, prediction output, or repeated device snapshots as deliveries.

Reconstruct non-overlapping basal intervals by splitting at schedule changes, temp basal starts/ends/replacements, suspension/resumption and report boundaries. When reliable event semantics establish coverage, integrate rate × duration in hours. A replacement temp basal truncates the previous one; zero-rate temp is zero only for its known active interval. After expiry, revert to schedule only if evidence supports that assumption and label as estimated. Do not add temp basal on top of scheduled basal unless source explicitly represents a delta. Missing historical profile, unknown suspension end, data gap or ambiguous event means unknown interval, not assumed zero. Bolus classification requires explicit evidence; otherwise unknown category. Reconcile duplicate representations across treatments and device records conservatively; retain audit trail. Distinguish partial/cancelled bolus and intended amount from actual amount.

Outputs: daily and period totals, basal/manual/automatic/unknown bolus splits, scheduled baseline (separate comparator), net basal deviation, suspension minutes, counts and means, grams logged, optional U/kg/day (weight entered with effective date). Daily averages identify partial days; show known subtotal rather than total when completeness is insufficient. Basal interval coverage and bolus evidence completeness reported separately; do not invent a completeness percentage for events that cannot be observed. Report daily insulin against Glooko/pump history using matched intervals and documented reconciliation. Never claim full insulin accounting if Nightscout cannot supply sufficient evidence.

### 6.3 Engineering analytics

- Time windows: configurable local recurring intervals, weekdays/weekends, default illustrative overnight 00–06, breakfast 06–09, school 09–14, afternoon 14–18, evening 18–24. Support crossing midnight; apply coverage rules per window. Report TIR, mean, CV, logged carbs, insulin evidence and interventions. Use user-editable windows, not hardcoded clinical assumptions.
- Meal episodes: anchor on logged carb event, group entries only by a documented configurable rule; report baseline glucose, observed peak, time to peak, incremental AUC using trapezoidal integration, return-to-baseline time if observed, and concurrent insulin evidence. Proposed baseline median of valid observations in prior 15 minutes; configurable 2/3/4-hour observation windows. Mark overlapping meals, missing baseline, gaps and confounding activity. Do not recommend prebolus timing or dose.
- Overnight: duration and frequency of observed lows/highs, glucose drift, suspension and correction activity with coverage. Separate descriptive patterns from causation.
- Forecast validation: archive each forecast with issuance time, compare to subsequent observed readings at 15/30/60/120 minutes when forecast points exist. Match within ±2.5 minutes or interpolate within permitted gap, record matching policy. Report MAE, RMSE, signed bias, N and coverage by horizon. Do not use forecasts issued after the target time; avoid leakage. Observed outcome includes subsequent insulin/carbs, so forecast error is not a pure model calibration measure.
- Settings change comparison: reconstruct historical versions, compare equal-duration windows before/after, mark mixed settings and confounders (illness, meals, activity, sensor changes where logged). No causal claims.
- Data quality: flag duplicate/conflicting readings, gaps, stale timestamps, abrupt isolated drops/rebounds and possible sensor artifacts. Explain flags; do not diagnose compression lows, alter raw samples or replace primary CGM readings.
- Retrospective insulin-response research: describe selected episodes and distributions of observed response, with confounding and coverage; no calculated personalized therapy settings, dose recommendations, or exportable pump profiles. OpenAPS Autotune may be studied as a reference for assumptions and validation, not executed as a dosing recommendation engine. Keep research modules disabled until validated with synthetic data and reviewed by a qualified clinician if intended for treatment decisions.

## 7. Validation and acceptance criteria

Use hand-calculated golden fixtures and independent cross-checks. Tests must run without real Nightscout access. Separate correctness, data availability and clinical validity. Synthetic fixture results are not proof of clinical effectiveness.

| Test | Fixture / expected result |
|---|---|
| G01 | Constant 100 mg/dL for 60 min with 5-min samples including boundaries: mean 100, SD 0, TIR 100%, coverage 100% |
| G02 | Linear 60→80 mg/dL over 10 min: 5 min below 70, 5 min in range, mean 70, SD sqrt(100/3) ≈ 5.7735 |
| G03 | 30-minute gap: no integration across gap; missing duration excluded from TIR and shown as missing |
| G04 | Exact threshold values 54,70,180,250 classified consistently; band durations sum to observed duration |
| G05 | No samples or one isolated sample: duration metrics unavailable, not zero |
| G06 | GMI formula at mean 150 mg/dL = 6.898%, displayed 6.9% if eligibility met |
| I01 | Scheduled 1 U/h over 60 min; verified replacement temp 2 U/h during minutes 15–45: reconstructed 1.5 U, baseline 1 U |
| I02 | Verified temp 2 U/h 00:00–00:30 replaced at 00:15 by 0 U/h until 00:45; known schedule 1 U/h thereafter: reconstructed 0.75 U in hour |
| I03 | Same bolus in two source records with verified common ID: counted once; recommendation-only record contributes zero delivery evidence |
| I04 | Unknown basal history or cancelled bolus without actual amount: known subtotal only; no fabricated total |
| I05 | Negative IOB remains negative, never subtracted from total delivered insulin |
| T01 | DST local day lengths 23/25h; report boundaries and basal integration use elapsed time |
| T02 | Events exactly at end boundary assigned to next interval; timezone travel and overnight windows verified |
| S01 | Pagination with equal timestamps, late arrival, edits, duplicate retries and restart: deterministic idempotent results |
| S02 | Auth expiry, 403, 429, network failure and malformed JSON: no credential leak, no data loss, useful error state |
| S03 | HTTP mock rejects all non-GET operations and unauthorized destination origins |
| P01 | Forecast [100,120], actual [110,100]: MAE 15, RMSE sqrt(250) ≈ 15.811, bias +5 (forecast minus actual) |
| U01 | Demo mode screenshots for all tabs, VoiceOver labels, large font, dark mode, no-data/stale states |

Performance targets (proposed, measure on actual supported device): cached live screen <1s, cached 90-day glucose report <2s, no main-thread bulk parsing, cancellable background sync. Test 90 days of 5-minute CGM (~25,920 records) plus realistic treatments/device snapshots. Document device and dataset. For real-data validation, compare aligned 7/14-day reports with Nightscout/Glooko locally, investigate discrepancies in sampling and event semantics; require user review before claiming equivalence.

## 8. Browser-only development and distribution

### Bootstrap
Create private repository and connect chosen AI coding agent (Codex or equivalent). Generate XcodeGen project, minimal SwiftUI demo, package tests and README. Use a stable bundle ID chosen by owner (placeholder `com.example.nightscoutanalytics`), app version and unique incrementing build numbers. Do not reuse Loop app's bundle ID or signing secrets. Register new identifier and App Store Connect app via browser. Check current App Store Connect SDK/Xcode requirements and select a compatible GitHub macOS runner with pinned Xcode version; do not assume a particular image stays available.

### Workflows
- `core-test.yml`: build/test pure Swift packages on supported runner, fixture checks, no secrets.
- `ios-ci.yml`: PR/push, generate project, resolve pinned dependencies, build unsigned for simulator, run unit/UI tests, upload redacted xcresult and synthetic screenshots. Use installed simulator selected from verified runtime list.
- `testflight.yml`: manual workflow_dispatch, protected branch/environment, explicit authorization, archive Release on macOS, sign distribution build, export IPA, upload using fastlane pilot/upload_to_testflight, report build number and processing status. No secret-bearing jobs on untrusted PRs. Use least-privilege permissions and pin third-party actions to reviewed commit SHAs. Separate deployment concurrency group.

Signing: use App Store Connect API key (key ID, issuer ID, private .p8) for authorized fastlane operations and separately provision Apple Distribution certificate and App Store provisioning profile. API key alone is not a signing identity. Prefer an encrypted fastlane match repository or CI-generated signing assets stored securely; document exact browser/CI bootstrap and certificate lifecycle. Use ephemeral keychain on runner, clean up on completion. Never commit private signing keys, passwords, access tokens, or patient data. Document manual Apple agreements, app metadata, export compliance and internal tester setup; these may require owner action. TestFlight builds expire after 90 days; document rebuild procedure. Do not assume upload equals successful processing or installability.

Provide exact setup steps in `docs/BUILD.md` after tool versions are selected, including required GitHub secrets, Apple portal operations, CI trigger, troubleshooting and costs/runner limits. Use no paid external service without approval. Test pipeline with synthetic app before production credentials or live data. Provide workflow logs and screenshots for remote debugging. If signing automation is blocked by account permissions, stop deployment milestone and report missing owner action; do not fabricate success.

## 9. Delivery milestones

| Phase | Deliverable | Exit gate | Status (2026-12-20) |
|---|---|---|---|
| 0 | Repo, project, synthetic demo, CI, signing docs, TestFlight | Owner installs demo on iPhone; CI green | Done. Owner installed TestFlight 0.1.0 build 5 |
| 1 | Read-only Nightscout connection, local cache, Live | Auth/pagination/stale tests pass; owner verifies live values | Done (PRs #11–#22, ADR 0005, 0006). Later: quick sync and background refresh (ADR 0013, PR #30), quieter Live and chart settings (PR #31), reading callout (ADR 0016, PRs #35–#37) |
| 2 | Glucose reports, export, AGP | Golden tests pass; documented external comparison | Merged (PR #23, ADR 0007); time in range each day added (ADR 0015, PR #33). Golden tests pass. Gate open: the owner's record in `docs/validation/external-comparison.md` is not filled in |
| 3 | Insulin reporting | Actual schema mapping and reconciliation complete; uncertainty visible; otherwise release partial reporting only | Merged as partial reporting (PR #24, ADR 0008). Gate open: owner's Data check, `docs/capability-matrix.md` and insulin comparison |
| 4 | Time windows, meals, prediction evaluation, profile comparisons | Synthetic validation, coverage/confounder handling verified | Merged (PR #25, ADR 0009), extended by insulin on board before meals (ADR 0010, PR #26), boluses and carbs of a meal (ADR 0011, PR #27) and pod sites (ADR 0012, PR #28) |
| 5 | Optional retrospective research and Apple integrations | Separate review; no treatment recommendations or alarm guarantees | Open for Atlas (ADR 0014): step 1, map and closest days, merged (PR #32); next kinds of days, then findings. Open for cycle replay (ADR 0017): PR 1 of 6, data foundations, merged (PR #40); PR 2, replay MVP, merged (PR #41); PR 3, context and diagnostics, merged (PR #47); PR 4, forecast history and IOB/COB lanes, merged (PR #48); PR 5, searchable episodes, merged (PR #51); PR 6, journal and export, in review. Background refresh (ADR 0013) was asked for on its own. Home Screen widget (ADR 0019, PR #44) asked for on its own, merged; its redesign with insulin on board and Loop's forecast in review. Watch, Live Activities, notifications and response analysis are not started |

For each milestone: small PRs, tests, changelog, updated docs, screenshot artifacts, list of limitations and next steps. Definition of done: reproducible build, reviewed tests, no leaked secrets, clear missing-data behavior, no writes to Nightscout, owner acceptance. Avoid speculative abstractions; implement MVP first.

## 10. Decisions requiring owner confirmation

Working name and bundle ID; minimum iOS version; cache retention; whether to enable CSV export (decided 2026-12-14: on, glucose and treatments, ADR 0007) and optional weight (decided 2026-12-14: on, stored on the phone only, ADR 0008); local display timezone and time windows; appearance preferences; any eventual paid infrastructure. Defaults above are proposals. No actual Nightscout instance, data export or credentials were inspected when preparing this specification. Automatic/manual bolus classification, profile history, prediction formats and actual-delivery evidence are explicitly unverified and must be confirmed in Phase 1. Do not assume Nightscout Pro retention, API version, or all Loop fields are available. Do not put real credentials into an AI chat.

## 11. Reference material

- Nightscout API v3 OpenAPI: https://github.com/nightscout/cgm-remote-monitor/blob/master/lib/api3/swagger.yaml
- Nightscout API v1 OpenAPI: https://github.com/nightscout/cgm-remote-monitor/blob/master/lib/server/swagger.yaml
- Nightscout Pro read-only API: https://my.nightscoutpro.com/knowledge-base/?p=using-nightscout-pro%2Fexport-and-api-access
- Nightscout retention/configuration: https://nightscout.github.io/nightscout/setup_variables/
- Loop Nightscout integration: https://loopkit.github.io/loopdocs/nightscout/overview/
- Loop bolus behavior: https://loopkit.github.io/loopdocs/operation/features/bolus/
- Loop source: https://github.com/LoopKit/Loop
- GitHub hosted runners: https://docs.github.com/en/actions/using-github-hosted-runners/about-github-hosted-runners
- XcodeGen: https://github.com/yonaskolb/XcodeGen
- Fastlane TestFlight: https://docs.fastlane.tools/actions/testflight/
- Fastlane signing: https://docs.fastlane.tools/actions/match/
- Apple TestFlight: https://developer.apple.com/testflight/
- International consensus on time in range: https://doi.org/10.2337/dci19-0028
- GMI definition: https://doi.org/10.2337/dc18-1581
- OpenAPS Autotune documentation (research reference): https://openaps.readthedocs.io/en/latest/docs/Customize-Iterate/autotune.html

## 12. First prompt to the AI coding agent

> Read SPECIFICATION.md in full. Implement Phase 0 only. Create AGENTS.md with the read-only and privacy invariants, the repository structure, XcodeGen project, a synthetic SwiftUI dashboard, core package tests and macOS simulator CI. Create a manually triggered TestFlight workflow and document all owner-side Apple signing steps; do not request or use real health data. Verify what can be verified by running tests, and report any unavailable runner, credentials or signing prerequisites. Do not start Phase 1 until the owner has installed the demo build. Open a small reviewable pull request with implementation, test evidence, screenshots where available, and unresolved decisions.
