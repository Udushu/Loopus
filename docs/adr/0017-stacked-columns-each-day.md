# ADR 0017: Stacked columns for each day

Status: accepted (owner chose from a mock-up, 2026-12-25). Replaces "Columns on one line", "Running line" and the outline colours of ADR 0015. The rest of ADR 0015 stays.

## Context
Each day in Reports drew time in range as a column, time below range under the line, and time above range not at all. The owner found lows under the line hard to read and missed high and very high. The mock-up is `mocks/daily-range-stacked.html`.

## Decision
- **100% stacked columns.** Each day is one column of full height: very low, low, in range, high and very high, from the bottom up.
- **The patterns of the main bar.** The same hatching and outline as Time in bands above it, so one legend holds for both.
- **No running 7-day figure.** In range no longer starts at 0, so a line for it would point at the wrong height. The line, its figure and its calculation are gone. The 6 days before the window are no longer read for it.
- **The number** in a column, up to 14 days, is the time in range. It stands half way up, or in the part in range when that is elsewhere.
- **Thin slices.** A band with any time is at least 1.5 points high, so a short low still shows. The tallest band of that day gives up the difference. A slice below 4 points has the plain colour, because a pattern does not fit.
- **From 41 days** columns are too narrow for patterns: pale for low and high, full colour for very low and very high. The legend changes with them.
- **Partial days** are paler, and their part in range has a dashed outline up to 40 days. A day without readings stays hatched grey, never 0%.

`glucose.daily` is now v2: the running figure is removed, every other figure is the same. No migration.

## Approaches considered
- **Solid colours at every length.** Very high stands out more from high, but the chart would not match the main bar. The owner chose the patterns.
- **The running figure as text under the chart.** The owner asked to remove it.

## Limits
- High and very high differ only in how dense the hatching is. The exact figures are in the day below the chart and in All days.
- Slices raised to 1.5 points are drawn larger than their share.
