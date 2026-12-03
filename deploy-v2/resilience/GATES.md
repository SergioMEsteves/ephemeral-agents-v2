# Resilience gate cases — REBOOT-DRILL and N-PAIR-REBOOT (ADR-0005 D-reboot-gates)

Same shape as `deploy-v2/m2/tests/test-work-packages.md`: work packages in
the FS-Eng worker's vocabulary, mapped one-to-one onto executable
assertions. These two cases are standing (run at every resilience
re-gate, not once). Execution procedures with the operator commands live
in `deploy-v2/RUNBOOK-V2-INCIDENT.md` §5; the self-heal machinery they
verify is `deploy-v2/resilience/install-selfheal.sh` + `units/`
(boot unit `ea-stack.service`, watchdog `ea-watchdog`). R3/R4 are
router-gated on estate access (ADR-0005 §3); the case definitions build
now.

## WP-R1 — REBOOT-DRILL (TP-R3; per VM, zero-touch reboot green)

Reboot an estate VM running the full role stack and assert that
self-healing brings the stack green with **zero manual commands**.
**Acceptance criteria:**

1. Pre-reboot state recorded (`docker ps` names + status) to evidence.
2. Post-boot, `ea-stack.service` ran its bring-up green (oneshot
   `journalctl -u ea-stack -b` shows the dependency-ordered sequence, no
   failures).
3. Every long-running service on the VM is `healthy` (engine healthchecks
   — D-healthchecks) with `restart: unless-stopped` intact.
4. **The broker case explicitly asserted** (the 2026-12-03 defect this
   gate exists to catch): the rabbitmq container is up and answers
   `rabbitmq-diagnostics -q ping` with no human command.
5. No fresh watchdog failure marker (`/var/lib/ea-watchdog/degraded-<role>` absent
   or older than the boot).
6. Any manual bring-up command typed during the drill = FAIL, by
   definition — the assertion is the absence of one.

Workflow expectation: drill logged PASS per VM; a FAIL names the boot
unit or watchdog step that needed a hand.

## WP-R2 — N-PAIR-REBOOT (TP-R4; two pairs on one estate, isolation asserted)

Deploy two project pairs (distinct `PROJECT_NAME`) on one estate, reboot
them together, and assert per-pair isolation with no cross-pair
interference. **Acceptance criteria:**

1. Both pairs green pre-reboot (each `ea-<project>-*` namespace fully
   healthy).
2. Both pairs rebooted together, zero manual commands (WP-R1's rule
   applies to each).
3. Post-boot both pairs green **independently** — neither pair's bring-up
   depended on the other's timing or state.
4. Per-pair caps survived the reboot: memory/pids limits (`EA_PIDS_LIMIT`
   512 default, D-pair-crash-domain) present on every pair service.
5. One trivial approved task per pair run **concurrently** post-reboot;
   both reports land; queue scopes stay per pair (no cross-pair messages,
   no shared-queue depth anomaly).
6. No name/port/volume collisions between the pairs anywhere in the
   post-boot state.

Workflow expectation: drill logged PASS with both pairs isolated and
concurrent work green; a FAIL names the colliding namespace or the
missing cap.

## WP-I1 — REFRESH-DRILL (TP-I3, ADR-0006 D-img-gate)

Purpose: keep the refresh path as proven as deployment.

1. `ea-img-check.sh` detects (or is forced to report) drift; the notice
   carries the recorded→upstream pair.
2. `refresh.sh <image> <canary-tag>` builds with `--no-cache`, passes trivy,
   and gates on ONE pair (pair smoke + one E2E, `status: success`).
3. Assert the OLD tag still deploys (rollback path intact) AND the new tag
   passes the pair smoke + E2E.
4. **Any manual fix-up command during the drill = FAIL** (same rule as the
   reboot drills). Gate failure leaves the registry untouched — that IS the
   pass condition for the negative path.
