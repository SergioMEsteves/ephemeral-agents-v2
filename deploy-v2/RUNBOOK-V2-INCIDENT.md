# V2 Incident Runbook — triage by role, check first, rebuild never

> **Audience:** the estate operator (human or AI-driven) when something is
> down. Pairs with `RUNBOOK-V2-BUILD.md` (the build) and
> `RUNBOOK-V2-OFFBOARD.md` (the end). Written against ADR-0005: after a
> reboot or a crash you **CHECK**, you don't **REBUILD** — the boot unit
> (`ea-stack.service`) re-runs the bring-up, the healthchecks + `restart:
> unless-stopped` let the engine heal steady-state crashes, and the
> per-VM watchdog (`ea-watchdog`, cron */5) self-heals once per cycle and
> escalates if that fails. The runbook is the fallback when the watchdog
> says self-heal failed — not the primary path.
>
> **Standing conventions:** SSH as `poc`, key-only. On the execution VM the engine is ROOTLESS PODMAN — run engine commands inside a login shell (`sudo -u poc -i bash -c '… podman …'`); the `docker …` commands below show the shape, substitute the engine rule of the target VM. `hosts.env` is the
> single source of truth for addresses. The watchdog's failure marker is
> `/var/lib/ea-watchdog/degraded-<role>` on each VM — if it is fresh (same cycle as
> your check), self-heal already attempted and failed; go to escalation.

## 0. The triage table (symptom → first command → verify → escalate)

VM roles: **xa** (front-of-house: gateway, manager, CoS), **xb**
(execution: rabbitmq, temporal+pg, bridge, lifecycle, worker, executors),
**shared spine** (registry VM, memory/hindsight VM, vault/Infisical VM).

| VM | Symptom | First command (SSH) | Verify healthy | Escalate when |
|---|---|---|---|---|
| xb | Tasks stop flowing; no new reports | `docker compose -p ea-<project>-xb ps` | every service `healthy`/`running`; `docker inspect --format '{{.State.Health.Status}}' <container>` = `healthy` | any service `unhealthy` past 2 watchdog cycles |
| xb | Broker down (publishes fail) | `docker exec ea-<project>-rabbitmq rabbitmq-diagnostics -q ping` | `PINGed`; `rabbitmqctl list_queues` shows `ea-tasks` | container restart-looping (`docker ps -a`) |
| xb | Temporal down (workflows stuck) | `bash -c '</dev/tcp/<IP_XB>/7233' && echo open` | port accepts; `temporal workflow list` (from xa) answers | temporal+pg healthy but workflows never resume |
| xb | Queue depth grows, bridge silent | `docker logs --tail 50 ea-<project>-topic-bridge` | log shows AMQP reconnect then steady consume | bridge crash-looping; restart it manually (§2) |
| xa | Desktop Test says Timeout/unreachable | `curl -sf http://localhost:${PORT_PIPELINE_GATEWAY:-8083}/healthz` (or the TCP probe) | 200 / connect OK | gateway `unhealthy` past 2 cycles |
| xa | CoS session dead mid-conversation | `docker ps | grep ea-<project>-cos` | container running; gateway session re-establishes from the Desktop | crash-looping with a state error → CoS reset path (OFFBOARD Path A) |
| registry VM | New executors fail to pull images | `curl -sk -o /dev/null https://localhost:5000/v2/ -u '<user>:<pass>'` | HTTP 200 | 401 with the current pair → re-stage auth; else check disk (GC, §3) |
| memory VM | Executors boot without memory; reports still flow | `curl -sf http://<IP_HINDSIGHT>:8081/healthz` | 200 | pg container failing → data-dir full or initdb race |
| vault VM | New credential minting fails | `curl -sf http://127.0.0.1:8080/api/healthz` (on the VM) | 200; TLS sidecar answers 443 | postgres container unhealthy; never delete `pgdata` — restore from its backup path |

Every row's "first command" is also what the watchdog runs (smoke-assertion
shape) — if you SSH and re-run it and it passes, the incident was already
self-healed; read `/var/ea/watchdog/` for what happened and move on.

