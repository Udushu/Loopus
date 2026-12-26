# ADR 0019: Home Screen widget

Status: accepted (owner request, 2026-12-20). Amended 2026-12-26: redesign, insulin on board and Loop's forecast, the app's colour settings.

## Context
The owner asked for a Home Screen widget that shows the current glucose without opening Loopus. Widgets are X01 in the specification (Phase 5). Phase 5 was open only for Atlas (ADR 0014) and cycle replay (ADR 0017). This request opens widgets only. The Watch, Live Activities and notifications stay closed.

iOS chooses when a widget is redrawn and when its data is reloaded. This is usually every 15 to 60 minutes, and it can be later. A widget cannot be monitoring, and it is not an alarm. Dexcom Follow stays the first line for alarms.

## Decision
- **Two sizes.** Small: the latest glucose in the chosen unit, the trend arrow, the range words ("In range", "Below range", "Above range", "Very low", "Very high") with the same icon as Live, and the age of the reading ("4 min ago"). Medium: the same on the left, and on the right the last 3 hours as a line with the owner's in range shaded behind it.
- **Stale is marked.** The freshness thresholds are the app's own display-only thresholds (default 10 and 15 minutes). After the stale threshold, the numeral is struck through and greyed. The trend arrow and the range words are hidden, as on Live. In their place the widget shows "Stale" with a clock icon, then "Measured 12:31". The chart line turns grey. Between the warning and the stale threshold, the age has a clock icon and is drawn in the accent colour. The words say it as well, so colour is never the only sign. Each timeline holds one entry per minute for an hour, so the widget goes stale on time even when iOS does not reload it.
- **Missing data is never zero.** No site connected: "Connect Nightscout in Loopus". No reading in the last 3 hours: "No recent reading". No fetch and nothing cached: the same.
- **The widget fetches the newest glucose itself (owner choice: option B).** When iOS asks for a timeline, the widget sends one GET for the glucose of the last 3 hours through the same `NightscoutAPI`. This means the same allowlist, `PolicyEnforcingTransport` and token exchange. Since the amendment it also sends one GET for Loop's newest device statuses (below). It fetches no treatments.
- **Sharing with the app, without an App Group.** The app and the widget share one Keychain access group, `<team>.loopus.shared`. The read-only token moves into it on the first launch after the update. A second Keychain item in the same group holds the widget settings: the site address, the unit, the in range and the tight range, the freshness thresholds, the palette, the Light/Dark/System setting and the chart colours. Both items are this device only and available after first unlock. They are never synced, and never stored in UserDefaults or files. A Keychain group needs no setting on the Apple Developer portal, while an App Group does, and the owner has no Mac.
- **The widget keeps its own last fetch** in its own container (Application Support, excluded from backup, file protection until first unlock). When a fetch fails, it shows that cached reading, which the freshness rule soon marks as stale. The app's GRDB cache stays private to the app.
- **The app asks for a reload.** After a sync that brings a newer reading, and when a widget setting changes, the app writes the settings and calls `WidgetCenter.reloadAllTimelines()`. On disconnect, the app deletes the widget settings, so the widget shows "Connect Nightscout in Loopus" and forgets the site.
- **Tap opens Loopus.**
- **Demo data in the widget gallery.** The preview and the placeholder use a synthetic 3-hour series marked "Demo". Nothing is fetched for them.
- **Calculations in `AnalyticsCore`.** `GlucoseGlance` gives the latest reading, freshness, range status, trend, change per 5 minutes and the chart readings. It is tested on Linux. The widget view only draws it.
- **Signing.** The widget is an app extension with the bundle ID `<prefix>.loopus.widget`. The `certs` lane registers it and makes its App Store profile in match. The `beta` lane signs both targets. The existing app profile already allows the Keychain group, so it stays valid.

## Amendment, 2026-12-26: redesign, insulin on board, forecast, colours
The owner found the first version too plain: the range showed as a dark box, there was no forecast and the information was not well captured. After an Impeccable critique and rendered mockups (`.impeccable/mocks/widget/`), the owner decided:

- **Insulin on board on every widget, small and medium.** It is what sets Loopus apart from a CGM follow widget. It is Loop's own reported value with the age of Loop's cycle: "IOB 1.25 U · Loop 3m", two decimals as on Live, negative values kept. Not reported: "IOB not reported". When Loop's cycle is older than the stale threshold, the line gets a warning icon and stays readable, because the value may be out of date. Never calculated by Loopus.
- **Loop's forecast.** Medium: 1 hour after the now line, dashed, in the colour of the zone where it ends (ADR 0020), with its end value labelled. Small: 30 minutes. Hidden when the reading or Loop's cycle is stale, so an old forecast is never shown next to "now".
- **One more read-only request.** `LatestLoop` sends one GET to `/api/v3/devicestatus` for the newest 10 records of the last 3 hours, newest first, through the same client. It keeps the newest record that has Loop's insulin on board or forecast: a failed cycle and other uploaders are skipped, so the age keeps growing until Loop completes a cycle. The two requests run at the same time; each falls back to the widget's cache on its own, so a token that cannot read device statuses still gives the glucose. `LoopGlance` (AnalyticsCore, tested on Linux) gives the values to draw.
- **Layout.** Thin numeral with the freshness ring of Live around the trend arrow (dashed with the age inside when stale); the unit with the change per 5 minutes; "In range · 2 min ago", or a flag with icon outside the range; insulin on board. Medium chart: 3 hours past and 1 hour ahead, the in range band with hairline edges labelled with its limits, the tight range inside it, the line in the colour of its zone, gaps hatched, a dotted now line and the labels "7 PM … now +1 h". Small chart: the last hour and 30 minutes ahead, no labels.
- **The widget follows the app's colour settings.** The palette, the Light/Dark/System setting and the chart colours (colour or monochrome) are the app's. Light or Dark in the app wins over the phone; System follows the phone. With Light or Dark the widget fixes its colours to that mode, because WidgetKit cannot set a widget's appearance. With System it keeps adaptive colours and lets iOS resolve them when it shows the widget: reading the mode in the widget gave light on a dark Home Screen (owner's phone, 2026-12-26).
- **Clear and Tinted Home Screens.** iOS draws the widget in one colour. The bands become dashed outlines and the range flag an outline, so nothing turns into a solid block.

## Approaches considered
- **A. The widget shows only what the app saved** (App Group, shared cache). Simpler, and the token stays in the app. But the widget would be only as fresh as the last time the app was open or the last background refresh, which can be hours old. Not chosen by the owner.
- **B. The widget also fetches glucose itself** (chosen). It is fresher, and it uses the same read-only client.
- **Shared GRDB cache in an App Group.** It would need the database moved, an App Group registered on the portal by hand, and SQLite locking between two processes (a suspended process holding a lock is killed by iOS). Not needed for 3 hours of readings.

## Not included
- Lock Screen widgets, StandBy layouts, interactive buttons, the Watch and Live Activities.
- Carbs on board, the pump and the reservoir in the widget. Treatments are not fetched.
- Alarms or notifications of any kind.

## Limits
- iOS decides when the widget reloads, within a daily budget. The reading can be older than on Live. The age and the stale mark are always shown.
- A slow or sleeping Nightscout server can make the widget show its cached reading.
- The unit, the ranges and the colour settings come from the app. A change shows in the widget after the app has been opened once.
- Loop's forecast is assumed to be 5 minutes between values, as in the rest of the app (to verify on device).
- CI builds the widget but cannot run it on a Home Screen. How often it reloads can be checked only on the owner's phone.
- The `certs` lane must run once before the next `beta` build (docs/BUILD.md).
