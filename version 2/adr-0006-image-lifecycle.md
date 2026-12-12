# ADR-0006 — Image Lifecycle: executor refresh, versioning, and per-pair rollout

**Status:** ACCEPTED (owner, 2026-12-03) — D-img-check-cron added at
acceptance (24h upstream probe, notify-only; the check is automatic, the
adopt is gated). OQ-I1 resolved: plain MAJOR.MINOR.PATCH image tags, the
bundled upstream versions recorded in image labels + per-pair evidence.
OQ-I2 resolved: refreshes are agent-proposed with owner approval; PATCH-level
upstream bumps carry standing auto-approval; minor/major bumps are always
explicit. Hermes-side pinning gap recorded at acceptance: the executor
Dockerfile's HERMES_INSTALLER_URL default installs whatever the installer
serves at build time (latest-at-build, unpinned) — the same tag built months
apart can carry different code. Fix mandated by this ADR: the Hermes
installer URL is pinned to a revision at build time (or the installed
version is captured and asserted), closing the same-tag/different-bytes hole.
**Date:** 2026-12-03
**Origin:** Owner question after the initial-deployment planning: "when the
initial deploy is torn down, do the Hermes Agent and Claude Code images
remain in the registry for pairs 2, 3, 4…?" — verified YES (both images
resident, teardown never touches the registry, the no-pull rule depends on
them). The follow-up exposure: the images are *pinned snapshots*
(`ea/hermes-ephemeral:1.0.0` bundles Hermes Agent v0.23.0 via the official
installer; `ea/claude-coder:1.0.0` pins CLAUDE_CODE_VERSION=2.1.318), and
**no procedure exists to produce a 1.1.0**. "Dependency refresh pipeline"
has been on the deferred list since the V2 feature inventory; this ADR
supplies it.

---

## 1. Decisions (proposed)

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-img-versioning** | Executor images carry MAJOR.MINOR.PATCH tags; a refresh ALWAYS produces a NEW tag and never mutates an existing one. The registry retains the previous tag (keep-last-N already protects it). Digests of every image a pair runs are recorded in that pair's evidence at install time. | Immutable tags make rollback instant (`IMAGE_TAG` one line) and make "what code ran" always answerable. Mutating tags are how silent drift happens. |
| **D-img-refresh** | `deploy-v2/images/refresh.sh <image> <new-tag>` is the only refresh path: build from repo source with the new upstream pin (`HERMES_INSTALLER_URL` / `CLAUDE_CODE_VERSION`), **bust the layer cache deterministically** (`--no-cache` on the upstream-install RUN stages — ledger 17: a cached apt layer shipped a stale CVE through a "rebuild"), trivy scan (secrets + CVEs, accepted-residual rule intact), then gate BEFORE push: smoke + one E2E acceptance on ONE pair running the new image. Push only on gate PASS. | The gate-before-push rule keeps the registry always deployable: a failed refresh never pollutes pairs. |
| **D-img-rollout** | Rollout is per pair and explicit: set the pair's `IMAGE_TAG`, re-run the pair role scripts (idempotent), verify the pair smoke + one E2E; N pairs roll out one at a time, never big-bang. Rollback = revert `IMAGE_TAG` to the previous tag and re-run. | Per-pair rollout honors D6-REV's crash-domain isolation and the under-an-hour deployment property. *(Amended 2026-12-12, ADR-0009/0011: under the domain model this reads per-domain CoS / shared pool — image rollout remains one attach-unit at a time, never big-bang.)* |
| **D-img-cadence** | Refresh is **event-driven**, not scheduled: (a) security-driven — immediately when a CVE lands in a pinned component (trivy base-scan in CI or the weekly retain cron flags it); (b) capability-driven — when a workload needs a new harness capability; (c) floor-driven — the CoS/roster minimum version policy (a new agent definition may require a newer runtime). No calendar refreshes. | Calendar refreshes churn the estate for no benefit; event-driven keeps refreshes explainable. |
| **D-img-nonexec** | Platform images (gateway, manager, lifecycle, worker, bridge, hindsight-api) follow the SAME pipeline but change only with *code changes in this repo* — they are rebuilt by the normal milestone/role-script path, not by the refresh cadence. The refresh ADR governs the two UPSTREAM-pinned executor images. | Different change sources: upstream releases vs. this repo's own code. |
| **D-img-gate** | The TP battery gains one standing case: REFRESH-DRILL — bump a canary tag, run the full refresh path, assert the old tag still deploys and the new tag passes the pair smoke + E2E. | Refresh must be as proven as deployment; a drill keeps it that way. |

## 2. Build plan (gated)

| Phase | Work | Gate |
| :-- | :-- | :-- |
| **I1** | `deploy-v2/images/refresh.sh` + README (cache-bust, trivy, gate-before-push, digest recording) | bash -n + --check-only |
| **I2** | REFRESH-DRILL case added to the gate battery (resilience/GATES.md pattern) | doc + case definition |
| **I3** | Live drill: refresh one executor image to a canary tag on the LIVE pair; old-tag deploy + new-tag smoke + E2E | TP-I3: both tags green |

I1–I2 are VM-free (buildable now, consistent with the router hold). I3 needs
estate access and slots after the R3 reboot drill (it reuses the pair smoke).

## 3. Consequences

- The pinned-version question ("which Hermes/Claude Code version does pair N
  run?") becomes a one-line lookup in the pair's evidence dir.
- Upstream breaking changes surface at REFRESH-DRILL time, not mid-project.
- The registry grows by one tag per refresh, bounded by keep-last-N.

## 4. Open questions for the owner

- **OQ-I1:** tag scheme confirmation — MAJOR.MINOR.PATCH starting at the
  current `1.0.0` baseline, or align the image tag with the bundled upstream
  version (e.g. `hermes-0.23.0`)? (Proposal: keep semantic `1.x.y` for the
  *image* and record the bundled upstream versions in the image labels +
  evidence — the image version then changes even for non-upstream changes.)
- **OQ-I2:** who may run a refresh — operator-only, or a gated CoS work
  package like any other work? (Proposal: operator or agent-proposed with
  owner approval; the refresh itself is never agent-executed directly.)
