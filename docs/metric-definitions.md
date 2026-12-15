# Metric definitions

Authoritative definitions are in `SPECIFICATION.md` §6. This file records the implemented version of each metric.

| Metric ID | Version | Status | Definition |
|---|---|---|---|
| Gap policy | 1 | implemented | Adjacent readings more than 10 minutes apart are not connected. Readings with the same timestamp count once (lowest source ID kept). |
| `glucose.report` | 1 | implemented (Phase 2) | Duration-weighted report over a window. See below. |
| `glucose.agp` | 1 | implemented (Phase 2) | Ambulatory glucose profile. See below. |
| `glucose.hourly` | 1 | implemented (Phase 2) | Band time per local hour of day, added up over the window. |
| Freshness | 1 | implemented | Display only: warning at ≥10 min, stale at ≥15 min from source timestamp. |

Standard bands (mg/dL): very low <54; low 54 to <70; in range 70–180 inclusive; high >180 to 250 inclusive; very high >250. mmol/L = mg/dL ÷ 18.018.

## `glucose.report` v1 (`AnalyticsCore/GlucoseReport.swift`)

Timeline: each pair of adjacent readings at most 10 min apart is a straight piece from value *a* to *b* over *dt* seconds, cut at the window edges. Nothing is extrapolated past the first or last reading.

- Requested time *T* = elapsed time of the window (23 or 25 h on a DST day). Observed time *O* = Σ *dt*. Missing = *T* − *O*.
- Coverage = *O* / *T* × 100. Below 70% the report is low confidence (reporting rule, not a clinical cutoff).
- Band time: on each piece, the time with the value inside the band's limits, solved exactly on the line. Band % = band time / *O* × 100. The five bands add up to 100 before rounding when *O* > 0.
- Your range and your tight range (ADR 0003): same method, both limits included. Separate metrics.
- Mean = Σ *dt*(*a*+*b*)/2 / *O*. E[G²] = Σ *dt*(*a*²+*ab*+*b*²)/3 / *O*. SD = √max(0, E[G²] − mean²). CV = 100 × SD / mean.
- GMI (%) = 3.31 + 0.02392 × mean (mg/dL). Only for windows ≥ 14 days (one hour less for DST) with coverage ≥ 70%. An estimate, not HbA1c.
- *O* = 0: mean, SD, CV, band % and GMI are unavailable (nil), never 0.
- Comparison: current minus previous window of equal elapsed length; percentages in percentage points, glucose in mg/dL (converted for display).

## `glucose.agp` v1 (`AnalyticsCore/AGP.swift`)

- 288 slots of 5 min of local clock time. Each local day is read at each slot's clock time from the timeline; no value in a gap.
- Percentiles 5, 25, 50, 75, 95: Hyndman–Fan type 7 (*h* = (*n*−1)*p*; linear between the order statistics around *h*).
- A slot needs at least 5 days; with fewer it has no percentiles.
- DST: a clock time that does not exist that day gives no value; a repeated clock time is read at its first occurrence.

## Windows (`AnalyticsCore/ReportWindow.swift`)

- Presets 1, 3, 7, 14, 30, 90 days: end now, start at the same local clock time N calendar days before.
- Custom: whole local days, first to last, cut at now. All windows are half-open [start, end).

Golden tests: G01–G06, T01, T02 in `Packages/AnalyticsCore/Tests/GlucoseReportTests.swift`, with fixtures in `Tests/Fixtures`.
