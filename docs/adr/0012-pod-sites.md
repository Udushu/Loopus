# ADR 0012: Pod sites compared with each other

Status: accepted (owner approved the plan, 2026-12-15).

## Context
The owner suspects that insulin works less well at some pods or sites and wants to check it in the app. With a patch pump a new pod is always a new site, so the data cannot tell the two apart. The question is therefore about the site as a whole. Loop uploads a pod change as "Site Change" (to verify on the owner's site).

This is a small part of the response analysis that the specification puts in Phase 5. The owner asked for it on its own. The rest of Phase 5 has not started.

## Decision
- A site runs from one site change to the next. Changes within 30 minutes are one change.
- Analysis › Changes opens a screen with the sites of the last 90 days, whatever range is chosen: a shorter one holds too few sites.
- Two signs per site:
  - **Above forecast:** glucose measured an hour after a Loop forecast, minus the forecast, away from meals.
  - **Insulin used:** known insulin as a percentage of the scheduled basal plus the logged carbs at the uploaded carb ratio. This allows for different amounts of carbs and for changed settings.
- A site is a "possible poor site" only when both are above the limit. The limit is the median of the other sites plus twice their typical spread (scaled median distance), and at least 10 mg/dL or 10 points above the median. The floor keeps small differences from standing out when sites are very alike.
- Compared: ended sites of 1 to 5 days with enough forecasts and known insulin, and with 5 other such sites. The others are listed with the reason. The site in use is never compared: this is a look back, not an alert.
- For a possible poor site the screen says whether it was so from the first day or got worse after it. A table shows the medians by day of wear.
- Every result names other causes. The words "bad pod" and "bad site" are not used, and nothing says when to change a site.

## Not included
Tags for the place on the body. They would be the first health notes typed into Loopus and need storage, deletion and export rules. They are useful only once site changes are known to be uploaded, so this is a separate decision.

## Limits
- It cannot prove a poor site. Illness, carbs that were not logged, the sensor and activity look the same.
- Loop corrects for high glucose, so a poor site shows partly as extra insulin and less as a forecast error.
- Insulin still active from the last site counts for the site in which it was given.
- 90 days hold about 30 sites, so one or two can stand out by chance.
- The limits are reporting rules. They have not been checked against known poor sites.
