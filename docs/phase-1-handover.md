# Phase 1 handover: read-only Nightscout connection, local cache, Live

For the coding agent that builds Phase 1. Read `AGENTS.md` and `SPECIFICATION.md` first; this document does not replace them. Where it and the specification disagree, the specification wins unless an ADR says otherwise.

## 1. Where the project stands

- **Phase 0 is complete.** The owner installed TestFlight build 0.1.0 (5) from `main` (commit `d788a2e`) on their iPhone and confirmed it in December 2026. CI (`core-test`, `ios-ci`) is green on `main`.
- **What exists:**
  - A SwiftUI app with five tabs, running on synthetic data only (`App/DemoStore.swift`). It has the "Field guide" design system: `Packages/DesignSystem` and `App/Theme`, five palettes, light and dark.
  - The Live redesign: numeral, freshness ring, plate chart with gap hatches and leader labels, and the Loop and pump strips.
  - Settings with your range and your tight range (ADR 0003), Appearance and Palette.
  - Reports with time in bands by sample count; a first launch screen; Insulin and Analysis placeholders.
- **Swift package `Packages/`**, which has no third-party dependencies:
  - `Domain`: `GlucoseValue` (stored in mg/dL), `GlucoseBand`, `GlucoseTrend`, `GlucoseSample`, `HalfOpenDateInterval`, `WallClock`/`FixedWallClock`, `Freshness`/`FreshnessPolicy` (10 and 15 min) and `UserRange`.
  - `AnalyticsCore`: synthetic CGM and forecast, `Timeline.continuousSegments` (`GapPolicy`, 10 min), `SampleBandSummary` and `SampleCoverage`.
  - `NightscoutClient`: only `ReadOnlyPolicy.swift`, which holds `AllowlistedEndpoint`, `ReadOnlyRequestPolicy` (HTTPS, same origin, base path kept, GET only, no body), the `HTTPTransport` protocol and `PolicyEnforcingTransport`. There are no network calls yet.
  - `DesignSystem`: colour tokens and contrast tests.
- **Placeholders waiting for you:** `Persistence/README.md`, `Tests/Integration/README.md`, the Settings "Nightscout" section, and the disabled "Connect Nightscout" button on first launch (`App/FirstLaunchView.swift`).

## 2. Phase 1 scope and exit gate

From specification §9: **read-only Nightscout connection, local cache, Live.**

**Exit gate:** the auth, pagination and stale tests pass (S01, S02, S03 in §7), CI is green, a TestFlight build is installed, and **the owner verifies the live values** on their phone against Nightscout or the Dexcom app. You cannot verify real data yourself: you never see the site, the token or the records.

**In scope:**
- **Connection:** site URL, read-only token, token exchange, connection test, and server and capability discovery (S01 in §2).
- **API v3 client:** entries and devicestatus are needed now. Treatments and profile only need fetching and raw storage in Phase 1; their analytics belong to Phase 3.
- **GRDB cache:** raw records, glucose samples, device snapshots, predictions and sync state.
- **Sync:** backfill the latest 24 h first, then up to 90 days in bounded, resumable pages, then incremental sync with overlap (§4 "Sync and schema discovery").
- **Live on real data:** L01 and L02 (P0), and L03 (P1) where the fields exist.
- **Refresh:** manual refresh and foreground polling every 60 s, with exponential backoff and jitter. Show the last successful sync time.
- **Demo mode stays,** and remains the default when nothing is connected.

**Out of scope:** reports beyond the existing demo bands (Phase 2), insulin accounting (Phase 3), widgets, background refresh, notifications, CSV export, and S02 diagnostics (P1; do them later unless the owner asks).

## 3. Invariants that matter most in this phase

These are all in `AGENTS.md`. They are repeated here because Phase 1 is where they get tested for the first time.

1. **GET only, allowlisted paths only, through `PolicyEnforcingTransport`.** No request can bypass it, including the token exchange and any request after a redirect.
2. **The token never leaves the Keychain except inside a request.**
   - Not in UserDefaults, files, logs, errors, crash reports, screenshots, UI test output, fixtures or PR text.
   - The exchange URL `GET /api/v2/authorization/request/{accessToken}` has the token in its path. Redact it in every description of that URL.
   - The bearer token from the exchange is just as sensitive.
3. **Redirects:** refuse any redirect to another origin, and any redirect away from HTTPS. Implement this with a `URLSessionTaskDelegate` `willPerformHTTPRedirection` that returns `nil`, plus a test.
4. **No real data anywhere in the repo, CI or prompts.** Fixtures are synthetic, carry `"synthetic": true` (enforced by `core-test`), and are hand-made from the published API schema, not from the owner's site. Never ask the owner to paste a real record, URL or token into chat.
5. **Missing is never zero.** No readings means "unavailable", not 0. A missing IOB shows "—" or "unavailable". Negative IOB is valid.
6. **Not an alarm.** Polling runs in the foreground only. Never claim background monitoring.
7. **Store mg/dL as a `Double` and timestamps as UTC instants.** Keep the original units and the raw payload.

