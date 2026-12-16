# ADR 0013: Quick sync on opening, and background refresh

Status: accepted (owner request, 2026-12-16).

## Context
When the owner opens Loopus, the last reading is old until a sync ends. The sync fetched glucose first but Live showed it only after all four collections were stored. Each pass also re-reads 24 to 48 hours.

Until now Loopus refreshed only while it was open. The owner asked for a background refresh so that the app opens with newer data. Dexcom Follow stays the first line for alarms. This is a small Apple integration asked for on its own; the rest of Phase 5 has not started.

## Decision
- **Show data as it arrives.** Live reloads after each collection's recent window. Reports, Insulin and Analysis recalculate only at the end of a pass, so they never use new glucose with old treatments.
- **Quick sync.** One request for glucose since the newest cached reading (at most 24 h) and one for the newest device status. It runs before the full pass when the app opens and on pull to refresh, not on every poll.
- **No checkpoint.** The quick sync never reads or writes the sync state. It can leave gaps, such as the device statuses between two runs. The next full pass starts from its own checkpoint and fills them.
- **After a failed quick sync** the full pass still runs when only one collection cannot be read (for example 403). It does not run when the server is unreachable, busy or refused the token.
- **Background refresh.** A `BGAppRefreshTask` runs the quick sync only. Loopus asks for one 15 minutes after it leaves the foreground and again on each run. It is requested only while a site is connected. Failures are not shown.
- **No switch in the app.** iOS has one per app (Settings › General › Background App Refresh).
- It uses the same GET-only client, allowlist and Keychain token. There is no server, push or notification.

## Not included
Alarms and notifications. A refresh that can be hours late would give late or false warnings.

## Limits
- iOS chooses when the refresh runs, from how the app is used, battery and network. It can be hours late or never, and it does not run after the app is force-quit until it is opened again.
- A background run does not fetch treatments. Boluses and carbs arrive with the full pass when the app opens.
- "Synced" on Live means the last full sync, so it can be older than the newest reading for a moment.
- A slow or sleeping Nightscout server still causes a wait.
- CI cannot prove that iOS runs the task. This needs the owner's phone.
