# ADR 0003: Configurable in range and tight range, standard bands stay fixed

Status: accepted (owner, 2026-12-13)

## Context
The owner wants two glucose ranges that can be set separately: an "in range" (for example 4.0–10.0 mmol/L) and a "tight range" (for example 4.0–8.0 mmol/L). Spec §6.1 fixes the standard reporting bands and says a custom target range is a separate metric that is never confused with standard time in range. Spec §2 (L02) asks for a "shaded configurable reporting range" on the live chart.

## Decision
- The five standard bands stay **fixed**: very low <54, low 54 to <70, in range 70–180 inclusive, high >180 to 250 inclusive, very high >250 mg/dL. Standard TIR/TBR/TAR always use them, so reports compare with Nightscout, Glooko and clinic reports.
- Two **user ranges** are added, each set separately in Settings:
  - **Your in range**. Default 70–180 mg/dL (3.9–10.0 mmol/L).
  - **Your tight range**. Default 70–140 mg/dL (3.9–7.8 mmol/L). It must sit inside your in range; Settings rejects a tight range that does not.
- Charts (Live glucose chart and AGP) shade your in range in a lighter tone and your tight range in a darker tone on top of it. Shading is full width behind the data. Percentile bands on the AGP stay readable over both tones.
- Reports show **Time in your range** and **Time in tight range** as their own labelled metrics, in a "Your ranges" section separate from the standard bands. They use the same duration-weighted timeline, coverage rules and missing-data rules as standard TIR (§6.1).
- Range limits are stored in mg/dL (Double) like all glucose values and converted only for display. The stored range in effect for a report is recorded with the result, so a later change does not reinterpret old results.
- Your ranges are display and descriptive settings. They are not alarm thresholds, Loop targets or therapy settings.

## Consequences
- `Domain` gets a user range type (lower and upper limit, mg/dL, with an "inside" check for tight vs in range). `AnalyticsCore` gets a time-in-custom-range metric with golden tests, including the inclusive upper boundary and exact-threshold cases (as in G04).
- `docs/metric-definitions.md` gets entries for both metrics when they are implemented (Phase 2).
- The wireframe `mocks/screens.html` shows this layout.
