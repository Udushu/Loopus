# Handover: Phase 1 follow-up (Live gaps found on the owner's device)

Audience: the next coding or design agent. Date: 2026-12-14.
Read this page first. Then read the documents in §2, in the order given.

## 1. Where the project is

- Phase 1 (read-only Nightscout connection, local cache, Live) is merged: PRs #11–#17. CI is green on `main`.
- The owner installed the TestFlight build from `main` on 2026-12-14. They connected their Nightscout Pro site with a new `readable` subject. "Test connection" passed and live data is streaming.
- The owner then checked Live on the phone and found the gaps in §3. The plan in §5 is approved. On 2026-12-14 the owner approved the design mock `mocks/live-followup.html` "as is": ink numeral, grey in-range line, and a basal panel added at the owner's request. The decisions are in ADR 0006. PR A is in progress; PR B and PR C follow.
- The owner first wants to design two things with the impeccable skill (§6):
  1. the basal rate display;
  2. the high and low indicators.
- After that design work, implementation follows as PR A, B and C (§5), one PR at a time.
- Phase 1 is **not closed**. Do not start Phase 2 (glucose reports, export, AGP). AGENTS.md "Current phase" still says Phase 1 is waiting for the owner. Update it when this follow-up starts.

## 2. Read these first

1. `AGENTS.md`: invariants (read-only, privacy, data correctness) and the PR checklist.
2. `SPECIFICATION.md` §2 (Live requirements L01–L03 and the Live layout paragraph), §5 (data model), §6.1 (bands and custom ranges), §6.2 (insulin accounting) and §10.
3. `DESIGN.md` and `PRODUCT.md`: visual language, the Fixed Meaning Rule for low and high colours, and tone.
4. `docs/design/field-guide-implementation.md`:
   - §6 Components: freshness ring, chart, ruled strip, note;
   - §7.1 Live order;
   - §11 implementation notes.
5. `docs/design/impeccable-agent-handoff.md`: how to run the impeccable skill in this repo.
6. `docs/adr/0003-configurable-in-range-and-tight-range.md`: "your range" and "your tight range".
7. `docs/nightscout-api-mapping.md` and `docs/capability-matrix.md`: what is known and unknown about the server data.
8. `docs/phase-1-handover.md` §9: the Phase 1 PR list and its known limits.

## 3. What the owner found (their words, summarised)

| # | Finding | Kind |
|---|---|---|
| 1 | No visual sign that glucose is high or low. Example: the owner's upper limit is 10.0 mmol/L, the current value was 10.3 mmol/L and Live showed nothing. | New requirement |
| 2 | No current basal rate shown. | Gap: L03 "delivered/enacted basal where present" |
| 3 | No boluses on the chart and no bolus history. | Gap: L02 "meal and bolus markers" is **P0 for Phase 1**, not delivered |
| 4 | Loop's target (correction) range is not shown. | New requirement |
| 5 | The active profile, or the lack of one, is not shown. | New requirement |
| 6 | The chart legend and the "No data N min" callouts take too much room. The owner wants a Settings option, "concise mode", that hides both on Live. | New requirement |
| 7 | The toolbar refresh button is redundant, because pull to refresh does the same thing. | Change to field guide §7.1 |

Items 1, 4, 5, 6 and 7 change the spec. Record them in a new ADR (`docs/adr/0006-…`) and update SPECIFICATION.md §2 and field guide §7.1 in the same PR. AGENTS.md requires this for any deviation from the spec.

## 4. Technical facts the next agent needs

### 4.1 Data that is already available

- **`SyncEngine` already syncs all four collections** (`Persistence/Sources/SyncEngine.swift`: entries, devicestatus, treatments, profile).
  - Treatments and profile are stored only as raw JSON (`rawRecord` table, `payload`). No typed table and no decoder exists for them yet.
  - So items 2–5 need **no new endpoint and no change to the allowlist**. They need decoding, mapping and display.
- **Device status:** `DeviceStatusDTO.LoopStatus` in `Packages/NightscoutClient/Sources/DTOs.swift` has:
  - `enactedRate` (U/h), `enactedDuration`, `enactedAt`, `enactedReceived`, `enactedBolusVolume`;
  - `iob`, `cob`, `predictedValues`, `failureReason`.

  `PumpStatus` has `reservoir`, `batteryPercent`, `suspended` and `bolusing`.
- **App side:** `DeviceStatusSummary` in `App/Data/LiveData.swift` has:
  - `tempBasalUnitsPerHour`, which is mapped from `enactedRate`;
  - `iobUnits`, `cobGrams`, `loopCompletedAt`, `reservoirUnits`, `podExpiresAt` and `reportedAt`.
