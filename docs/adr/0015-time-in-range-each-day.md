# ADR 0015: Time in range for each day

Status: accepted (owner chose the mock-up and asked for the implementation, 2026-12-17). The look of the columns and the running line are replaced by ADR 0017.

## Context
Reports gave one time in range for the whole window. The owner asked for a running time in range, or at least the time in range day by day. Insulin already has its "Each day"; glucose had only Daily overlays, which draws curves without figures. The mock-up is `mocks/daily-range.html`.

## Decision
- **Where.** A section "Each day" in Reports, directly under Time in bands. It follows the window picker and is hidden when the window has only one day.
- **Standard range.** The columns show 3.9–10.0 mmol/L (70–180 mg/dL), like Time in bands above. Your range and your tight range are in the detail of a day.
- **Columns on one line.** In range stands on the line and below range hangs under it at the same scale, so heights compare and lows are not hidden. Above range is not drawn. It is in the detail and in All days.
- **Running line.** For each day, the time in range over that day and the 6 before it, from all their readings together. It is not an average of daily percentages, because a day with few readings would count too much. It stops where those days have less than 70% coverage. The days before the window are read for it.
- **Whole local days.** A preset of N days shows today, up to now, and the N − 1 days before. The report itself still ends now and starts at the same time of day N days before (ADR 0007), so the days do not add up exactly to the figure above them.
- **Partial days** (today, or less than 70% coverage) have a dashed outline, or are pale from 41 days. A day without readings is hatched, never 0%.
- **All days** lists each day, newest first, with the figure of each week (Monday to Sunday) from all its readings.
- No target line and no score. Loopus describes.

The metric is `glucose.daily` v1. It uses `glucose.report` for each day and changes no other metric. No migration and no new endpoint.

## Approaches considered
- **Full band columns**, very low to very high. In range then starts at a different height each day, and 14 hatched columns are hard to read. All days has them as rows.
- **Only a running line.** It answers the trend but not "how was Tuesday".
- **A new tab or a tile on Live.** Live was just made quieter, and this is a look back.

## Limits
- With 90 days a column is about 3 points wide. The arrows and All days choose a day exactly.
- The running line includes today, so it moves during the day.
- The CSV export does not have the daily figures.
