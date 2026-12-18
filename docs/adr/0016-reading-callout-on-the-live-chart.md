# ADR 0016: Reading callout on the Live chart

Status: accepted (owner asked for it, 2026-12-18).

## Context
The Live chart showed only the highest and lowest values next to the line (ADR 0006). The owner asked to move a finger over the chart, latch to a reading and see its value and time in a small callout.

## Decision
- **Gesture.** Touch and hold the plot for a quarter of a second, then slide. The callout latches to the reading nearest in time to the finger. The hold keeps vertical scrolling of the Live screen and pull to refresh working: a quick swipe on the chart still scrolls.
- **Tap.** A tap opens the callout on the nearest reading, a tap on the same reading closes it, a tap elsewhere moves it. Lifting the finger after a slide leaves the callout open, so the value is not hidden under the finger. Changing the chart window closes it.
- **Callout.** A dashed rule through the plot at the reading, a ring on the reading, and a small plate with the value, the unit and the time. The plate sits above the reading, or below it when there is no room, and stays inside the plot. The high and low values are hidden while it is open, so labels do not overlap. A light selection haptic plays when it moves to another reading.
- **Only measured readings.** No interpolation: a finger in a gap gets the reading at the nearer edge, with its own time. The Loop forecast is not picked. The values are as measured, display only.
- The nearest reading is `GlucoseSample.nearest(to:in:)` in `Domain`, tested on Linux.

## Approaches considered
- **`chartXSelection` (Swift Charts).** Less code, but its drag competes with vertical scrolling inside the Live scroll view. A hold before the slide is predictable.
- **Drag without a hold.** Fastest to use, but then the chart cannot scroll the screen.
- **Callout only while the finger is down**, as in Stocks. The finger covers the value; leaving it open is easier to read.

## Limits
- VoiceOver users get the chart summary as before, not the callout. A step-through of readings with the adjustable action is a possible next step.
- The meal charts in Analysis do not have the callout yet.