## 1. Host reboot (expect self-heal — this is a check, not a procedure)

ADR-0005 D-self-heal-boot: every estate VM runs `ea-stack.service`
(systemd oneshot, boot-time) which re-runs the role script's bring-up —
the restart scripts are idempotent and dependency-ordered, so a reboot is
a non-event by default. `restart: unless-stopped` + healthchecks cover
steady-state (D-healthchecks); the watchdog covers mid-run drift
(D-watchdog).

After any planned or unplanned reboot:

1. Wait for the boot unit to finish (it runs after the container engine is
   ready): `systemctl status ea-stack` — `inactive (dead)` after a
   successful run is normal for a oneshot; check `journalctl -u ea-stack
   -b` for the run log.
2. Run the triage row's "first command" for the VM's role.
3. Watchdog sanity: `ls -la /var/ea/watchdog/` — no fresh failure marker.

Escalate to §2 only if a specific service is `unhealthy`/restart-looping
after the boot unit's single self-heal pass. The REBOOT-DRILL gate (§5)
asserts this whole section needs zero manual commands.

## 2. Single service crash (healthcheck/restart path)

The engine restarts crashed services (`restart: unless-stopped`) and the
healthcheck marks them `unhealthy` while failing. Ordering is handled by
the boot unit at boot and by compose `depends_on: service_healthy` within
a project; across projects (m1/m2 bridges → m0 broker), services
reconnect on start — do not hand-attach anything to networks (ledger
rule).

1. Identify: `docker ps -a | grep ea-<project>` — `Restarting` or
   `unhealthy` is the culprit.
2. Read: `docker logs --tail 100 <container>` — the crash reason decides.
3. One bounded intervention: `docker compose -p ea-<project> up -d <service>`
   (same compose the install staged — never a hand-rolled `docker run`).
4. If it crash-loops a third time, stop touching it: mark the failure in
   the decision log and escalate with the log tail. The watchdog's
   one-attempt-per-cycle rule exists so a crash loop escalates instead of
   hammering — a human overriding it into an infinite restart loop is the
   same failure at human speed.

## 3. Pair crash (per-pair isolation)

ADR-0005 D-pair-crash-domain: boot units, watchdogs, resource caps, and
compose namespaces are per pair (`ea-<project>-*`). One pair's Xb crash
is invisible to other pairs — this is a property to preserve, not a
coincidence. When a pair dies (OOM, engine failure, operator error):

1. Confirm the blast radius: `docker ps -a --format '{{.Names}}' | grep ea-`
   — only the dead pair's containers are down/exited; other pairs are
   `running`. If OTHER pairs are also affected, that is a shared-spine
   incident (§4) or a host problem, not a pair crash.
2. Re-run the pair's role script bring-up (the boot unit's own action):
   idempotent by design — it re-declares nothing destructive.
3. Check the caps did their job: `docker inspect <container> --format
   '{{.HostConfig.Memory}} {{.HostConfig.PidsLimit}}'` — if the crash was
   OOM-kill, raise `EA_MEM_*_LIMIT` for that pair in its compose env
   BEFORE re-running; do not remove caps (a pair without caps can starve
   its neighbors — the whole point of D-pair-crash-domain).
4. Verify: one trivial approved task end-to-end on the revived pair.

## 4. Shared-spine degradation (DEGRADED, not DEAD)

ADR-0005 D-spine-degradation: a shared service must never be a single
point of *total* outage. The recorded policy:

| Spine component down | Estate state | What still works | What stops | Operator action |
|---|---|---|---|---|
| Registry | DEGRADED | in-flight work completes; reports flow | **no NEW executor spawns** (images unpullable) | fix registry (§0 row); no task restarts until green |
| Vault (Infisical) | DEGRADED | running work completes (staged derived envs keep containers booting until restart) | **no NEW credential minting** | fix vault; do NOT delete `pgdata`; re-mint after green |
| Hindsight (memory) | DEGRADED | reports still flow; the CoS works offline-tolerant (ADR-0001) and queues tracker sync | executors hydrate without memory (warned boot) | fix API/pg (§0 row); memory hydration resumes on next boots |
| Broker (per-pair) | PAIR-PAUSED | other pairs unaffected (per-pair isolation) | that pair's task intake + responses | §2 single-service path; queue drain resumes in order |

