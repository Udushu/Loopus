# ADR 0011: Boluses and carbs of a meal

Status: accepted (owner approved the plan, 2026-12-15).

## Context
One meal can have several boluses: before it, with it and hours later. The meal screen listed them without clock times and without carbs, and the chart did not show them. The owner asked to see all of them on the chart, with the carbs of each bolus where that is reliable.

Loop uploads no link between carbs and a bolus. Its code shows an order that can be used: the bolus screen saves the carbs first (`userEnteredAt`) and then sends the bolus. The time of the carbs (`created_at`) is chosen by the user and can be earlier or later.

## Decision
- The meal chart uses the marker lane of Live, with the same symbols.
- The list shows every manual bolus, every bolus without an amount and every carb entry, in time order.
- Carbs and a bolus share a row only when the bolus started within 2 minutes of saving the carbs, one to one, the closest pair first. One record that holds both is also one row. Automatic boluses are never linked.
- Without `userEnteredAt` nothing is linked. Being close in time is not enough.
- Carbs that count as another meal are shown and marked. The grouping of meals does not change.

## Limits
- If the user saves carbs without a bolus and gives a separate bolus within 2 minutes, the two are shown together.
- An entry that was edited later keeps its first time of saving, so a bolus given with the edit is listed apart.
- Not yet checked on the owner's site: Insulin › Data check counts `userEnteredAt`.
