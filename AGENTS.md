# AGENTS.md: rules for coding agents working on Loopus

`SPECIFICATION.md` is the source of truth. Record any deviation as an ADR in `docs/adr/`.

## Current phase

**Phase 4 (analysis) is merged; Phase 5 is open for Atlas and cycle replay only.** Status per phase is in `SPECIFICATION.md` §9.

- Phase 4: the owner asked for it in one PR on 2026-12-14 (ADR 0009). It is merged (PR #25), and insulin on board before meals (ADR 0010, PR #26), the boluses and carbs of a meal (ADR 0011, PR #27) and pod sites (ADR 0012, PR #28) extend it.
- Exit gates still open, both the owner's: Phase 2, the glucose comparison in `docs/validation/external-comparison.md`; Phase 3 (PR #24), the Data check and `docs/capability-matrix.md`, then the insulin comparison in the same file. Until then insulin stays labelled partial, also in Analysis.
- Phase 5: the owner opened it for Atlas only on 2026-12-16 (ADR 0014). Step 1, the map of days and the closest days, is merged (PR #32). Next come kinds of days, then findings, each its own PR. Background refresh (ADR 0013, PR #30) was a separate owner request. Do not start anything else of Phase 5 until the owner confirms.
- Cycle replay: the owner opened it on 2026-12-23 (ADR 0017, brief in `docs/cycle-replay-specification.md`). Six PRs: data foundations, replay MVP, context and diagnostics, forecast history and IOB/COB lanes, searchable episodes, journal and export. PRs 1–5 are merged (PRs #40, #41, #47, #48, #51); PR 6 is in review. Start each only after the previous one is merged.
- Home Screen widget: the owner asked for it on 2026-12-20 (ADR 0019, PR #44), small and medium, one PR. On 2026-12-26 the owner asked for a redesign: insulin on board on every widget, Loop's forecast, and the app's palette, Light/Dark setting and chart colours (ADR 0019 amendment). Lock Screen widgets, the Watch and Live Activities stay closed.
- Smaller owner requests since then: time in range each day in Reports (ADR 0015, PR #33), now stacked columns of all bands (ADR 0021, PR #42), the reading callout on the Live and meal charts (ADR 0016, PRs #35–#37), a TestFlight run that ends after upload (PR #34), the reservoir and pod life on Live (ADR 0018), and chart colours with a monochrome setting (ADR 0020, PR #43).

## Invariants (never break these)

### Read-only
- Only HTTP GET to the allowlisted Nightscout endpoints in `Packages/NightscoutClient/Sources/ReadOnlyPolicy.swift`. Every request goes through `PolicyEnforcingTransport`.
- No generic write API, no POST/PUT/PATCH/DELETE, no direct database access, no admin secret.
- Never send commands to Loop, change pump settings, create treatments, deliver insulin, or calculate recommended doses or therapy settings. Analytics are descriptive and retrospective.
- Not an alarm app. Freshness thresholds are display only. Never claim continuous background monitoring: the background refresh (ADR 0013) and the Home Screen widget (ADR 0019) run only when iOS allows it and must never notify.

### Privacy and secrets
- No real patient data, Nightscout URLs, tokens or exports in the repository, CI logs, CI artifacts, issues, PRs or AI prompts. Fixtures are synthetic and carry `"synthetic": true`.
- Access tokens go in the Keychain only, never in UserDefaults, files or CI.
- Redact credentials from URLs, logs, errors, crash reports and exports. The token-exchange URL contains the token: never log it.
- HTTPS only, normal certificate validation, no credential-carrying cross-origin redirects.
- No telemetry, analytics SDKs or third-party network services.
- Signing material (`.p8`, `.p12`, profiles, match password) lives only in GitHub secrets and the private match repository.

### Data correctness
- Store glucose in mg/dL (Double); convert with 18.018 only at display. Timestamps are UTC instants; reporting intervals are half-open `[start, end)`.
- Missing data is never zero. Unavailable metrics show as unavailable.
- Never label scheduled or recommended insulin as delivered. Negative IOB is valid and is not negative delivery.
- The UI never computes clinical statistics; it calls `AnalyticsCore`.

## Repository structure

```
App/                   SwiftUI app (composition, views, demo store)
Config/                xcconfig; Overrides.xcconfig is git-ignored
Packages/              One SwiftPM package, four libraries:
  Domain/              units, glucose types, bands, time intervals, clocks
  AnalyticsCore/       pure deterministic calculations (depends only on Domain)
  NightscoutClient/    read-only request policy and transport (depends only on Domain)
  DesignSystem/        colour tokens, palettes, contrast maths (Foundation only, ADR 0004)
Persistence/           GRDB cache (Phase 1)
Shared/                Keychain code compiled into the app and the widget (ADR 0019)
Widget/                Home Screen widget extension (ADR 0019)
Tests/Fixtures/        synthetic JSON
Tests/Integration/     mocked-transport tests (Phase 1)
UITests/               XCUITest screenshots in demo mode
fastlane/              certs and beta lanes
.github/workflows/     core-test, ios-ci, testflight
docs/                  BUILD.md, ADRs, metric definitions
project.yml            XcodeGen spec (the .xcodeproj is generated, not committed)
```

Dependency direction: UI → application services → domain interfaces. Adapters implement interfaces. `AnalyticsCore` must not import UIKit, SwiftUI, GRDB or networking.

## How to test

- Packages (Linux, macOS, Windows with Swift 6 toolchain): `swift test --package-path Packages`
- App and UI tests: macOS only, `xcodegen generate` then `xcodebuild test -scheme Loopus -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO`.
- The owner works on Windows without a Mac. CI (`core-test`, `ios-ci`) is the verification path. Do not claim something works without a green run.

## PR checklist

Small PR, tests, CHANGELOG entry, updated docs, screenshots (CI artifact), list of limitations and next steps, no secrets, no writes to Nightscout.
