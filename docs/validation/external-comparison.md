# Phase 2 exit gate: external comparison

Spec §9 Phase 2 exit gate: "golden tests pass; documented external comparison". The golden tests run in `core-test`. This page is the procedure and the record for the comparison. The owner does it on the phone.

**Privacy.** Do not write glucose values, dates, site addresses or screenshots of real data here, in an issue or in a PR. Record only the **difference** between Loopus and the other tool, and its likely reason.

## Procedure
1. In Loopus, connect your site and leave the app open for a few refreshes, so the cache fills in backwards. Reports › 14d should then show high coverage.
2. Pick the same window in each tool: whole days, same time zone. In Loopus use **Custom** with the same first and last day. Do this for 7 days and for 14 days.
3. Open the same window in Nightscout Reports (Distribution and Percentile reports) and in Glooko.
4. Compare the values in the table. Write the difference as Loopus minus the other tool.

## Expected differences
- **Weighting.** Loopus weights by time (spec §6.1). Nightscout and Glooko count readings. With regular 5-minute readings the difference is usually small (a few tenths of a percentage point). Gaps make it bigger.
- **Gaps.** Loopus does not join readings more than 10 minutes apart and leaves that time out. Other tools may count isolated readings.
- **Band limits.** Loopus uses 70–180 mg/dL inclusive (3.9–10.0 mmol/L). Check the other tool's limits; some use 3.9–10.0 with different rounding.
- **GMI.** Glooko may show GMI or an "estimated A1C" with another formula. Loopus shows GMI only for 14 days or more with at least 70% coverage.
- **AGP.** Different quantile methods and minimum day counts change the 5% and 95% lines most.
- **Window edges.** A tool that uses midnight to midnight UTC differs from local days.

## Record

| Metric | 7 d: Nightscout diff | 7 d: Glooko diff | 14 d: Nightscout diff | 14 d: Glooko diff | Reason, if more than expected |
|---|---|---|---|---|---|
| Coverage / readings | | | | | |
| Time in range 70–180 | | | | | |
| Time below 70 | | | | | |
| Time below 54 | | | | | |
| Time above 180 | | | | | |
| Time above 250 | | | | | |
| Mean | | | | | |
| SD | | | | | |
| CV | | | | | |
| GMI (14 d only) | — | — | | | |
| AGP median shape | | | | | |

Checked by: ______ on ______ (date). Loopus build: ______.

Result: ☐ within expected differences ☐ differences explained above ☐ needs investigation (open an issue without real values).
