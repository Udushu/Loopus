# ADR 0004: DesignSystem library for colour tokens

Status: proposed (agent, 2026-12-13; owner to accept on merge)

## Context
The "Field guide" design (DESIGN.md) has five palettes, each with a light and a dark version, plus fixed low and high colours. Every palette must keep secondary text and accent text at 4.5:1 or more. ADR 0001 defines one SwiftPM package with three libraries. The app target can only be tested on macOS, and the owner has no Mac, so contrast rules must be checked on Linux in `core-test`.

## Decision
- Add a fourth library, `DesignSystem`, to `Packages/Package.swift`. It depends on Foundation only and must not import SwiftUI, UIKit or any other module of this package.
- It holds `RGB` (hex parsing, WCAG 2.x relative luminance), `contrastRatio`, `PaletteID` (sage default, harbour, heather, dune, graphite), `TokenSet`, `PaletteTokens` and `GlucoseMeaningTokens`.
- Values are copied from `PALETTES` in `mocks/screens.html` and `.impeccable/design.json`. Sage equals the DESIGN.md frontmatter.
- `DesignSystemTests` checks contrast for every palette and mode, that the range tints stay visible, and that low and high are the same in every palette.
- The app maps the tokens to SwiftUI colours in `App/Theme/`. That mapping is the only place that turns tokens into `Color`.

## Consequences
- A new palette is a data change plus a green `core-test`. A palette that fails contrast cannot be merged.
- `DesignSystem` is not part of the dependency chain of `Domain`, `AnalyticsCore` or `NightscoutClient`.
