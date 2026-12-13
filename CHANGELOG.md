# Changelog

## Unreleased: Phase 0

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
- Tooling: impeccable design skill for GitHub Copilot (`.github/skills`, `.github/agents`, `.github/hooks`) and Claude Code (`.claude/skills`), with an agent handoff in `docs/design/impeccable-agent-handoff.md`.