## 4. Things the specification says are unverified: confirm them first

The specification was written without access to any Nightscout instance (§10). Before you build on any of the following, read the v3 OpenAPI file (`lib/api3/swagger.yaml` in `nightscout/cgm-remote-monitor`, linked in §11) and the Nightscout Pro API page:

| Question | Why it matters |
|---|---|
| Token exchange response: field names, JWT or opaque, expiry (`exp`/`iat`) | Refresh timing; retry a failed authentication at most once |
| v3 response envelope (`status`, `result`) and error shape | Decoding and error states |
| Query syntax: `limit`, `sort` / `sort$desc`, `skip`, date filters (`date$gte` etc.), `fields` | Paging and backfill |
| Record identity: `identifier` vs `_id`, and whether `srvModified` / `srvCreated` exist | Uniqueness constraints and incremental sync |
| v3 `history` endpoints (changes since a modification time) | Better incremental sync and deletion evidence; each one is a **new allowlist entry** |
| `devicestatus` shape uploaded by Loop: `loop.iob`, `loop.cob`, `loop.predicted`, `loop.enacted`, `pump.*` | L03; record it in the capability matrix (§4 step 6) |
| Rate limits and `Retry-After` | Backoff |
| Retention per collection on Nightscout Pro | Coverage display; never assume 90 days exist |

Write down what you confirmed, with the source, in `docs/nightscout-api-mapping.md`. Make it a new file; the specification's `docs/` list expects an API mapping. Mark anything that only the owner's real server can confirm as **"to verify on device"**.

## 5. Suggested PR sequence

Each PR is small, carries tests and a CHANGELOG entry, and goes green in CI. Stack them if you like, but see §8 for how to merge a stack.

1. **Allowlist and transport hardening (package only).**
   - Add the token-exchange path to `AllowlistedEndpoint`. It is not there yet. It has a single variable segment, so give it its own matching rule, not a prefix match.
   - Add a `Redaction` helper for URLs and errors, and a `URLSessionTransport` with the redirect rule.
   - Extend the S03 tests: non-GET methods, other origins, paths outside the allowlist, a token-shaped string in error descriptions, and a redirect to another host.
2. **Auth and the v3 client (package only).**
   - DTOs for entries and devicestatus, with tolerant decoding: unknown fields are preserved and invalid values are rejected without crashing.
   - Bearer refresh, with one retry after a 401.
   - Typed errors for 401, 403, 429 (`Retry-After`), 5xx, malformed JSON and network loss.
   - S02 tests against a mock `HTTPTransport`, plus synthetic fixtures in `Tests/Fixtures/`.
3. **Persistence (GRDB).**
   - GRDB is the first third-party dependency. The specification names it, but you still need an ADR (0005): pinned version, why GRDB, and where it lives. A separate SwiftPM package under `Persistence/` or an app-side target. Check whether it builds in the Linux `core-test` job; if not, test it in `ios-ci`.
   - Migrations, a site identifier on every row, and uniqueness on (site, collection, source ID).
   - Tables: `RawRecord`, `GlucoseSample`, `DeviceSnapshot`, `Prediction`, `SyncState`.
   - `NSFileProtectionComplete` (or `completeUntilFirstUserAuthentication` if foreground polling after unlock needs it; document the choice), and exclude the database from backups.
   - A "delete local data" action.
4. **Sync engine.**
   - An actor that handles backfill (24 h first, then pages back to 90 days), resumable checkpoints, and incremental sync with overlap (24 h for entries, 48 h for devicestatus and treatments).
   - Transactional upserts.
   - Never infer a deletion from a short page.
   - S01 tests: equal timestamps across a page boundary, late arrival, edits, duplicate retries, a restart in the middle of a backfill, and identical results after replay.
5. **Connection UI and data source switch.**
   - Today the views read `@Environment(DemoStore.self)` directly. Put a protocol or an `@Observable` "LiveDataSource" in front of it, with a demo implementation and a Nightscout implementation. Keep the screens unaware of which one they use.
   - Settings → Nightscout: site URL, token field (secure entry, stored in the Keychain on save, never echoed back), "Test connection", last successful sync, and "Disconnect and delete local data".
   - Enable "Connect Nightscout" on first launch.
   - The demo badge shows only in demo mode.
6. **Live on real data.**
   - Map entries to `GlucoseSample`, and devicestatus to IOB, COB, eventual BG, loop cycle age, the prediction (dashed line) and the pump strip where present. Fields that aren't present show "not reported".
   - Add the deferred Field guide items: the toolbar refresh button and the "Synced 9:40" status text (see `docs/design/field-guide-implementation.md` §7.1 and §11).
   - Polling every 60 s in the foreground; stop it in the background.
   - Update the UI tests: demo mode must keep producing every screenshot. Real-data screens can't be screenshotted in CI.
7. **Capability matrix and owner verification.**
   - `docs/capability-matrix.md` is a template. The owner fills it in from their device, or you fill it in from facts the owner describes, never from pasted records.
   - Ship a TestFlight build and ask the owner to compare the live values.

## 6. Owner actions you will need

