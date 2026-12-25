# ADR 0019: Chart colours

Status: accepted (owner asked for it and approved the mock-up `mocks/chart-colours.html`, 2026-12-25).

## Context
The three closest days in Atlas shared one accent colour and differed only by their dashes, which was hard to read. The Live glucose line had one colour above, inside and below the user's range. The owner asked for clearer lines on every palette, for high and low colours on the main chart and the forecast, and for a setting to keep monochrome charts.

## Decision
- **Measured line.** Ink inside the user's range, amber above it, red below it, on Live and on the chart of a meal. The line changes colour where it crosses the limit, between two readings. `RangeLine.runs` in `Domain` adds that point. It lies on the line that was drawn anyway, and is never a reading: it has no dot and the callout cannot pick it.
- **Forecast.** The whole dashed line has one colour, set by the last value of Loop's full forecast. A forecast that peaks above the range and ends inside it stays in ink. The chart cuts the forecast at half the window (ADR 0006), so the line can be amber while the drawn part is still in range. For that reason Eventual says "↑ above range" or "↓ below range", in both settings.
- **Closest days.** Blue, plum and green, most alike first, with their own dashes and thicker lines. Colour names the day there, so high and low are not coloured.
- **New line colours.** Rust and ochre are only 8 apart (OKLab distance × 100), and 3 with red-green colour blindness, too close for a thin line. `ChartLineTokens` has clearer versions for lines and marks. Words, washes and report bands keep rust and ochre, which have the contrast that text needs. Both sets are the same in every palette (The Fixed Meaning Rule).
- **Setting.** Settings › Display › Chart colours: Colour (default) or Monochrome. Monochrome draws the lines as they were before.
- **Never colour alone.** The shaded range, the dashes, the legend and the words stay.

The colours are display only. They are not an alarm and not a prediction by Loopus.

## Approaches considered
- **Rust and ochre for the lines.** Quieter and no new tokens, but hard to tell apart.
- **Line colours for each palette.** Closer to each palette, but then a colour changes its meaning with the palette.
- **Colour the forecast piece by piece**, like the measured line. The owner cares about where the forecast ends, not about a short peak.

## Limits
- In light mode, amber on the tight range has a contrast of about 2.6:1. Only a forecast can be amber there. It is dashed, and Eventual has the same information in words.
- The specimen in Settings › Palette and the charts in Reports do not use the line colours.
