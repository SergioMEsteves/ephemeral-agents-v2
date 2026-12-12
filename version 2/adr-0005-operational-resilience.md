# ADR-0005 — Operational Resilience: Self-Healing Estates

**Status:** ACCEPTED (owner, 2026-12-03) — build authorized VM-free; reboot-drill gates wait for estate access.
**Date:** 2026-12-03
**Origin:** Owner directive. The agent system is a candidate for company
deployments running MANY project pairs across one or more servers. The
question: what happens on a VM crash or host reboot, per pair, when N pairs
share an estate — and can the system heal itself instead of waiting for a
human to remember a runbook? The V2 record answers the data-loss half
(durable queues, ephemeral executors, independent reaper — proven M2/M5);
the *bring-up* half has failed three times in production use (2026-11-11
hindsight-pg orphaned ~38 h; 2026-11-12 temporal stack orphaned by
`restart: no`; 2026-12-03 the broker missing from the restart path + the
temporal/postgres cold-start race). Every fix was procedural. This ADR makes
them mechanical.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-self-heal-boot** | Every estate VM runs a boot-time bring-up unit (`ea-stack.service`, systemd oneshot) that executes the role script's converged bring-up after the container engine is ready. The restart scripts are ALREADY idempotent and dependency-ordered (proven 2026-12-03) — they become the boot hook. A reboot is a non-event by default. | Deletes the entire "down until a human notices" class (the Nov 11/12/Dec 3 incidents). The runbook becomes the fallback, not the primary path. |
| **D-healthchecks** | Every long-running service in every compose carries a healthcheck, and `restart: unless-stopped` stays mandatory. A crashed service is restarted by the engine itself; the boot unit covers ordering, the healthcheck covers steady-state. | Engine-level self-healing needs no human and no agent in the loop. |
| **D-watchdog** | A per-VM watchdog (`ea-watchdog`, cron every 5 min) runs the component's smoke assertions (the comm-check shape); on failure it re-runs the bring-up once (self-heal), and if still failing, records a failure marker and reports to the dashboard/CoS surface. Silent self-heal is logged; persistent failure escalates. | Catches the classes boot units can't (mid-run crashes, dependency drift) and converts silent degradation into a visible signal. |
| **D-pair-crash-domain** | Per-pair isolation of operational blast radius: boot units, watchdogs, resource caps, and compose namespaces are PER PAIR (`ea-<project>-*`, D6-REV). One pair's Xb crash is invisible to other pairs. Per-pair resource caps (pids-limit already shipped; add memory/CPU limits per compose project) prevent noisy-neighbor starvation. | Companies run many pairs; capacity isolation is a deployment requirement, not an optimization. **Amended (2026-12-12, ADR-0009/0011):** under the domain model the blast-radius rule reads per-domain on the CoS side and per-project on the shared pool; N-DOMAIN-REBOOT replaces N-PAIR-REBOOT as the standing gate case. |
| **D-spine-degradation** | Shared-spine failure means DEGRADED, not DEAD. Recorded policy: registry down → no NEW executor spawns (images unpullable), in-flight work completes; vault down → no NEW credential minting, running work completes (staged derived envs keep containers booting until restart); hindsight down → executors hydrate without memory (warned boot), reports still flow; the CoS works offline-tolerant per ADR-0001 and queues tracker sync. | A shared service must never be a single point of total outage; the failure semantics must be predictable for operators. |
| **D-reboot-gates** | The TP battery gains two standing gate cases: (a) REBOOT-DRILL — full pair reboot, assert self-healing brings the stack green with zero manual commands (broker included — the 2026-12-03 defect this catches); (b) N-PAIR-REBOOT — two pairs on one estate rebooted together, assert per-pair isolation and no cross-pair interference. | Today's broker gap would have been caught by (a) years-of-operation earlier. Gates are how this ADR stays true. |
| **D-diagnostic-tiers** (addendum, owner 2026-12-03) | Diagnostics are tiered to respect the desktop's access restrictions (stateless, holds no estate secrets): **Tier A — reachability (desktop-local, zero-credential):** the user's own Hermes runs network-only probes (ping/ARP, TCP to gateway :8083 + CoS :8084, /healthz) from the workstation — answers "which link is broken" and works PRECISELY when VM-Xa is down. **Tier B — full diagnostic (CoS-side skill):** `ea-diagnostics.sh` driven by the CoS skill sweeps every role (services + healthchecks, restart counts, watchdog markers, queue depths/workflows, substrate: disk/mem/engine/journal/clock, per-VM connectivity) and returns a severity-ranked report into the conversation. **Tier C — per-VM self-report:** `ea-diagnostics.sh --self-report` runs on any reachable VM (Xb, spine) when Xa is down — operator-authorized ssh, READ-ONLY, no writes, no secrets in output. Diagnostics never mutate; remediation stays in the watchdog/runbook lane, with the report naming the runbook section that applies. | Xa-down is its own failure class: work is safe (durable queue), in-flight completes, no new work starts (desk-never-door holds), spine + other pairs untouched, Xa self-heals on reboot. The desktop must be able to ANSWER "what's wrong" without violating the credential boundary — hence zero-credential Tier A and on-VM self-reports for the rest. |
| **D-clock-sync** (addendum, owner 2026-12-03) | Estate time synchronization is a declared install prerequisite, not an ambient assumption: TTL/reaper math, token expiry, TLS handshakes, and Temporal timeouts all assume synchronized clocks. The m0 chassis stage hard-fails if chronyd is not running, waits up to 30s for NTP convergence (WARN-only if the estate's network cannot reach time sources — an air-gapped estate records its own time source), and `ea-diagnostics` re-asserts `NTPSynchronized` on every sweep (FAIL/DEGRADED substrate row). | The clock-skew edge case (nothing addressed estate time) closes the same way ledger 23 closed egress: a property only holds where it is installed AND asserted. The existing chrony install gained the missing assertion half. |

## 2. Deliverables

```
deploy-v2/resilience/
  install-selfheal.sh        # stages boot units + watchdog onto a VM (per role)
  units/ea-stack.service.tpl # boot bring-up unit (role-parameterized)
  units/ea-watchdog.service + .timer
  ea-watchdog.sh             # smoke probe → one self-heal attempt → escalate
deploy-v2/RUNBOOK-V2-INCIDENT.md   # triage table: VM role → symptom → command → verify
```

Compose amendments (healthchecks, restart policies, per-pair caps) land in
`shared/*/compose.yaml` and `project/{xa,xb}/compose.yaml`. Book revisions:
ch14 §14.8 (reboot = non-event; the drill), ch16 (N-pair estates); user
manual ch7 (plain-language degradation statement).

## 3. Build plan

| Phase | Work | Gate |
| :-- | :-- | :-- |
| **R1** | Resilience scripts + units + watchdog + compose amendments (all VM-free) | bash -n, --check-only, unit lint |
| **R2** | RUNBOOK-V2-INCIDENT + book ch14/ch16 + manual ch7 revisions | owner review |
| **R3** | Live install of boot units + watchdog on the estate; REBOOT-DRILL per VM | TP-R3: zero-touch reboot green |
| **R4** | N-PAIR-REBOOT drill (two pairs, one estate) | TP-R4: isolation asserted |

R3/R4 are router-gated (estate access). R1–R2 build now.

## 4. Consequences

- The operator's mental model changes: after a reboot you CHECK, you don't
  REBUILD. The runbook exists for when the watchdog says self-heal failed.
- Watchdog self-heal is deliberately bounded (one attempt per cycle) — a
  crash loop escalates instead of hammering.
- The healthcheck/cap amendments touch composes the TP batteries exercise;
  the R3 reboot drill re-validates them on the live estate before any
  clean 5-VM deployment (ADR-0004 P5) — the two waves converge there.
