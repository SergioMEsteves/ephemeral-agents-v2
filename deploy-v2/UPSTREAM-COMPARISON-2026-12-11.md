# Estate `ditb-v1` vs upstream `arvisdev/ephemeral-agent-org` — comparison (2026-12-11)

Purpose: answer "reinstall from upstream or keep the estate?" with evidence.

## 1. Baseline facts

| | |
|---|---|
| Estate branch | `ea-ditb-v1` @ `0b6311b` (fork), built on upstream `42c0158` (2026-12-01) |
| Upstream now | `origin/main` @ `0c4d932` (2026-12-03); repo renamed `ephemeral-agents-v2` → `ephemeral-agent-org` |
| History | Upstream rewrote history on 12-03 (de-identification + attribution filter-repo). Our base `42c0158` = upstream `59cd7d2` (same commit, 14 files differ only by de-identified IPs/paths) |
| Upstream commits after our base | **33** (most are docs/book/manual) |
| Upstream changes to `services/` and `schemas/` after our base | **none** (0 lines) |
| Our diff vs base (excl. evidence) | 66 files, +2,963 / −107 — 40 register entries (`ESTATE-DEVIATIONS.md`) |
| Roster | ADO `agent-roster` = GitHub mirror = upstream `f9ec562` (2026-11-07), 22 agents. Upstream roster now `1760523` (2026-12-08), 94 agents, 14 commits ahead |

The pipeline topology is identical to upstream: CoS (Hermes, vm-xa) → gateway :8083 → manager →
`ea-tasks` (RabbitMQ, x-max-priority 3) → topic-bridge → Temporal → lifecycle/worker → ephemeral
executors (hermes-ephemeral, claude-coder) → reports; Hindsight on the memory VM; registry on its own VM.
No service was replaced, re-architected or renamed.

## 2. Why we deviated (40 entries, grouped)

