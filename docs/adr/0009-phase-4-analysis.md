# ADR 0009: Phase 4 analysis

Status: accepted (owner approved the plan, 2026-12-14).

## Context
Phase 4 (spec §9) delivers time windows, meals, prediction evaluation and profile comparisons: A01, A02, §6.3. Its exit gate is "synthetic validation, coverage/confounder handling verified". The owner's request to build it is the confirmation that `AGENTS.md` asked for.

**The Phase 3 gate stays open.** Insulin is still partial reporting, and Analysis labels it so.

## Decision

### Delivery
One PR for all of Phase 4 (owner request), as for Phases 2 and 3. No new dependency, endpoint or database migration.

### Screen
- Five parts: Windows, Meals, Forecast, Changes, Quality. The mock has four. Changes is added because the spec asks for settings comparisons.
- One range for all: the last 14 (default), 30 or 90 whole local days, today included up to now.
- Each part is calculated when opened, in a cancellable background task.
- Text says what was seen. It never names a cause, calls a setting better, or suggests a dose, timing or setting.

### Time windows (`analysis.windows` v1)
- Defaults: Overnight 00–06, Breakfast 06–09, School 09–14 (Monday to Friday), Afternoon 14–18, Evening 18–24. The user can edit, add (at most 10), delete and restore them. They are examples, not clinical settings.
- A window belongs to the day on which it starts. Only whole, finished windows count. Clock times are local, so a clock change makes a window shorter or longer. A skipped start time becomes the first time after the change.
- Lows and highs are counted per window, over windows with at least 70% coverage.
- A manual bolus without a carb entry within 30 minutes is counted. The carbs may simply not be logged, and the definitions say so.

### Episodes (`glucose.episodes` v1)
At least 15 minutes in a row below 70 or above 180 mg/dL, until glucose is back for 15 minutes. A gap ends an episode, because what happened in it is unknown. A reporting rule, not an alarm.

### Meals (`analysis.meals` v1)
- Carb entries within 15 minutes of the first one are one meal (choices 0, 15, 30). Counting from the first entry keeps a row of snacks from becoming one long meal.
- Each meal is followed for 3 hours (choices 2, 3, 4).
- The start value is the median of the readings in the 15 minutes before. Without a reading there it is unknown.
- The area above the start value is given only when the whole time was observed.
- Return to the start value is "at" a time only when everything since the peak was observed. After a gap it is "by" a time, or unknown.
- Medians use only finished meals with a start value, full observation and no other meal within the chosen time. The screen says how many of how many.
- Flags name what else happened: overlap, gap, low at the start, override, suspension, a bolus without an amount, logged events.

### Forecast (`analysis.forecast` v1)
- Horizons 15, 30, 60 and 120 minutes after the Loop cycle time (or the upload time). Targets that have not passed are left out. A cycle uploaded twice counts once.
- The measured value is the line between readings, or in a gap a reading within 2.5 minutes. Otherwise there is none, and coverage shows it.
- A second table uses only forecasts with no carbs or manual bolus logged before the target. Both are shown, because neither alone is a fair measure of Loop's model.

### Settings changes (`analysis.changes` v1)
- A change is a difference in content between two uploaded profiles: basal, correction range, sensitivity, carb ratio or time zone. A field that one upload lacks is not a change.
- The same number of whole local days before and after (14, or 7), without the day of the change. Other changes, today, unknown earlier settings and the downloaded time shorten both sides equally, and the reason is shown.
- Fewer than 7 days or less than 70% coverage on a side is marked as a weak comparison.
- Weekend days, carbs, overrides, suspended time and logged events are shown for both sides.
- Sensitivity and carb ratio are shown as uploaded. This is display only.

### Data quality (`analysis.quality` v1)
Gaps, repeated and conflicting readings, times in the future, an unchanged value, single-reading jumps, and a fast drop with a rebound. The limits are in `docs/metric-definitions.md`. A flag says "possible sensor artefact", never a diagnosis. Nothing is removed from any report.

### Notes
Of a logged note, exercise, sensor change or site change only the kind and the time are read. The text is never decoded into the analysis or shown.

## Left out
- Retrospective insulin-response analysis: Phase 5 (spec §9).
- The optional filter that leaves flagged readings out (§6.1).
- CSV export of Analysis: the owner approved glucose and treatments only (ADR 0007).

## Consequences
- `sens`, `carbratio`, the event types and the 5-minute forecast spacing are documented by Loop's source but not checked on the owner's site. Insulin › Data check counts the new profile fields.
- Nightscout may keep device status for less than 90 days. The Forecast part then says from when it has data.
- All limits here are reporting rules chosen by the project. None is a clinical cutoff.
