# ADR 0018: Home Screen widget

Status: accepted (owner request, 2026-12-20).

## Context
The owner asked for a Home Screen widget that shows the current glucose without opening Loopus. Widgets are X01 in the specification (Phase 5). Phase 5 was open only for Atlas (ADR 0014) and cycle replay (ADR 0017). This request opens widgets only. The Watch, Live Activities and notifications stay closed.

iOS chooses when a widget is redrawn and when its data is reloaded. This is usually every 15 to 60 minutes, and it can be later. A widget cannot be monitoring, and it is not an alarm. Dexcom Follow stays the first line for alarms.

## Decision
- **Two sizes.** Small: the latest glucose in the chosen unit, the trend arrow, the range words ("In range", "Below range", "Above range", "Very low", "Very high") with the same icon as Live, and the age of the reading ("4 min ago"). Medium: the same on the left, and on the right the last 3 hours as a line with the owner's in range shaded behind it.
- **Stale is marked.** The freshness thresholds are the app's own display-only thresholds (default 10 and 15 minutes). After the stale threshold, the numeral is struck through and greyed. The trend arrow and the range words are hidden, as on Live. In their place the widget shows "Stale" with a clock icon, then "Measured 12:31". The chart line turns grey. Between the warning and the stale threshold, the age has a clock icon and is drawn in the accent colour. The words say it as well, so colour is never the only sign. Each timeline holds one entry per minute for an hour, so the widget goes stale on time even when iOS does not reload it.
- **Missing data is never zero.** No site connected: "Connect Nightscout in Loopus". No reading in the last 3 hours: "No recent reading". No fetch and nothing cached: the same.
- **The widget fetches the newest glucose itself (owner choice: option B).** When iOS asks for a timeline, the widget sends one GET for the glucose of the last 3 hours through the same `NightscoutAPI`. This means the same allowlist, `PolicyEnforcingTransport` and token exchange. It sends no other request, and it fetches no treatments or device status.
- **Sharing with the app, without an App Group.** The app and the widget share one Keychain access group, `<team>.loopus.shared`. The read-only token moves into it on the first launch after the update. A second Keychain item in the same group holds the widget settings: the site address, the unit, the in range, the freshness thresholds and the palette. Both items are this device only and available after first unlock. They are never synced, and never stored in UserDefaults or files. A Keychain group needs no setting on the Apple Developer portal, while an App Group does, and the owner has no Mac.
- **The widget keeps its own last fetch** in its own container (Application Support, excluded from backup, file protection until first unlock). When a fetch fails, it shows that cached reading, which the freshness rule soon marks as stale. The app's GRDB cache stays private to the app.
- **The app asks for a reload.** After a sync that brings a newer reading, and when a widget setting changes, the app writes the settings and calls `WidgetCenter.reloadAllTimelines()`. On disconnect, the app deletes the widget settings, so the widget shows "Connect Nightscout in Loopus" and forgets the site.
- **Tap opens Loopus.**
- **Demo data in the widget gallery.** The preview and the placeholder use a synthetic 3-hour series marked "Demo". Nothing is fetched for them.
- **Calculations in `AnalyticsCore`.** `GlucoseGlance` gives the latest reading, freshness, range status, trend, change per 5 minutes and the chart readings. It is tested on Linux. The widget view only draws it.
- **Signing.** The widget is an app extension with the bundle ID `<prefix>.loopus.widget`. The `certs` lane registers it and makes its App Store profile in match. The `beta` lane signs both targets. The existing app profile already allows the Keychain group, so it stays valid.

## Approaches considered
- **A. The widget shows only what the app saved** (App Group, shared cache). Simpler, and the token stays in the app. But the widget would be only as fresh as the last time the app was open or the last background refresh, which can be hours old. Not chosen by the owner.
- **B. The widget also fetches glucose itself** (chosen). It is fresher, and it uses the same read-only client.
- **Shared GRDB cache in an App Group.** It would need the database moved, an App Group registered on the portal by hand, and SQLite locking between two processes (a suspended process holding a lock is killed by iOS). Not needed for 3 hours of readings.

## Not included
- Lock Screen widgets, StandBy layouts, interactive buttons, the Watch and Live Activities.
- Insulin on board, carbs and Loop status in the widget. They need device statuses and treatments, and so a second request.
- Alarms or notifications of any kind.

## Limits
- iOS decides when the widget reloads, within a daily budget. The reading can be older than on Live. The age and the stale mark are always shown.
- A slow or sleeping Nightscout server can make the widget show its cached reading.
- The unit and range come from the app. A change shows in the widget after the app has been opened once.
- CI builds the widget but cannot run it on a Home Screen. How often it reloads can be checked only on the owner's phone.
- The `certs` lane must run once before the next `beta` build (docs/BUILD.md).
