# ADR 0014: Atlas, days compared with each other

Status: accepted (owner chose the mock-up and asked for the implementation, 2026-12-16).

## Context
Loopus downloads 90 days of glucose, insulin, carbs and forecasts, but every report cuts them by time of day or by range. The owner asked for something bolder: find similar days and repeating patterns, learn as data arrives, and show it in Analysis.

Days with a CGM do repeat. Lobo et al. (IEEE TBME 2021, doi 10.1109/TBME.2021.3103127) matched about 99% of 42,595 daily profiles to 483 typical ones. Clustering one person's days is much less clear: Degen and Abdallah (arXiv 2211.07393) grouped 253 days of one Loop user by insulin, carbs and glucose, and the groups were weak (silhouette 0.08 to 0.19). So Atlas must not promise groups before it has shown that they are there.

The specification puts retrospective research in Phase 5. The owner opened Phase 5 for Atlas only. Widgets, Watch, Live Activities, notifications and insulin-response analysis stay closed.

## Decision
Three steps, each its own pull request:
1. **Map and closest days** (this one).
2. **Kinds of days**, shown only when the groups stay the same when days are left out. Also drift: are recent days somewhere new?
3. **Findings**: a pattern is looked for in older days, then checked on days it has not seen. Findings that do not repeat stay visible as such.

For step 1:
- Every whole local day with at least 70% coverage is compared with every other: glucose by half hour (60%), insulin above the scheduled basal (20%) and logged carbs (20%). The weights are a choice, not a result. Today is left out because it is not over.
- A glucose pattern may be up to an hour earlier or later. A longer shift is a different day.
- What is not known is left out of a comparison. It is never zero. A day without carb entries has unknown carbs.
- The map is metric multidimensional scaling. t-SNE and UMAP can draw groups that are not in the data. The method has no random part, so the same days give the same map.
- Closest days come from the full comparison, not from the map, and show the night that followed. The wording is "this is what happened then, not a forecast".
- From 14 days there are closest days, from 28 a map. Before that the screen says that it is still learning.
- It runs on the phone when the screen opens, over the cached 90 days. No AI service, no new endpoint, nothing stored.

## Approaches considered
- **A pretrained glucose model on the phone.** None with evidence in type 1 diabetes and a clear licence was found, and its reasons cannot be shown.
- **Matching days to the published typical ones.** It needs that set, whose licence is not stated, and says nothing about insulin or carbs.
- **Comparing the user's own days directly** (chosen). Every step can be explained and tested with planted patterns.

## Not included yet
- Loop's forecast misses in the comparison. They belong to the findings.
- A summary per day that outlives the 90-day cache. Learning over a longer time needs it, with its own storage, deletion and export rules. This is a separate decision.

## Limits
- The weights and limits are reporting rules. They have been tested with made-up days only.
- Insulin is partial, so a difference in insulin can be a difference in what was uploaded.
- Glucose differences are averages over a day. Two days with one short low at different times can still count as alike.
- The map can move when a day is added or drops out. A flat drawing cannot show every difference.
- Three alike days say little about what comes next. The screen gives no probability.
