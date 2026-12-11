# Loopus

A native, **read-only** iPhone app for looking at Nightscout data from a DIY Loop setup (Dexcom G7, Omnipod 5): a live dashboard and trustworthy historical reports, with provenance, coverage and uncertainty always visible.

Loopus never sends commands to Loop, changes pump settings, creates treatments or recommends doses. It is not a replacement for CGM or pump alarms.

## Status

**Phase 0: infrastructure.** The app runs in demo mode with synthetic data only. There is no network code yet. See `SPECIFICATION.md` §9 for the phases.

## Repository

- `SPECIFICATION.md`: product and engineering specification (source of truth)
- `AGENTS.md`: invariants and structure for contributors and coding agents
- `docs/BUILD.md`: CI, signing and TestFlight setup (owner steps)
- `docs/adr/`: architecture decisions

## Development

No Mac is needed. GitHub Actions builds and tests everything:

| Workflow | Trigger | What it does |
|---|---|---|
| `core-test` | push / PR | `swift test` for the Swift packages on Linux |
| `ios-ci` | push / PR | XcodeGen, unsigned simulator build, package + UI tests, screenshot artifacts |
| `testflight` | manual, `main` only | signs with fastlane match and uploads to TestFlight |

With a Swift 6 toolchain you can run the package tests locally:

```
swift test --package-path Packages
```