| Group | IDs | Nature | Would a fresh upstream install avoid it? |
|---|---|---|---|
| Estate-forced config | D-06 podman on xb (upstream's own live estate does the same), D-18 personal account, D-19/D-30 Abacus not OpenRouter, D-25/D-26 private roster + demo repo, D-35 ADO not GitHub | Company/agreement constraints | **No** — upstream scripts hardcode GitHub + OpenRouter; we would redo every one |
| Upstream bugs hit on a fresh estate | D-01..D-05 (gitignore drops assets, RabbitMQ root-cookie crash, floating tag, mgmt race), D-10 `/var/ea` on podman, D-11 drain order, D-15 coder never `cd`s into clone (empty pushes), D-16 executor stderr lost, D-17 no agent timeout, D-28 failed tasks never reported, D-29 CVE rebuild, D-31 proxy crash on OpenAI-style calls | Real defects | **No** — none are fixed upstream (checked on `0c4d932`). The new upstream `project/xb/compose.yaml` still has the root-cookie healthcheck (D-02/D-05 class) |
| Missing component | D-39: upstream hermes executor never launches an agent ("the real runtime launch is the owner's Hermes packaging") | Upstream gap | **No** — a fresh install gives a hermes executor that does nothing and reports `success` |
| Additive features | D-12 per-spawn read tokens, D-13 proxy upstream config, D-38 CoS SOUL/skills, D-40 gateway priority + executor + concurrency cap | Behaviour the design promised but the code dropped | Upstream has the schema fields but the gateway drops them |
| Security | D-37 CoS egress containment after the incident | Incident response | Upstream CoS has no egress restriction |
| Ops scripts | D-07/D-08/D-09 (S1/S2/S3 had no scripts upstream), D-22, D-24 | Gaps in runbook | Upstream since added `shared/registry/install.sh` (unvalidated live) |
| Accepted gaps | D-20 G3, D-21 no embeddings, D-23 small items, D-27 | Owner decisions | n/a |

None of these is a refactor for its own sake. Each has a mechanism, a commit and evidence.

## 3. What upstream added that we do NOT have (the real "missed" list)

| # | Upstream item | Live-proven upstream? | Impact on us | Effort |
|---|---|---|---|---|
| 1 | **Roster v2**: 22 → 94 agents (bus-org 5 pillars, ea-org 11 pillars, new legal-org 14, observability), "Gold Standard" rewrite of every definition, roster-wide "human review required" rule, eph-* roles re-pointed to pillar leads, role strings changed (`backend engineer` → `eph-backend-engineer`), CoS persona (`bus-org/chief-of-staff`) rewritten | Content, n/a | Our CoS and executors run Nov-7 personas. All 22 refs we use still exist with the same folder, so dispatch-by-ref is unaffected | Low: push upstream history to ADO `agent-roster`, re-clone CoS roster, re-run one gateway task |
| 2 | **ADR-0004 deployment layer**: `shared/{infisical,hindsight,registry}`, `project/{xa,xb}` pair scripts, `deploy.sh`, `comm-check.sh`, `teardown-project.sh`; Infisical vault as secret source; 5 VMs; m0–m5 demoted to "gate/evidence harnesses" | **No** — "built VM-free", P1–P6 "router-gated" (WORKING-STATE 27th/38th update) | This is what Ron likely means by "very different". It is a new *deployment method* for the same services, not a new runtime | High; and the scripts are GitHub/OpenRouter-only and never run live |
| 3 | **ADR-0005 resilience**: `restart: unless-stopped` on m0 rabbitmq/temporal/postgres, lifecycle healthcheck, watchdog + boot units, incident runbook | Partly (diagnostics live-validated; reboot drills R3/R4 not run) | **Real gap**: on vm-xb our m0 containers have restart policy `no` (checked live). A reboot leaves the broker down — upstream's own 12-03 outage | Low: 3 compose lines + recreate; watchdog optional |
| 4 | ADR-0006 image lifecycle (`images/ea-img-check.sh` 24h cron, `refresh.sh`) | Cron live upstream | We do this by hand (`m5-d29-rebuild.sh`) | Medium |
| 5 | ADR-0007 project onboarding: `project-template/`, `init-project.sh`, `onboard-project.sh`, CLEAN-SLATE gate, `requirements_standard` | No (O4 router-gated) | Needed before onboarding a real company project to the CoS | Medium; GitHub-assuming |
| 6 | Diagnostics: `resilience/ea-diagnostics.sh`, `ea-reachcheck.sh`, `skills/ea-diagnostics` | Yes (read-only) | Useful, independent | Low |
| 7 | D-clock-sync (m0 asserts NTP) | Yes | Our VMs already synced (checked xb) | None |
| 8 | E2 roster-drift: structured `roster_pull_failed` / `stale_ref` failure report with token redaction in the hermes entrypoint | Repo-side | Our entrypoint diverged (D-39); merge by hand | Low |
| 9 | CoS `AGENTS.md` rule 12 (recover from durable state, never auto-resubmit) | Repo-side | Add to our SOUL assembly | Trivial |
| 10 | Catalog contract doc, `roster_ref` pin, contract-suite catalog checks | Repo-side | Contract suite defaults to the GitHub roster URL; needs `EA_ROSTER_INDEX` for ADO | Low |

## 4. Things we skipped from the base itself (not upstream drift)

| Item | Status on our estate |
|---|---|
| H1 executor egress allow-list (ADR-0003 A+ rung) | **Not installed** on vm-xb: no `ea-egress-firewall` unit, no `/usr/local/etc/ea-egress.env`, `DOCKER-USER` empty, lifecycle has no `EA_SPAWN_NETWORK=pasta:…`. Executors with write tokens have open LAN egress — the same exposure class as D-37 |
| TP-V2-M1 gate (`m1-cos/install.sh --gate`: assertions 1–13, contract suite, judgment corpus, one full e2e) | No evidence it was ever run; S7 stopped at "Desktop connects + cos-eval 8/8" |
| D12 kanban board / submit ledger | Not verified |

## 5. Verdict

A clean reinstall from upstream would **not** produce a cleaner system. It would:
- re-hit every upstream bug in §2 (none fixed upstream), including the executor that does no work;
- require redoing every estate-forced change (ADO, Abacus, podman, private repos), because upstream is hardwired to GitHub + OpenRouter;
- if done via the new ADR-0004 scripts, make our estate the **first live run** of scripts upstream has never executed on a VM.

The estate is not a frankenstein: same topology, same services, deviations are small and documented.
The honest gaps are §3 items 1, 3, 5 and §4 — all addable in place.

Recommended in-place catch-up (in order):
1. Roster v2 → ADO (`agent-roster`), CoS roster re-clone, one gateway task per executor.
2. Rebase `ea-ditb-v1` onto upstream `main` (`git rebase --onto origin/main 42c0158`), keeping our fixes; take ADR-0005 compose restart policies + lifecycle healthcheck, E2 entrypoint failure report, CoS rule 12.
3. Install the H1 egress firewall on vm-xb (podman/pasta path) and re-run TP-H1b checks.
4. Run TP-V2-M1 (`m1-cos --gate`, contract suite with `EA_ROSTER_INDEX`, judgment corpus).
5. ADR-0004 (vault + pair scripts) as a separate, later decision — only once upstream has run it live, or as a planned migration with our fixes ported.