- **Why "Temp basal" usually shows "not reported":** Loop writes `enacted` only in a cycle that sets a new temp basal. Most snapshots have no `enacted`.
  - The current basal needs the newest **Temp Basal treatment** that is still running (start + duration > now).
  - When no temp basal is running, it needs the **scheduled basal** from the active profile.

### 4.2 Loop upload shapes: expected, NOT verified on the owner's site

These shapes come from Loop's Nightscout uploader. They are expected, not confirmed. Write synthetic fixtures for them (`"synthetic": true`). Mark them "to verify on device" in `docs/nightscout-api-mapping.md` and `docs/capability-matrix.md`. The owner confirms them by describing what they see, in words. Never ask for real records, URLs or tokens.

| Need | Expected source | Expected fields |
|---|---|---|
| Bolus | treatments, `eventType` "Correction Bolus" (Loop also uses others; check them) | `insulin` or `amount` (U), `automatic` (bool), `programmed`, `duration`, `syncIdentifier`, `created_at` |
| Carbs | treatments, `eventType` "Carb Correction" or "Meal Bolus" | `carbs` (g), `absorptionTime`, `foodType` |
| Temp basal | treatments, `eventType` "Temp Basal" | `rate` or `absolute` (U/h), `duration` (min), `amount`, `created_at` |
| Suspend / resume | treatments, `eventType` "Suspend Pump" / "Resume Pump" | `created_at` |
| Override | treatments, `eventType` "Temporary Override"; devicestatus `override` | `reason` or name, `correctionRange`, `duration`, `insulinNeedsScaleFactor` |
| Profile and schedules | profile collection | `defaultProfile`, `startDate`, `store[<name>]` with `basal`, `target_low`, `target_high`, `sens`, `carbratio`, `timezone`, `units`; Loop also uploads `loopSettings` (override presets, the active schedule override) |
| Profile switch | treatments, `eventType` "Profile Switch" | `profile`, `duration` (may not be used by Loop) |

### 4.3 Rules that limit what these screens may say

- **Not an alarm app.** The high and low indicators are display only:
  - no sound, no haptics, no notifications, no badge counts, no background checks;
  - do not use the word "alarm" for them, except to say they are not one;
  - existing copy says "Display only, not an alarm" (`App/LiveView.swift`, `FreshnessLabel`). Keep that meaning.
- **Colour never carries meaning alone.** Use an icon, words and position with the `low` or `high` colour. The low and high tokens are fixed in every palette: `GlucoseMeaningTokens` in `Packages/DesignSystem/Sources/Palettes.swift`, and `theme.low`, `theme.lowWash`, `theme.high` and `theme.highWash` in `App/Theme/Theme.swift`.
- **Three different ranges.** Never mix them up, and label each one where it shows:
  - **standard bands**: 3.9 / 10.0 / 13.9 mmol/L, fixed, used in Reports;
  - **your range** and **your tight range**: set in Settings (ADR 0003);
  - **Loop target** (correction range): from the profile or an override.

  Proposed default for item 1: compare against **your range**. The owner set their upper limit to 10.0.
- **Insulin wording (spec §6.2).**
  - A bolus record is "uploaded by Loop", not "delivered".
  - An enacted temp basal is "set by Loop", not "delivered".
  - A scheduled basal is "scheduled".
  - Never add up insulin on Live; totals are Phase 3.
- **Missing data is never zero.** No known basal shows "—" with "not reported". Never 0.00 U/h.
- **Stale data.** When the glucose reading is older than the stale threshold, do not show a high or low status for it, in the same way the trend words are already hidden.
- **No dose advice.** No suggested correction and no "you should…" text.
- **Accessibility.**
  - VoiceOver hears the range status in the header's spoken label and the basal state in the strip.
  - With concise mode on, the chart's accessibility summary still reports the gaps.
  - The layout must fit the first viewport and work at the largest text size (field guide §10).

### 4.4 Code locations for Live

`App/LiveView.swift`:
- `CurrentGlucoseHeader`: numeral, freshness ring, trend line;
- `FreshnessLabel`: the status line;
- `LiveNotes`: the offline, failed and stale notes;
- `GlucoseChart`: shading, gap leaders ("No data N min", about line 587), and `ChartLegend` (about line 594);
- the toolbar `refreshButton` (about line 46) and `.refreshable` (about line 30);
- `loopCells` and `pumpCells`: the strips, with `unavailable` and `notReported` cells.

