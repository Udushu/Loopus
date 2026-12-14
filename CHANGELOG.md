# Changelog

## Unreleased: Phase 1

- Phase 1 handover for the coding agent: `docs/phase-1-handover.md` (scope, exit gate, unverified API questions, suggested PR sequence, owner actions, known gaps). `AGENTS.md` now names Phase 1 as the current phase.
- Transport hardening (PR 1 of Phase 1): the token exchange `GET /api/v2/authorization/request/{accessToken}` is allowlisted with its own rule (exactly one segment of unreserved characters under the base path, no query). The policy now accepts only the exact method `GET` and rejects user info and body streams. New `Redaction` helper for URLs and free text (exchange token, bearer and JWT-shaped strings, sensitive query values). New `URLSessionTransport` (Apple platforms): ephemeral session without cookies, cache or credential storage; every redirect is refused and a response from another origin is an error. Policy and transport errors never contain a URL or a credential. Tests cover malformed exchange paths, non-GET methods, other origins, token-shaped strings in error text, and redirects to another host, to HTTP and to the same origin.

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
