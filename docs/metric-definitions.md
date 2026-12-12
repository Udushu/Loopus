# Metric definitions

Authoritative definitions are in `SPECIFICATION.md` §6. This file records the implemented version of each metric.

| Metric ID | Version | Status | Definition |
|---|---|---|---|
| `demo.sampleBandSummary` | 1 | Phase 0 demo only | Fraction of readings per standard band (sample-weighted). Unavailable when there are no readings. Replaced by duration-weighted TIR in Phase 2. |
| Gap policy | 1 | implemented | Adjacent readings more than 10 minutes apart are not connected. |
| Freshness | 1 | implemented | Display only: warning at ≥10 min, stale at ≥15 min from source timestamp. |

Standard bands (mg/dL): very low <54; low 54 to <70; in range 70–180 inclusive; high >180 to 250 inclusive; very high >250. mmol/L = mg/dL ÷ 18.018.
