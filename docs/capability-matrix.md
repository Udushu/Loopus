# Capability matrix (template)

What the owner's Nightscout site actually sends, field by field. `docs/nightscout-api-mapping.md` says what the API documents; this file records what one real setup uploads, so later phases know which fields they can rely on.

**Rules (AGENTS.md, specification §10):**

- Record **shapes, never values**: "present, number, mg/dL", not "7.4". No glucose values, times, URLs, tokens, record IDs or exports, and no screenshots of real data.
- Fill it in **on the owner's own device**, or from what the owner describes in words. Never paste a real record into an issue, PR, chat or AI prompt to fill it in.
- Every row the owner has not confirmed stays **unverified**.

## How to fill it in

1. Connect Loopus to your site with a read-only token (Settings › Nightscout). "Test connection" shows which collections the token can read and the server version.
2. For each row below, check whether Loopus shows the value on Live (glucose, the strips, the dashed forecast) or "not reported".
   For treatments and profile, open Insulin › Data check. It counts how many records have each field, on the phone only. Write the answers in words, not the counts.
3. Write **present**, **sometimes**, **absent** or **unknown** in Availability, the date in Checked, and anything surprising in Notes, in words.

## Setup

| Item | Value |
|---|---|
| Nightscout version (from "Test connection") | unverified |
| Hosting (self-hosted, Nightscout Pro, other; no URL) | unverified |
| Uploader of CGM data (Loop, Dexcom Share bridge, other) | unverified |
| Loop version | unverified |
| Pump type (Omnipod DASH, Medtronic, other) | unverified |
| CGM type | unverified |
| Collections readable with the token: entries, treatments, devicestatus, profile | unverified |

## entries

| Field path | Type and units | Meaning | Used by Loopus | Availability | Confidence | Checked | Notes |
|---|---|---|---|---|---|---|---|
| `type` | string, `sgv` | Sensor glucose record | Only `sgv` becomes a sample | unknown | documented | | |
| `sgv` | number, mg/dL | Glucose value | Live numeral, chart, Reports | unknown | documented | | |
| `units` | string, `mg/dl` or `mmol` | Unit of `sgv` when not mg/dL | Converted with 18.018 if `mmol` | unknown | to verify on device | | |
| `date` | number, epoch ms | Measurement time | Freshness, chart, paging | unknown | documented | | |
| `direction` | string | Trend arrow | Trend words and ring arrow | unknown | documented | | |
| `identifier` | string | v3 record identity | Deduplication | unknown | to verify on device | | |
| `srvModified` | number, epoch ms | Server modification time | Newer edit wins | unknown | documented | | |

## devicestatus (Loop)

| Field path | Type and units | Meaning | Used by Loopus | Availability | Confidence | Checked | Notes |
|---|---|---|---|---|---|---|---|
| `created_at` | ISO 8601 | Upload time | Device-status age and stale note | unknown | documented | | |
| `loop.timestamp` | ISO 8601 | Loop cycle time | Loop cell "N min, last cycle" | unknown | documented | | |
| `loop.iob.iob` | number, U | Insulin on board, may be negative | IOB cell, meal detail (ADR 0010) | unknown | documented | | |
| `loop.cob.cob` | number, g | Carbs on board | COB cell | unknown | documented | | |
| `loop.predicted.startDate` | ISO 8601 | Forecast start | Dashed forecast line | unknown | documented | | |
| `loop.predicted.values` | array of numbers, mg/dL | Forecast, 5 min apart expected | Dashed line, Eventual cell (last value), cycle replay | unknown | to verify on device | | Spacing. A forecast with an element that is not a number is rejected whole (ADR 0017) |
| `loop.enacted.rate` | number, U/h | Enacted temp basal | Temp basal cell | unknown | documented | | |
| `loop.enacted.duration` | number, unit unknown | Temp basal duration | Stored only | unknown | to verify on device | | Minutes or seconds? |
| `loop.enacted.bolusVolume` | number, U | Automatic bolus | Stored only (Phase 3) | unknown | documented | | |
| `loop.failureReason` | string | Why a cycle failed | Stored only; cycle replay (ADR 0017) | unknown | documented | | Does a failed upload repeat the last cycle time? |
| `device` | string | Uploading device | Cycle replay: only way to tell two uploaders apart | unknown | to verify on device | | Stable across uploads? Unique per phone? |
| `loop.iob.timestamp`, `loop.cob.timestamp` | ISO 8601 | Time of the value | Cycle replay, value time and the IOB/COB lanes | unknown | to verify on device | | Same as `loop.timestamp`, or later? |
| `loop.cob.timestamp` present when `loop.cob.cob` is | ISO 8601 | Time of COB | COB lane; a hollow dot when only the upload time is known | unknown | to verify on device | | How often is it missing? |
| Repeated uploads | | One cycle uploaded more than once | Cycle replay groups them (ADR 0017) | unknown | to verify on device | | How often, and with the same values? |
| `pump.reservoir` | number, U | Reservoir | Reservoir cell | unknown | documented | | Omnipod: missing above 50 U and when the reading is older than 15 min (Loop source). The cell then follows ADR 0018 |
| `pump.manufacturer` | string | "Insulet" for every Omnipod | Reservoir and Pod cells | unknown | documented | | |
| `pump.reservoir_display_override` | string | Loop's pump message, such as "Signal Loss" | Line under the pump cells | unknown | documented | | In the language of Loop's phone |
| `pump.battery.percent` | number, % | Pump battery | Not shown yet | unknown | documented | | |
| `pump.suspended` | boolean | Pump suspended | Stored only | unknown | documented | | |
| `uploader.battery` | number, % | Phone battery | Not used | unknown | documented | | |

