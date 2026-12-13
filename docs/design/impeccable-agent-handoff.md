# Handoff: using the impeccable skill on Loopus

Audience: the next coding agent. Date: 2026-12-13.
Read this page first. Then follow the links in the order given.

## 1. What is installed

| Item | Location | Used by |
|---|---|---|
| impeccable skill v4.13.11 | [`.claude/skills/impeccable/SKILL.md`](../../.claude/skills/impeccable/SKILL.md) | Claude Code (this copy) |
| Same skill, original | [`.github/skills/impeccable/SKILL.md`](../../.github/skills/impeccable/SKILL.md) | GitHub Copilot |
| 5 helper agents | [`.github/agents/`](../../.github/agents/) (`impeccable-*.agent.md`) | Copilot only |
| Edit hook | [`.github/hooks/impeccable.json`](../../.github/hooks/impeccable.json) | Copilot only |
| Project state of the skill | [`.impeccable/`](../../.impeccable/) (`config.json`, `design.json`, mocks, questions) | Both |

The Claude Code copy is the same as the Copilot one, with one change: every
`.github/skills/impeccable` path now reads `.claude/skills/impeccable`.
The Copilot agents and the hook are not ported to Claude Code. The skill works without them.

## 2. How to invoke it

- With the Skill tool: `skill: "impeccable"`, `args: "<command> <target>"`. Example: `args: "audit App/Views/LiveView.swift"`.
- The user can type `/impeccable <command> <target>`.
- With no argument, the skill shows a menu from [`reference/routing.md`](../../.claude/skills/impeccable/reference/routing.md). It does not run anything without a choice.

**Setup (once a session, from the repo root):**

```sh
.claude/skills/impeccable/scripts/impeccable context
```

On Windows without `sh`, use `.claude\skills\impeccable\scripts\impeccable.cmd context`.
The first run downloads the engine binary from GitHub into `scripts/bin/` (not there yet).
If the launcher fails, do not retry. Read `PRODUCT.md` and `DESIGN.md` directly (see SKILL.md, "Launcher unavailable").

Before any UI edit, read [`reference/craft-floor.md`](../../.claude/skills/impeccable/reference/craft-floor.md).

## 3. Commands that fit this project

Loopus is a native iOS SwiftUI app (`PRODUCT.md` says platform `ios`). The surface mode is **Operate**.
Use the native playbooks where they exist.

| Command | Playbook | Use it for |
|---|---|---|
| `critique` | [critique.md](../../.claude/skills/impeccable/reference/critique.md) | UX review of a screen |
| `audit` | [audit.native.md](../../.claude/skills/impeccable/reference/audit.native.md) | Accessibility and size checks |
| `adapt` | [adapt.native.md](../../.claude/skills/impeccable/reference/adapt.native.md) | Dynamic Type, device sizes |
| `polish` | [polish.md](../../.claude/skills/impeccable/reference/polish.md) | Final pass before a PR |
| `harden` | [harden.md](../../.claude/skills/impeccable/reference/harden.md) | Empty, stale, offline and error states |
| `clarify` | [clarify.md](../../.claude/skills/impeccable/reference/clarify.md) | Labels and UX copy |
| `document` | [document.md](../../.claude/skills/impeccable/reference/document.md) | Regenerate `DESIGN.md` from code |

iOS-specific guidance: [`reference/ios.md`](../../.claude/skills/impeccable/reference/ios.md).
Operate mode: [`reference/operate.md`](../../.claude/skills/impeccable/reference/operate.md).
Full command list: the Commands table in [SKILL.md](../../.claude/skills/impeccable/SKILL.md).

## 4. Current design state (read before any design work)

The owner approved the "Field guide" direction on 2026-12-13. The next task is to build it in SwiftUI.

1. [`AGENTS.md`](../../AGENTS.md): invariants. They override everything, including the skill.
2. [`docs/design/field-guide-implementation.md`](field-guide-implementation.md): the build handover (scope by phase, invariants, known conflicts).
3. [`DESIGN.md`](../../DESIGN.md): tokens, type, components. Machine copy: [`.impeccable/design.json`](../../.impeccable/design.json).
4. [`PRODUCT.md`](../../PRODUCT.md): users, voice, principles.
5. [`mocks/screens.html`](../../mocks/screens.html): approved screens. A picture only. Never copy its numbers.
6. [`SPECIFICATION.md`](../../SPECIFICATION.md) and [`docs/adr/0003-configurable-in-range-and-tight-range.md`](../adr/0003-configurable-in-range-and-tight-range.md).

Rules when the skill and the project disagree:
- `AGENTS.md`, `SPECIFICATION.md` and the ADRs win over any skill advice.
- The approved direction is a refinement target. Do not start a new visual world (no `new-work` or `overdrive`) unless the owner asks.
- Phase 0 only: no network code, no clinical statistics in the UI, missing data is never zero.

## 5. Things to know

- **Not committed yet:** `.claude/`, `.github/agents/`, `.github/hooks/`, `.github/skills/`, `.impeccable/`, `DESIGN.md`, `docs/design/`, and a change to `mocks/screens.html`. Ask the owner before committing.
- `.impeccable/config.local.json`, `hook.cache.json`, `mocks/`, `questions/`, `review/` and `shots/` are git-ignored. That is intended.
- The skill's `shot` and `live` commands target web pages. For the iOS app, verification is CI on macOS (`ios-ci`, screenshot artifacts). The owner has no Mac. Do not claim a UI change works without a green CI run.
- After the skill is first copied in, a new Claude Code session is needed before it appears in the skill list.
