# ADR 0008: Phase 3 insulin reporting (partial)

Status: accepted (owner approved the plan, 2026-12-14). The exit gate is open.

## Context
Phase 3 (spec §9) delivers insulin reporting: I01, I02, §6.2. Its exit gate is "actual schema mapping and reconciliation complete; uncertainty visible; otherwise release partial reporting only". The capability matrix is still unverified, so this is **partial reporting**.

Loop's public uploader source (`docs/nightscout-api-mapping.md` §8) settles most field meanings. Three findings drive the rules here:

- Loop uploads the amount given when it knows it, otherwise the programmed amount, and does not say which.
- Loop never uploads scheduled basal. The time between temp basals can only be estimated.
- A suspension is a "Temp Basal" with rate 0 and `reason: "suspend"`. Resume is never uploaded.

## Decision

### Delivery
One PR for all of Phase 3 (owner request), as for Phase 2.

### Evidence
- Two visible levels: **reported by Loop** (boluses, temp basals, suspensions) and **estimated** (the schedule). The rest is **unknown**.
- Nothing is called confirmed or delivered. This differs from the mock (screen 6), which says "confirmed": the upload cannot prove it.
- Insulin on board, recommendations, forecasts and `loop.enacted` are never counted. Negative insulin on board changes nothing.

### Basal (`insulin.basal` v1)
One timeline without overlaps. The first rule that applies wins:

1. **Suspension:** 0 U/h for its reported time. Without a reported end, the time is unknown until the next temp basal, resume or bolus.
2. **Temp basal:** until its end, or the next temp basal or suspension. Loop's `amount` is used, spread evenly, when the record ran uncut and the amount is plausible. Otherwise rate × time.
3. **Schedule**, as an estimate: the profile version in effect at that time, in that profile's time zone. Only between two signs of Loop activity at most 30 minutes apart, with neither reporting a suspended pump, and only inside the downloaded time.
4. **Unknown.** Never 0.

### Boluses
- `automatic` true, false or absent gives automatic, manual or unknown type. Loop also writes false when it does not know. The definitions screen says so.
- Records with the same `syncIdentifier` are one dose; the newest server version wins. Different records with the same time and amount are never merged.
- A bolus without a usable amount is counted as a record, never as 0 U, and makes its day incomplete.

### Days and averages (`insulin.report` v1)
- Windows are whole local days, today included: 7, 14, 30, 90 or custom. A DST day has 23 or 25 h.
- A day is **complete** when it has ended, is fully downloaded, has basal known for at least 95% of its time and an amount for every bolus. The 95% is a reporting rule, like the 70% glucose coverage. The unknown part, at most 5%, is not filled in, so such a total can be slightly low.
- Other days show a known subtotal with a dashed outline and the reason. Daily averages use complete days only and say how many.
- Scheduled and reconstructed basal, and the net difference, use only time where both are known.

### Body weight
- The spec left optional weight to the owner (§10). It is on, and optional.
- Each complete day uses the weight in effect that day. Days before the first weight have no value.
- Weights are in one file with complete file protection, excluded from backups and never sent or exported. Disconnecting Nightscout does not delete them; the user deletes them on the same screen. Demo weights stay in memory.

### Profile history
The sync keeps 90 days. Recent Loop versions upload a profile only when it changes, so the one in effect can be older. After the profile backfill the sync makes one more allowlisted GET for the newest older profile.

### Data check
A screen counts event types and fields in the cached records, so the owner can fill in the capability matrix in words. It shows no amount, time or ID and has no share button.

## Consequences
- Live also benefits: a suspension uploaded by Loop now shows as one.
- A dose still running when Loop uploaded it can be counted at its programmed amount until Loop uploads it again.
- Insulin that never reached Nightscout (a pen, or a pump bolus Loop did not see) is invisible. No percentage on the screen covers it.
- Insulin totals are not in the CSV export: the owner approved glucose and treatments only (ADR 0007).
- The exit gate needs the owner: the Data check and capability matrix, then the insulin section of `docs/validation/external-comparison.md`.