Rule for all four: complete the in-flight work, fix the spine, and let
the queue/restart machinery resume the rest — never rebuild from scratch
over a degradation.

## 5. Standing drills (the R3/R4 gates — run them, don't just trust §1–§4)

**REBOOT-DRILL (gate TP-R3 — per VM, zero-touch reboot green).**

1. Record the pre-state: `docker ps --format '{{.Names}}\t{{.Status}}'`
   into the evidence dir.
2. Reboot the VM (`sudo systemctl reboot`) — **no manual bring-up
   commands afterward**, that is the entire point.
3. After boot: `systemctl status ea-stack` shows the bring-up ran green;
   every service `healthy`; no fresh watchdog failure marker.
4. Explicitly assert the 2026-12-03 defect class: the broker container is
   up and answering `rabbitmq-diagnostics -q ping` without any human
   command.
5. Gate: drill green with zero manual commands → the VM passes. Any
   manual intervention = R3 fail → fix the boot unit/watchdog, drill
   again.

**N-PAIR-REBOOT (gate TP-R4 — two pairs on one estate, isolation
asserted).**

1. Deploy two pairs (distinct `PROJECT_NAME`) on one estate; confirm both
   green pre-reboot.
2. Reboot the shared hosts (and the pair VMs) simultaneously — zero
   manual commands, as R3.
3. After boot: BOTH pairs green independently; each pair's containers
   bound to its own `ea-<project>-*` namespace with per-pair caps intact
   (`docker inspect … Memory/PidsLimit` per pair).
4. Run one trivial task on each pair concurrently; both reports land; no
   cross-pair queues, no shared queue depth spikes.
5. Gate: both pairs green + concurrent task green → isolation asserted.
   Any cross-pair interference (name collision, port conflict, cap loss)
   = R4 fail → fix the compose/namespacing, drill again.

Both drills re-validate the compose healthcheck/cap amendments on the
live estate before any clean 5-VM deployment (ADR-0005 §4); the case
definitions live in `deploy-v2/resilience/GATES.md`.

## 6. VM-Xa down (the front door is closed — what is and isn't lost)

**What is NOT lost (say this first to the user):** approved work packages
already on the queue stay queued (durable); in-flight executors on the
execution VM run to completion and reap; the shared spine and every OTHER
project pair keep running; when VM-Xa returns (reboot — the boot unit
self-heals its stack), deferred report writes recover under the M2 retry
semantics. No new work starts while Xa is down — that is the
desk-never-door design holding, not a malfunction.

**Diagnostics by tier (ADR-0005 D-diagnostic-tiers):**

1. **Tier A — reachability (zero credentials, run from the workstation):**
   `deploy-v2/resilience/ea-reachcheck.sh` — pings/ARPs every VM, TCP-probes
   gateway :8083 and CoS :8084, classifies router vs VM vs service. This
   works PRECISELY when VM-Xa is down and is the user's desktop first move.
2. **Tier C — per-VM self-reports (operator-authorized ssh):** on each
   reachable VM, `ea-diagnostics.sh --self-report` gives that VM's complete
   local state; combined with Tier A's external view of Xa this is ~90% of
   the full picture without Xa. Read-only; never holds estate secrets beyond
   the operator's own ssh keys.
3. **Tier B — the full sweep** needs VM-Xa alive (it is the CoS's own skill).
   Once Xa returns, run it to confirm full recovery — and note anything the
   interim self-reports flagged.

**Escalate when:** Xa is UNREACHABLE at the network layer (Tier A says
router/VM-down, not service-down) — that is a machine/hypervisor problem
(PVE console, `qm status`), not a stack problem. If the service is simply
down with the VM up, the boot unit/watchdog on Xa handles it; a watchdog
degrade marker on Xa that survives two cycles is the escalation signal.
