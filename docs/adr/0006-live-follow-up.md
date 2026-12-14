# ADR 0006: Live follow-up after the first on-device check

Status: accepted (owner, 2026-12-14). Design approved "as is" from `mocks/live-followup.html`.

## Context
The owner installed the Phase 1 TestFlight build and connected their own Nightscout site. On the phone, Live had gaps (`docs/phase-1b-handover.md` §3). Two of them are spec items that Phase 1 did not deliver: L02 "meal and bolus markers" and L03 "delivered/enacted basal where present". The others are new requirements: a visible high or low status, the Loop target, the active profile, a basal chart as reported by Loop, a shorter chart, and no refresh button. This ADR records the new requirements and the design decisions for all of them.

## Decision

### High and low status (PR A)
- One line under the numeral states where the reading sits against **your range** (ADR 0003): "Above your range (10.0)", "Below your range (3.9)", or "In your range (3.9–10.0)" in grey. The in-range line keeps the header the same height.
- "Very low (below 3.0)" and "Very high (above 13.9)" use the fixed standard limits (54 and 250 mg/dL). They apply only when the reading is also outside your range. They add a wash behind the words.
- Words and an icon (up or down to a line) carry the meaning. The fixed `low` and `high` colours only support them. The numeral stays ink.
- Values are compared as they are shown (0.1 mmol/L or 1 mg/dL), so a numeral that reads 10.0 is never "above 10.0". Logic: `RangeStatus` in `Domain`, tested on Linux.
- No status on a stale reading, in the same way as the trend words. VoiceOver reads the status in the header label.
- Display only. No sound, haptics, notifications, badges, background checks or motion. It is not an alarm.

### Concise chart (PR A)
- Settings › Display › "Concise chart", off by default. When on, Live hides the chart legend and the "No data" labels. Gaps stay hatched, and the chart's VoiceOver summary still reports them.

### Refresh (PR A)
- The toolbar refresh button is removed. This changes field guide §7.1. Pull to refresh stays as the manual refresh (spec §2, "manual refresh plus foreground polling"). VoiceOver gets a named "Refresh" action on the current-glucose header. Demo mode keeps the demo state menu.

### Treatments (PR B, completes L02)
- Chart marker lane: △ carbs, ▼ manual bolus, short ticks for automatic boluses. Tap a marker to see its details. The details say "uploaded by Loop", not "delivered".
- A "Boluses and carbs" row under the Loop section opens the last 24 h, newest first: time, amount, and manual, automatic or "type not reported". Automatic boluses are one row with a count. No totals on Live (spec §6.2).

### Basal, Loop target, profile (PR C, completes L03)
- **Basal row** in the Loop section, replacing the "Temp basal" cell. It shows a running temp basal ("Temp, set by Loop · ends 10:07 · scheduled 0.85"), otherwise the scheduled rate ("Scheduled, profile Default"), otherwise "—" with "not reported". A zero temp is a real value and shows "0 U/h". A suspended pump is stated in words.
- **Basal panel** under the glucose plot, on the same time axis, with its own U/h scale (spec §2: insulin never shares the glucose axis). Temp basals set by Loop are a stepped area. The scheduled rate is a dashed step line. The panel labels itself ("Basal U/h · set by Loop", "Scheduled"), so it stays readable in concise mode. Rates are not printed on each step; tap a step to see its rate.
- **Loop target row**: the correction range now, with its source (the profile schedule, or an override by name with its end time). It is not drawn on the chart, so it is never mixed up with your range or the standard bands.
- **Profile row**: the active profile's name and start time, or "No active profile found on the site".

### Owner feedback on the first build (2026-12-14)
- **Hour labels sit directly under the glucose plot, and the treatment markers directly under the hour labels**, so both the curve and a marker are next to the time scale. The basal panel follows the markers. (The first try put the markers between the plot and the hour labels; the owner found the times too far from the curve.) A marker's label is drawn only where it clears the next marker in its row; in a cluster the last marker carries the label, and a tap shows any marker's amount.
- **The forecast takes at most a third of the plot width**: the chart shows the forecast up to half the window past now (1.5 h in the 3 h view, 3 h in the 6 h view). When the forecast is cut, its label names the time of the drawn end ("Loop forecast 5.6 at 17:40"). Loop's last forecast value stays in the Eventual cell.
- **No title bar on Live.** Live is the expected state, so the screen does not say "Live". Only a problem gets a note at the top: offline, a failed refresh, or a stale reading. The demo marker and the demo state menu move into the content in demo mode.

## Consequences
- SPECIFICATION.md §2 gains L04 (range status), L05 (Loop target and profile) and L06 (concise chart), and L02/L03 name the basal panel and the treatment list.
- Field guide §6 and §7.1 describe the status line, the concise chart, the basal panel, and the toolbar without a refresh button.
- The three ranges stay apart: the standard bands (Reports), your range and your tight range (Settings), and the Loop target (from Loop). Each is labelled where it appears.
- The Loop upload shapes for treatments and profiles are expected, not verified (`docs/nightscout-api-mapping.md`). PR B and PR C use synthetic fixtures and mark them "to verify on device".
- Longer basal and bolus history, totals and reconciliation stay in Phase 3 (Insulin).