Loop uploads no pod expiry. The Pod cell estimates it from the last "Site Change" (ADR 0018); without one it shows "not reported".

## treatments and profile (Live since ADR 0006, Insulin since ADR 0008)

| Collection | What to note | Availability | Checked | Notes |
|---|---|---|---|---|
| treatments | Event types seen (in words, e.g. "Temp Basal, Correction Bolus, Carb Correction") | unknown | | Live markers, 24 h list, basal panel |
| treatments: bolus | Does each bolus have `insulin` and `automatic`? | to verify on device | | Absent `automatic` shows "type not reported" |
| treatments: bolus | `programmed` present? Sometimes above `insulin`? | to verify on device | | Boluses stopped early |
| treatments: bolus, temp basal | `syncIdentifier` on every record? Repeated uploads? | to verify on device | | Counting each dose once |
| treatments: temp basal | `amount` present on all, some or none? | to verify on device | | Better than rate × time |
| treatments: temp basal | `reason` "suspend" seen after a real suspension? | to verify on device | | Suspended time |
| treatments: carbs | `carbs` and `absorptionTime` present? | to verify on device | | |
| treatments: carbs | `userEnteredAt` present? | to verify on device | | Without it, carbs and bolus are listed apart |
| treatments: bolus | `insulinType` names seen? | to verify on device | | Data check only |
| treatments: temp basal | `rate` or `absolute`, `duration` in minutes? | to verify on device | | Basal row and panel |
| treatments: suspend / resume | "Suspend Pump" and "Resume Pump" seen? | to verify on device | | |
| treatments: override | "Temporary Override" with `reason`, `duration`, `correctionRange`? | to verify on device | | Loop target row |
| profile | Present or absent; one store or several; `defaultProfile`, `startDate` | to verify on device | | Profile row |
| profile: history | More than one profile? Start date and time zone understood? | to verify on device | | Estimated basal uses the profile in effect then |
| profile: upload time | `srvCreated` or `created_at` set? Later than `startDate` for any profile? | to verify on device | | Cycle replay marks a profile uploaded after the cycle |
| profile: schedules | `basal`, `target_low`, `target_high` with `timeAsSeconds`; `units`; `timezone` | to verify on device | | Scheduled basal, Loop target |
| profile: schedules | `sens` and `carbratio` with `timeAsSeconds`? | to verify on device | | Analysis › Changes |
| treatments: events | "Site Change" at every pod change? | to verify on device | | Analysis › Changes › Pod sites, and the Pod and Reservoir cells on Live; empty without it |
| treatments: events | Sensor change, site change, exercise or notes logged? | to verify on device | | Context in Analysis |
| devicestatus | How far back do forecasts go? (Analysis › Forecast shows the first one) | to verify on device | | Forecast error |

## Server behaviour

| Behaviour | Availability | Checked | Notes |
|---|---|---|---|
| Rate limiting (429 with `Retry-After`) seen | unknown | | Loopus backs off and honours it |
| How far back data goes per collection (retention) | unknown | | Settings shows the last sync; Phase 2 shows coverage |
| Records without `identifier` | unknown | | Loopus falls back to `_id`, then a fingerprint |
