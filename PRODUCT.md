# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

- **Primary:** a parent who monitors a teenager using DIY Loop with a Dexcom G7 CGM and an Omnipod 5 pod. The data source is the family's own Nightscout Pro site.
- **Secondary:** another caregiver in the family, and the teenager.
- Not built for clinic teams or for sharing outside the family. Exports are a local, user-started action (SPECIFICATION.md §5).

Jobs:
1. **Glance:** many quick checks a day, including at night. What is the glucose now, how old is the reading, which way is it going, and is Loop running?
2. **Weekly review:** a regular sit-down with Reports, Insulin and Analysis to understand patterns, with coverage and uncertainty visible.

## Product Purpose

Loopus is a fast, readable live view and trustworthy historical reports for Nightscout data from a DIY Loop setup. It exists because existing views do not make provenance, completeness and uncertainty visible, and do not give Glooko-style insulin and time-of-day analysis for this setup.

Success: the parent trusts what they see. Every number shows where it comes from and how complete it is, and missing data is never shown as a value.

## Positioning

- **Read-only by design.** Loopus only reads from an allowlist of Nightscout GET endpoints. It never sends commands to Loop, changes pump settings, creates treatments or recommends doses.
- **Honest about evidence.** It keeps confirmed delivered, reconstructed estimate, unknown and recommended-only insulin separate, and it shows coverage beside every metric.
- **Local and private.** Analytics run on the phone. No accounts, servers, subscriptions, telemetry or AI services.

## Operating Context

- iPhone, iOS 17 or later, single site and single patient. Light and dark mode.
- Glances happen at any hour, often one-handed and at night in the dark. Weekly reviews are seated and unhurried.
- Used next to the primary safety tools: the Dexcom app, the Loop app and the Omnipod. Loopus is not an alarm app and does not monitor in the background; iOS may let it refresh occasionally so it opens with newer data (ADR 0013). Freshness thresholds are display only.
- The developer works on Windows without a Mac. GitHub Actions and TestFlight are the only build and verification path.

## Capabilities and Constraints

- Five tabs: **Live, Reports, Insulin, Analysis, Settings** (SPECIFICATION.md §2 for the full requirement list and priorities).
- mmol/L by default, mg/dL as an option. Glucose is stored in mg/dL and converted with 18.018 at display.
- Standard time-in-range bands are fixed (very low <3.0, low 3.0–3.9, in range 3.9–10.0, high 10.0–13.9, very high >13.9 mmol/L). Separately configurable "your in range" and "your tight range" shade the charts and have their own metrics (ADR 0003).
- Missing data is never zero. Unavailable metrics show as unavailable. Negative IOB is valid and is not negative delivery.
- Empty, partial, stale, error and offline states must be explicit.
- Demo mode with synthetic data must work without a login.
- Terminology: "your in range", "your tight range", "coverage", "reconstructed", "confirmed delivered", "Loop forecast" (never presented as a measurement).
- Delivered in phases (SPECIFICATION.md §9). The current phase is in AGENTS.md.

## Brand Commitments

- Name: **Loopus**.
- App icon: the owner's wolf artwork (`docs/brand/loopus-source.png`), used as provided.
- Voice: plain, factual and calm. Safety and limitation statements are written out in full (for example "This is not an alarm").

## Evidence on Hand

- All data in the repository, mocks, screenshots and CI is synthetic and labelled as such.
- No real patient data, Nightscout URLs, tokens or exports may be used in design work, prompts or the repository.
- No testimonials, clinical validation or accuracy claims exist. Do not invent them.
- Wireframes of all screens: `mocks/screens.html`.

## Product Principles

1. **Trust before polish.** Every value shows its source, age and coverage. When the app is unsure, it says so.
2. **Read-only, descriptive, never prescriptive.** No doses, timing or therapy settings, and nothing that reads like an instruction.
3. **The glance must be instant.** Current glucose, its age, trend and Loop state come first and can be read at a look, at night.
4. **Missing is not zero.** Gaps, partial days and unknowns stay visible as what they are.
5. **Non-judgemental (inferred from the teenage audience).** Out-of-range time is described, not scolded. No wording or treatment that blames the person.

## Accessibility & Inclusion

- Dynamic Type up to the largest accessibility sizes, VoiceOver labels and accessible chart summaries, light and dark mode.
- Never rely on colour alone: bands, freshness and evidence levels also use text, icons or patterns.
- Touch targets of at least 44 × 44 pt.
