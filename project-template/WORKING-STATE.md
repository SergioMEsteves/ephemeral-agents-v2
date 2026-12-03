# WORKING-STATE.md — <project-name> session bootstrap

> **Read this first in every new session.** This file is the living
> continuity record: current state, decisions, open questions, next
> actions. Update it in the same turn a decision is made or a step
> completes. Context lives HERE (cheap, read once) — not in the
> conversation (expensive, resent every turn).

*Last updated: <YYYY-MM-DD> — <one-line current status>*

*Prior: <YYYY-MM-DD> — <one line of the immediately preceding state>*

## Current position

- **Where we are:** <the single most current statement of state>
- **Open questions:** <numbered, each owned>
- **Next actions:** <ordered, each small enough to finish in one session>

## Working protocol summary

- Work packages are decomposed by the Chief-of-Staff FROM
  `requirements/behavioral/`; each carries a behavioral-spec reference
  and a `repo_target` from `project.yaml`.
- All durable content lands in THIS repo (single source of truth); the
  desktop is stateless and holds nothing as a source.
- Decisions are appended to `decision-log.md`; issues to
  `ISSUE-LEDGER.md`; verification evidence to `verification/`.
- Verification depth: <full suite once at onboarding; comm-check +
  gate after (ADR-0007 D-onboard) — adjust per project>.
