# ADR 0001: Name, repository layout and package structure

Status: accepted (owner, 2026-12-11)

## Decision
- Working name **Loopus**; bundle ID `<BUNDLE_ID_PREFIX>.loopus`, prefix kept out of the repository as a GitHub variable. Committed placeholder: `com.example.loopus`.
- Project lives at the repository root, not in a `NightscoutAnalytics/` subfolder (deviation from spec §3 tree).
- The three pure Swift modules (`Domain`, `AnalyticsCore`, `NightscoutClient`) are libraries of **one** SwiftPM package at `Packages/Package.swift`, each in its own folder. One `swift test` runs all core tests, and Xcode references one local package.
- `requirements.md` renamed to `SPECIFICATION.md`.
- Minimum iOS 17.0 (spec proposal), built with the iOS 26 SDK as Apple requires.
- App target uses Swift 5 language mode for now; packages use Swift 6 mode with strict concurrency.

## Consequences
Package-level dependency rules are enforced by target dependencies in `Package.swift`. Splitting into separate packages later is mechanical.