- **A read-only access token.** In Nightscout admin, create a subject with the `readable` role and copy its access token. The owner types it into the app on the phone, and only there.
- **Running the TestFlight workflow:**
  - It runs only on `main`: Actions → testflight → Run workflow → `main`, lane `beta`.
  - The owner must approve the `testflight` environment.
  - Build numbers come from the run number. Last uploaded: 5.
- **Verifying live values** on the phone and reporting differences in words (for example "the app shows 7.4, Dexcom shows 7.6, 3 minutes apart"), not as screenshots of real data in a public place.
- **Decisions from specification §10** that touch Phase 1, settled by the owner in December 2026:
  - cache retention: 90 days;
  - polling interval: editable in Settings, 30 s, 60 s (default), 2 min or 5 min;
  - freshness thresholds: editable in Settings, 5 to 60 min, stale later than warning, defaults 10 and 15 min. Display only, not alarms.

## 7. Known gaps carried over from Phase 0

- **Live, first screen:** the pump strip and the device-status footnote sit below the fold on an iPhone 17 at default text size. §7.1 of `docs/design/field-guide-implementation.md` wants them on the first screen; this needs a design decision, not a quick fix. In the stale and offline states, the note also pushes the Loop strip below the fold.
- **Accessibility size XXXL:** the demo badge wraps to four lines. Consider capping its Dynamic Type size.
- **Reports** counts readings per band, sample-weighted. Phase 2 replaces this with the duration-weighted metrics in §6.1. Don't extend the sample-weighted code.
- **Settings:** Time zone shows the device time zone with no editor. (The freshness thresholds became editable in Phase 1, PR 5.)

## 8. Working notes for this repository

- **The owner works on Windows without a Mac.** There is no local Swift toolchain on their machine, so CI is the only verification: `core-test` runs on Linux with Swift 6.2; `ios-ci` runs on `macos-26` with Xcode 26.6 and the iPhone 17 simulator. Never claim something works without a green run.
- **The working copy uses CRLF** (`core.autocrlf=true`). Scripted text replacements must handle `\r\n`.
- **Screenshots:** `ios-ci` uploads a `screenshots` artifact. `gh run download <run-id> --repo Udushu/Loopus --name screenshots` fetches it, and `manifest.json` maps names to files. Review them after every UI change; the Phase 0 chart bugs were found only this way.
- **Duplicate CI runs:** each push to a PR branch starts two runs of each workflow, and the concurrency group cancels one. A "cancelled" run is not a failure; check the other one.
- **Merging a PR stack:** change every dependent PR's base to `main` *before* merging and deleting the branch below it. Deleting a base branch closes the PRs that target it; GitHub doesn't retarget them here.
- **Swift access control:** a `private` stored property with a default value makes the memberwise initializer private. Views used from another file need an explicit `init`.
- **SwiftUI overlay layout:** the Live chart's overlay places labels outside the plot. Any child that extends beyond a `ZStack` grows it and shifts everything else. Put such children in `Color.clear.overlay(alignment:)`, as `ChartAnnotations` now does.

## 9. Status at the end of the build (December 2026)

All seven PRs are merged and CI is green on `main`.

| PR | What it added |
|---|---|
| #11 | Token-exchange allowlist entry, redaction, redirect-refusing `URLSessionTransport` |
| #12 | Token exchange (`TokenProvider`), API v3 client, tolerant DTOs, `docs/nightscout-api-mapping.md`, S02 tests |
| #13 | `Persistence` package with GRDB 7.12.1 (ADR 0005): raw records, samples, device snapshots, predictions, sync state |
| #14 | `SyncEngine`: recent window, resumable 90-day backfill, overlap, checkpoints per page (S01 tests) |
| #15 | Connection UI, Keychain token, `LiveData` switch between demo and Nightscout, editable refresh and freshness settings |
| #16 | Foreground polling with backoff and jitter (`RefreshBackoff`), refresh button, "Synced" time, device-status age |
| #17 | `docs/capability-matrix.md` template and this status |

**What is left for the exit gate (owner only):**

1. Actions → testflight → Run workflow → `main`, lane `beta`; approve the `testflight` environment; wait for **Ready to Test**; install from TestFlight.
2. Settings › Nightscout › Connect Nightscout: enter the site address and a **read-only** token on the phone. Run "Test connection" first, then "Save and connect".
3. On Live, compare with Nightscout and the Dexcom app, and report differences in words:
   - the current glucose and its time, the trend arrow and words;
   - the chart shape over 3 h and 24 h, and that gaps show as gaps, not zero;
   - IOB, COB, Eventual and the Loop cycle age against the Loop app;
   - temp basal and reservoir where Loop reports them; "not reported" where it does not;
   - the "Synced" time moving on its own about once a minute while the app is open.
4. Optional: fill in `docs/capability-matrix.md` (shapes only, never values).

**Known limits of this build:** no background refresh, notifications or widgets; Reports still uses the demo-style sample-weighted bands on whatever data is shown; the device-status strips sit below the fold on an iPhone 17 (§7). Phase 2 starts only after the owner confirms step 3.
