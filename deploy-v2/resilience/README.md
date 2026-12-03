# deploy-v2/resilience — self-healing estates (ADR-0005)

R1 deliverable tree (ADR-0005 §2, D-self-heal-boot + D-watchdog). VM-free:
nothing here sshes anywhere or touches the live estate — the role install
scripts (`deploy-v2/project/{xa,xb}/install.sh`, `deploy-v2/shared/*/install.sh`)
call `install-selfheal.sh` ON the target VM at deploy time; R3/R4 drills are
router-gated live runs of the procedures at the bottom.

```
resilience/
  install-selfheal.sh        stage boot unit + watchdog onto ONE VM (per role)
  ea-watchdog.sh             smoke probe → one self-heal attempt → escalate
  ea-bringup.sh              resolve /etc/ea-selfheal/<role>.env → run bring-up
  units/ea-stack.service.tpl boot bring-up unit (placeholders: __EA_ROLE__,
                             __EA_STACK_HOME__, __EA_AFTER__ engine target,
                             __EA_CONF__ staged config)
  units/ea-watchdog.service  watchdog cycle unit (oneshot, timer-triggered)
  units/ea-watchdog.timer    5-minute cadence (OnBootSec=10min)
```

## What installs where (per role VM)

| Artifact | Path on the VM | Staged by |
|---|---|---|
| Boot bring-up unit | `/etc/systemd/system/ea-stack.service` (oneshot, `RemainAfterExit=yes`, `After=docker.service` or `podman.socket` per ENGINE) | `install-selfheal.sh` |
| Watchdog cycle unit | `/etc/systemd/system/ea-watchdog.service` | `install-selfheal.sh` |
| Watchdog cadence | `/etc/systemd/system/ea-watchdog.timer` (every 5 min, first run 10 min after boot) | `install-selfheal.sh` |
| Role config | `/etc/ea-selfheal/<role>.env` (0600: `EA_ROLE`, `EA_STACK_HOME`, `EA_BRINGUP_CMD`, `ENGINE`, probe ports) | `install-selfheal.sh` |
| Scripts | `/opt/ea/deploy-v2/resilience/{ea-watchdog.sh,ea-bringup.sh}` | `install-selfheal.sh` |
| Degraded marker | `/var/lib/ea-watchdog/degraded-<role>` | `ea-watchdog.sh` |
| Cron fallback (no systemd only) | `/etc/cron.d/ea-watchdog` | `install-selfheal.sh` |

**Enable happens at role-script install time**, deliberately: after
`install-selfheal.sh` exits 0, the role install.sh runs

```
systemctl enable ea-stack.service
systemctl enable --now ea-watchdog.timer
```

A template that enabled itself would turn a probe-only run into a silent
state change (ADR-0004 --check-only discipline).

### Bring-up command contract

`EA_BRINGUP_CMD` is the role's **LOCAL** (runs on that VM, no ssh) converged
bring-up — the dependency-ordered, idempotent compose-up path the role scripts
already own:

| Role | Bring-up (set by the role install script into `EA_BRINGUP_CMD`) |
|---|---|
| `xb` | the restart-stack sequence, local form: broker (m0/rabbitmq) → temporal+pg (m0/temporal) → m2 worker/lifecycle → m1 bridge → dashboards/proxy, engine-aware (podman = login shell as poc, `cd` inside the login shell — ledger L-rule). Deploy script exports e.g. `EA_BRINGUP_CMD='bash /opt/ea/deploy-v2/restart-stack.sh --local'` or its on-VM equivalent |
| `xa` | `project/xa` compose-up path (gateway + manager + CoS, `--no-deps` ordering preserved) |
| `hindsight` | `cd /opt/ea/deploy-v2/shared/hindsight && docker compose up -d` |
| `registry` | the registry compose-up path from the registry role script |
| `vault` | the Infisical compose-up path from the vault role script |

Keep the variable abstract: the deploy scripts know the exact commands and
staged paths; this tree only wires WHEN they run (boot + watchdog), not WHAT.

### Watchdog probe shapes (comm-check.sh assertions, made local)

| Role | Probes | Self-heal | Persistent failure |
|---|---|---|---|
| `xb` | containers up (broker present) · `ea-tasks` queue with ≥1 consumer · worker registered (`Started Worker` in logs) | bring-up once, re-probe | marker + escalation |
| `xa` | gateway `:8083/healthz` → 200 · CoS container present | same | same |
| `hindsight` | `/healthz` → 200 on :8081 | same | same |
| `registry` | TLS `:5000/v2/` → 200 or 401 | same | same |
| `vault` | TLS endpoint reachable | same | same |

