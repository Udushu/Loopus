# ADR 0010: Insulin on board before meals

Status: accepted (owner approved the proposal, 2026-12-15).

## Context
The owner wants to see the insulin on board before a meal bolus, with basal included and separate from earlier boluses. The question behind it: do meals after a lot of basal end low more often?

Loop's uploaded insulin on board cannot answer that. Loop counts basal relative to the schedule (`netBasalUnits` in LoopKit): scheduled basal counts as zero. A high scheduled basal is therefore not visible in it.

## Decision
- A new estimate, `insulin.onboard` v1, counts all basal. It uses `insulin.basal` v1 and Loop's exponential curve and presets. It is split into earlier manual boluses, automatic boluses, scheduled basal, and basal above or below the schedule.
- The meal bolus is separate and not in the total. It is the manual boluses from 30 minutes before to 15 minutes after the meal.
- Loop's own value is shown next to the estimate, never mixed with it.
- The insulin type is chosen in Settings. (Corrected 2026-12-15: this said that Loop does not upload it. Loop can send a brand name with each dose as `insulinType`. The setting stays; Data check shows the uploaded names.) Fiasp is the default (owner decision). It is a display preference in `UserDefaults` and is never sent anywhere.
- Any unknown basal in the 370 minutes before makes the total unavailable. It is never filled with zero.
- A comparison, `analysis.mealbasal` v1, puts meals in three equal groups by active basal. It shows how many went below 70 mg/dL, next to start value, carbs, meal bolus and earlier boluses, so that other differences are visible.
- The comparison follows meals for 4 hours whatever is chosen for the list, because lows can come after 3. It needs 5 meals per group. Meals that started low are not used.

## Why this is not Phase 5
It describes logged meals and the insulin before them. It does not estimate the user's own response to insulin, and it suggests no dose, timing or setting. Phase 5 still waits for the owner.

## Limits
- The curve is a population curve. Real action differs by person, site and day.
- Doses are as reported by Loop or from the schedule. They are not proof of delivery, and insulin stays labelled partial.
- The groups are not corrected for anything. Basal is often high because glucose was high or rising, and the schedule differs by time of day.
- Meals are only as good as the logged carbs.
