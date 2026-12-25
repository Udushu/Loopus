# ADR 0018: Reservoir and pod life on Live

Status: accepted (owner asked for it, 2026-12-25).

## Context
The owner reported that the remaining insulin and the remaining life of the pod were not shown correctly. The source of Loop, OmnipodKit, NightscoutService and NightscoutKit shows why:

- Loop uploads no pod expiry. The Pod cell was always empty.
- An Omnipod cannot measure more than 50 U. Above that Loop sends no `pump.reservoir`. Nightscout shows "50+ U" when it is missing; Loopus showed "not reported".
- Loop also leaves the number out when its last reading is older than 15 minutes. It stores a reading only when the level changes, so the number can be missing on a nearly empty pod, for example while insulin is suspended or the signal is lost.

## Decision
- **Pod life** is an estimate: last site change + 72 h, and + 80 h for the time the pod stops. Live shows the time left and the weekday and time. No site change in the last 80 h: "not reported".
- **Reservoir**: the number when Loop sends it. If not, the last number of this pod with its time. If this pod never had a number, "50+ U".
- **"50+ U" needs evidence**: an Omnipod with a known start, a recent upload, no pump message, and every device status since the start downloaded. Otherwise "not reported". Nightscout's rule (missing means 50+) could show "50+ U" on a nearly empty pod.
- **A number in the first 15 minutes after a change** is ignored, because Loop can still repeat the old pod's. A new pod starts above 50 U.
- **Pump message**: Loop's text is shown as uploaded, only from a recent upload. It is never parsed, because it is in the language of Loop's phone.
- The rules are `PodStatus` in `AnalyticsCore`, worked out again as time passes. The message is read from the cached raw record, so there is no migration.

## Limits
- "Site Change" comes from newer Loop versions and is not yet verified on the owner's site. A change logged by hand counts too.
- Loop writes the site change when setup ends, so the estimate can be some minutes later than Loop's own expiry. Check the Loop app.
- With a pump message, a pod above 50 U shows "not reported" and the message.
- Display only. No notification, no alarm and no advice on when to change a pod (ADR 0012).