Failure policy (D-watchdog, deliberately bounded): probe fails → **one**
self-heal attempt per cycle → re-probe. Recovery clears the marker and emits a
RECOVERED line. Persistent failure writes
`/var/lib/ea-watchdog/degraded-<role>` and emits
`ea-watchdog[<role>]: DEGRADED — persistent failure after 1 self-heal attempt…`
to stdout **and** `logger -t ea-watchdog-<role>` (journal + syslog) — that line
is the signal the dashboard/CoS surface reads. A crash loop escalates instead
of hammering.

## Degradation policy (D-spine-degradation — DEGRADED, not DEAD)

| Spine component down | Effect | What still works | Operator action |
|---|---|---|---|
| **Registry** | no NEW executor spawns (images unpullable) | in-flight work completes; watchdog attempts one bring-up, then marker + escalation | runbook triage; restart registry; in-flight executors unaffected |
| **Vault** | no NEW credential minting | running work completes — staged derived envs keep containers booting until restart | restart vault; only new spawns/pairs blocked |
| **Hindsight** | executors hydrate WITHOUT memory (warned boot) | reports still flow; no memory writes/recall | restart; ADR-0001 offline-tolerance means no data loss in the CoS |
| **CoS / tracker** | works offline-tolerant per ADR-0001 | pair execution unaffected; tracker sync queues | surfaced by the pair's own watchdog, not the spine |
| **Xb (a pair)** | that pair's tasks stop | other pairs unaffected (per-pair isolation, D-pair-crash-domain) | the xb watchdog self-heals; escalation if persistent |

The watchdog is the conversion of "silent degradation" into a visible signal:
self-heal attempts are logged, persistent failure is a marker file + a clear
escalation line. Nothing requires watching a terminal.

## R3 drill — REBOOT-DRILL (one pair, zero-touch)

1. `ssh vm-xb 'sudo reboot'` (and vm-xa) — no manual commands after this.
2. On recovery: `bash deploy-v2/comm-check.sh --project <name>` from the
   workstation — every assertion must pass with **zero manual commands**.
3. Assert on each VM: `systemctl status ea-stack.service` → inactive (dead)
   with `RemainAfterExit` + no failure; `systemctl list-timers
   ea-watchdog.timer` → armed; `/var/lib/ea-watchdog/` has NO `degraded-*`
   markers; journal shows `ea-watchdog[<role>]: healthy`.
4. The broker must be up (2026-12-03 defect): `docker exec
   ea-m0-rabbitmq-rabbitmq-1 rabbitmqctl list_queues name consumers` shows
   `ea-tasks` with consumers.
5. Gate TP-R3: full stack green, zero manual commands. Any manual fix that was
   needed is a defect against D-self-heal-boot — fix the role script's
   bring-up, not the drill.

## R4 drill — N-PAIR-REBOOT (two pairs, one estate)

1. Deploy two pairs (`--project alpha`, `--project beta`) whose Xb VMs (or
   shared spine VMs) are exercised together.
2. Reboot BOTH pair VMs (and, for the spine-isolation variant, one shared-spine
   VM at a time: registry, then vault, then hindsight).
3. Assert per-pair isolation: each pair's watchdog recovers its own stack;
   container names/compose projects stay `ea-<project>-*`; no cross-pair
   name/port collision; one pair's failure never marks the other's
   `degraded-<role>` marker.
4. Assert the shared-spine degradation table above: registry down ⇒ no new
   spawns but in-flight completes, and the surviving pair stays green.
5. Gate TP-R4: isolation asserted, no cross-pair interference, every
   `degraded-*` marker cleared (or explained) at the end.

## Conventions

- RFC 5737 only: example addresses in these files are 192.0.2.x (see
  `deploy-v2/IP-PLACEHOLDER-MAPPING.md`); real values arrive via env/hosts.env
  at deploy time and are never written to tracked files.
- Idempotent: re-running `install-selfheal.sh` (and the bring-up commands) converges.
- `--check-only` on both scripts: static validation only, no state changes.

## Diagnostics tiers (D-diagnostic-tiers addendum)

- Tier A — `ea-reachcheck.sh` (workstation/desktop-local, zero credentials):
  which link is broken; works when VM-Xa is down.
- Tier B — `ea-diagnostics.sh --full` (from VM-Xa, via the CoS skill
  `deploy-v2/skills/ea-diagnostics/`): the full estate sweep.
- Tier C — `ea-diagnostics.sh --self-report` (on any reachable VM,
  operator-authorized ssh): per-VM truth when Xa is down.
Diagnostics are strictly read-only; remediation stays with the
watchdog/runbook. See RUNBOOK-V2-INCIDENT.md §6 for the Xa-down flow.
