# ADR 0016: Reading callout on the Live and meal charts

Status: accepted (owner asked for it, 2026-12-18).

## Context
The Live chart showed only the highest and lowest values next to the line (ADR 0006). The owner asked to move a finger over the chart, latch to a reading and see its value and time in a small callout.

## Decision
- **Gesture.** Touch and hold the plot for a quarter of a second, then slide. The callout latches to the reading nearest in time to the finger. The hold keeps vertical scrolling of the Live screen and pull to refresh working: a quick swipe on the chart still scrolls.
- **Tap.** With no callout, a tap opens it on the nearest reading. With a callout open, a short tap anywhere on the plot, on the callout too, closes it and the chart is back to its default state (owner asked, 2026-12-19). Before, a tap on the plate could land nearer the next reading and move the callout instead. To move it, hold and slide. Lifting the finger after a slide leaves the callout open, so the value is not hidden under the finger. Changing the chart window closes it.
- **Two gestures, the tap simultaneous.** The tap is a simultaneous gesture next to the hold and slide. As a plain tap on the same view, it lost to the hold, which waits for its quarter second, so a tap neither opened nor closed the callout (found by the owner on the phone, 2026-12-19). The lift at the end of a hold can also count as a tap, so a tap during a slide, or within 0.3 s of its end, is ignored. The UI test checks each step through the chart's accessibility value.
- **Callout.** A dashed rule through the plot at the reading, a ring on the reading, and a small plate with the value, the unit and the time. The plate sits above the reading, or below it when there is no room, and stays inside the plot. The high and low values are hidden while it is open, so labels do not overlap. A light selection haptic plays when it moves to another reading.
- **Only measured readings.** No interpolation: a finger in a gap gets the reading at the nearer edge, with its own time. The Loop forecast is not picked. The values are as measured, display only.
- **Meal chart.** The chart of a meal in Analysis has the same callout (owner asked, 2026-12-18). The second line gives the clock time in the analysis time zone and the time from the first carb entry ("12:45 · 45 min after"). Only readings on the drawn line are picked: a reading with no neighbour within the gap limit is not drawn, so it is not picked either.
- The nearest reading is `GlucoseSample.nearest(to:in:)` in `Domain`. The measured readings of a timeline are `GlucoseTimeline.readings(in:)` in `AnalyticsCore`, as measured and never interpolated. Both are tested on Linux. The view is `ReadingPicker` in `App/ReadingPicker.swift`, shared by both charts.

## Approaches considered
- **`chartXSelection` (Swift Charts).** Less code, but its drag competes with vertical scrolling inside the Live scroll view. A hold before the slide is predictable.
- **Drag without a hold.** Fastest to use, but then the chart cannot scroll the screen.
- **Callout only while the finger is down**, as in Stocks. The finger covers the value; leaving it open is easier to read.

## Limits
- VoiceOver reads the open callout after the chart summary ("Callout: 142 mg/dL, 12:35"), but cannot open or move it. A step-through of readings with the adjustable action is a possible next step.
- Other charts (Reports, Insulin, Atlas) do not have the callout.
