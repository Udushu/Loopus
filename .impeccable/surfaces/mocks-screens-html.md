---
version: 1
slug: "mocks-screens-html"
primary_target: "mocks/screens.html"
related_targets: []
---

# Surface brief: Loopus app screens (mocks/screens.html)

Scope: all iPhone screens (Live current/stale/first launch, Reports, Insulin, Analysis, Settings, Connect sheet), light and dark appearance. Mock in HTML; production target is SwiftUI.
Mode: Operate.
Audience and job: see PRODUCT.md. First glance without scrolling: glucose, age, trend, recent chart, Loop status.
Must not feel: clinical, playful or gamified, busy, generic fitness app.
Logo: quiet signature only (first launch, About, empty states). Brand colour comes from the logo: ink from the wolf, muted sage from the ring.
Owner brief words: "visually stunning", "important data up front", "light and dark modes", "incorporates the logo and branding", "neutral and muted color palette for a high end feel".

## Direction contract

THESIS: Loopus reads like a plate in a fine naturalist's field guide: every value is a labelled specimen, joined to its source by a one-pixel leader. It refuses the category default of rounded health cards with saturated green/red badges.

OWN-WORLD: Cool fog ground, never cream; wolf ink; muted sage from the logo ring as the one tint; moss tints for your in range (light) and tight range (darker). Night mode is a deep forest-ink ground with dimmed moss, built for a dark bedroom. Three ink values per mode, one-device-pixel hairlines, small-caps plate labels, a thin-weight display numeral, no shadows, no filled cards: sections are ruled, not boxed.

STORY: The parent glances and knows the value, its age, its direction and whether Loop is running before reading anything else; on the weekly sit-down they read reports whose every figure carries its coverage and source.

FIRST VIEWPORT: Large title "Live"; 96 pt thin glucose numeral with unit, the logo's open ring around the trend arrow (ring gap grows with reading age); one meta line (trend words, slope, age); chart 6 h with moss range tints, solid observed line, dashed Loop forecast, max four leader-line plate labels; segmented 3/6/12/24 h; a ruled four-column Loop strip (IOB, COB, Eventual, Loop age); native tab bar.

FORM: Field guide, position 4 of the ordered grounded list; seed:071798aee9ab9384. Raises: line-form state (emission rail), one-pixel hairlines and three ink values (centre rail), logo ring as working freshness mark (zoo map), dense whole-cell day tiles on review screens (convention catalog), night-first dark mode (star atlas).

FINISH: "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