Other files:
- Settings: `App/Settings/SettingsView.swift` (Display group), `App/Settings/RangeSettings.swift`, and the `SettingsKey` entries in `App/Theme/Theme.swift`.
- Data: `App/Data/NightscoutStore.swift` (`reload()` maps the cache to Live), `App/Data/LiveData.swift` and `App/DemoStore.swift`. Demo mode must show the new elements with synthetic values.
- UI tests: `UITests/DemoScreenshotTests.swift` uses `refreshButton`, `currentGlucose`, `freshness`, `glucoseChart` and others (field guide §2 lists the identifiers to keep).

## 5. Proposed implementation plan (owner approval pending)

**Now (Phase 1 follow-up), one PR at a time:**

- **PR A: Live display (UI only)**
  1. **Range status in the header**, from the design work in §6. For example "Above your range (10.0)" with an up icon in the `high` colour. In range: quiet or nothing (a design decision). Hidden when stale. Part of the spoken header.
  2. **Concise chart** setting (Settings → Display, off by default). On: hide `ChartLegend` and the "No data" leaders. The gap hatching stays.
  3. **Remove the toolbar refresh button.** Keep pull to refresh. Add a VoiceOver "Refresh" action. Update the UI tests and field guide §7.1.
  4. ADR 0006, spec §2 update, CHANGELOG.
- **PR B: treatment markers (completes L02)**
  - Decode bolus and carb treatments from the raw cache.
  - Bolus and carb markers in the chart's marker lane, which you can tap to inspect.
  - A list of boluses in the last 24 h: time, amount, automatic / manual / unknown, "uploaded by Loop". No totals.
- **PR C: basal, Loop target, profile**
  - **Basal cell**: running temp basal (rate, end time, "set by Loop"); otherwise the scheduled rate ("scheduled"); otherwise "not reported". Suspended pump state if reported.
  - **Loop target**: the correction range from the profile schedule, or the active override's range and name.
  - **Active profile**: name and start time, or "No active profile found".

**Later:**
- Phase 3 (Insulin tab): bolus history beyond 24 h, daily totals, basal and bolus breakdown, reconciliation.
- Phase 4: profile and settings-change history and comparison.
- Phase 2 is unchanged.

## 6. Design brief for the impeccable work (do this first)

Target surface: the Live screen (`App/LiveView.swift`; mocks in `mocks/` and `.impeccable/mocks/`). Constraints: everything in §4.3.

**A. High and low indicators**
- States to design:
  - very low (<3.0) and low (below your range);
  - in range;
  - high (above your range) and very high (>13.9);
  - each of them combined with stale and with offline.
- Decide:
  - where the status sits (on the numeral, the trend line, or the status line);
  - whether the numeral itself takes the `low` or `high` colour or a wash;
  - what "in range" looks like, which may be nothing;
  - how the status relates to the freshness ring and to the "Display only, not an alarm" line.
- It must read as information, not as an alarm. No pulsing or flashing.

**B. Basal rate display**
- States to design:
  - temp basal running (higher or lower than scheduled, and zero temp);
  - scheduled only;
  - suspended;
  - unknown.
- Decide where it sits:
  - in the existing pump strip (Temp basal, Reservoir, Pod);
  - or as its own row;
  - or as a basal band under the chart, aligned in time. The spec says insulin needs its own axis and must never share the glucose scale.
- Decide how "set by Loop" and "scheduled" are shown so they cannot be read as "delivered".

**C. Also cover, because they share the same space:**
- Loop target and active profile placement;
- bolus and carb markers in the marker lane;
- the concise-mode chart.

Deliverables: updated mocks for Live (light and dark, largest text size). Record the design decisions in the field guide (§6, §7.1). The implementation PRs then follow §5.

## 7. Working rules that still apply

- **Platform.** The owner works on Windows with no Swift, Python or Mac. CI (`core-test` and `ios-ci`) is the only way to verify. Do not claim something works without a green run.
- **Screenshots.** `ios-ci` uploads a `screenshots` artifact. `manifest.json` maps each test's name to its file. Inspect it after UI changes.
- **Line endings.** The working copy uses CRLF. Preserve it when you edit with scripts.
- **Process.** One PR at a time. The owner merges it, then the next branch starts from `main`. Each PR has tests, a CHANGELOG entry, updated docs and a "Limitations and next steps" section.
- **Auto-fix.** The owner turns on Auto-fix per PR.
- **Secrets.**
  - Never ask the owner for a real record, site address or token.
  - If a screenshot shows tokens, tell the owner, and do not repeat the values.
  - The owner was advised to rotate the Nightscout API secret after Admin Tools tokens appeared in chat. This is the owner's task and has no code impact.
