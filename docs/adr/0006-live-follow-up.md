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

### Owner feedback on the normal state (2026-12-16)
- **No labels for the latest reading and the forecast on the chart.** The numeral and the age line state the latest reading, and the Eventual cell states where Loop's forecast ends. This replaces the cut-forecast label above. The value at the drawn end of a cut forecast is no longer shown as a number: the owner cares about the long-term forecast, not about where the chart stops. The forecast stays dashed, and the legend still names it "Loop forecast"; in concise mode only the dashes and the Eventual cell ("forecast") tell it apart.
- **No sensor name on Live.** The readings come through Nightscout, and the sensor does not change how to read them. The source stays stored with each sample.
- **The freshness line shows only when the reading is not current** (getting old, stale or no data). It then still gives the last sync time and "Display only, not an alarm". The age is always visible, offline and failed-refresh notes are unchanged, and Settings always shows the last successful sync.
- **The Basal, Loop target and Profile rows are one line each**, which replaces the wording of PR C above. The value comes first, then a footnote-size detail beside it: "0.65 U/h  until 6:44 · scheduled 0.25", "5.6–6.0 mmol/L  scheduled", "Default". The detail goes below the value only when the text is too large or too long to fit.
- **An override shows in the Profile row** ("Exercise  override · until 7:30 PM"), and the Loop target row then shows the scheduled range beside the running one. The owner asked when a non-default profile expires. Nightscout profiles have no end time; overrides do.
- VoiceOver keeps the full wording, including "set by Loop" and "from the profile".

### Reading dots and high and low values (2026-12-16)
- **Reading dots** (Settings › Live chart, on by default): a dot on each reading, in the 3 h view only. Readings are about 6 pt apart there and 3 pt or less in longer views, where dots would merge into a thick line. So the owner does not have to switch them off for a longer view. The observed line is 1.2 pt under the dots.
- **High and low values** (Settings › Live chart, on by default): the value of the highest reading above its point and of the lowest below it, in every view. Plain numbers with no leader line. They are measured readings in the visible window, never the forecast. On a tie the newest counts. The vertical scale grows only when a value needs the room.
- Concise chart does not change either setting. It moves to the same Settings group.

### Chart scale (2026-12-16)
- Settings › Live chart › **Glucose scale**: Auto (default, the scale used so far), 2–16 mmol/L and 2–22 mmol/L. There is no custom scale (owner decision): badly chosen limits could make a low hard to see, which is a safety risk. It applies to the Live chart only, not to Reports or Analysis.
- **A fixed scale never hides data.** It stretches when a reading or the forecast in view goes past a limit, and returns when that value leaves the view. Cutting or pinning the line at the edge would hide or misstate a reading.
- With high and low values on, a fixed scale keeps a constant strip below its lower limit for the low value, so the scale does not move with the readings.
- Axis labels that would touch are left out, in this order of importance: your range, the top of a fixed scale, 13.9, the top of your tight range, the bottom of a fixed scale. Logic: `ChartScale` in `Domain`, tested on Linux.

### Relative time axis (2026-12-16)
- Settings › Live chart › **Time axis**: Clock time (default) or Relative. Relative time is 0 at the current reading. Negative hours are the past and positive hours are the forecast. Labels carry an "h" ("−3h", "0", "+1h"), so they are not read as hours of the day.
- **On a stale reading 0 is now**, not the reading. Otherwise the missing time after the reading would have positive hours and look like a forecast.
- Only the labels under the plot change. Tapped markers and the rows below keep clock times. Logic: `ChartTimeAxis` in `Domain`, tested on Linux.

## Consequences
- SPECIFICATION.md §2 gains L04 (range status), L05 (Loop target and profile) and L06 (concise chart), and L02/L03 name the basal panel and the treatment list.
- Field guide §6 and §7.1 describe the status line, the concise chart, the basal panel, and the toolbar without a refresh button.
- The three ranges stay apart: the standard bands (Reports), your range and your tight range (Settings), and the Loop target (from Loop). Each is labelled where it appears.
- The Loop upload shapes for treatments and profiles are expected, not verified (`docs/nightscout-api-mapping.md`). PR B and PR C use synthetic fixtures and mark them "to verify on device".
- Longer basal and bolus history, totals and reconciliation stay in Phase 3 (Insulin).
