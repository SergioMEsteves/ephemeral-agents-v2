# Onboarding gate case — CLEAN-SLATE (ADR-0007 D-clean-slate)

Same shape as `deploy-v2/resilience/GATES.md` (which follows
`deploy-v2/m2/tests/test-work-packages.md`): a standing work package whose
assertions are mechanical — "clean slate" asserted by design is not clean
slate asserted by **evidence**. Run at every project onboarding (project 2,
3, 4…), not once. These are the zero-carryover assertions for the new pair:
nothing from any prior project's environment, credentials, memory, or
namespace may be present in the new pair's first minute.

Verifier commands are named per assertion; the live run is estate-gated
(router access, converging with ADR-0004 P6 — ADR-0007 §3, gate TP-O4),
recorded under `deploy-v2/onboarding/evidence/`.

## WP-O1 — CLEAN-SLATE (TP-O4; zero carryover at onboarding)

Onboard a new project (`deploy-v2/onboard-project.sh <name>`) and assert,
mechanically, that the new pair starts with **zero** of any previous
project's state.

**Acceptance criteria:**

1. **Fresh vault scope.** The new project reads only its own Infisical
   scope, and a prior project's service token does NOT authenticate
   against it.
   - Verifier (live, from the workstation):
     - positive: `curl -ks --max-time 10 -H "Authorization: Bearer <new-token-file-content>" $VAULT_URL/api/v1/secrets/<new-slug>` → HTTP 200
     - negative (the assertion): `curl -ks --max-time 10 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer <prior-project-token>" $VAULT_URL/api/v1/secrets/<new-slug>` → **401** (or 403; not 2xx)
   - The prior token comes from the prior project's token file
     (`deploy-v2/project/.infisical-token` snapshots) or is minted at
     gate time from the prior scope — never assumed absent.
2. **Fresh memory scope.** Cross-project recall returns ZERO against the
   new scope key (scope-key isolation; pointers die with the retired
   scope per `teardown-project.sh` step 5).
   - Verifier: `curl -s http://$IP_HINDSIGHT:${PORT_HINDSIGHT:-8081}/recall?scope=<new-scope-key>` (or the hindsight API equivalent) → response contains **zero** items attributable to any prior project (spot-check: query a phrase known to exist ONLY in a prior project's memory; the new scope returns no hit).
3. **Namespace audit.** No `ea-<other>-*` containers, compose projects, or
   queues collide with `ea-<name>-*`; compose project names are unique
   estate-wide.
   - Verifier (live):
     `ssh <VM_Xb> "docker ps -a --format '{{.Names}}'"` and
     `docker compose -p ea-<other>-xb ps` on every known prior pair —
     every prior container name is `ea-<other>-*`; no container in the new
     pair's namespace carries another project's slug; the broker's
     `rabbitmqctl list_queues` shows the new pair's queues distinctly
     (per-pair isolation, D-pair-crash-domain). The CoS/desktop surface of
     the new project shows no `ea-<other>-*` targets.
4. **No orphaned credentials.** No tokens minted for other projects are
   present in the new pair's staged envs.
   - Verifier (live):
     `ssh <VM_Xa> "grep -rl 'PROJECT_\\|<other-slug>' /opt/ea/*/env 2>/dev/null"` → empty;
     inspect the staged env files (xa `cos.env`, xb worker/lifecycle env):
     every credential name belongs to the new project's vault scope keys
     (the vault contract table in `deploy-v2/project/README.md`); the
     staged-token file the pair reads is the new scope's token only.
5. **Scaffold present, manifest-valid.** The stamped repo satisfies the
   pipeline's real validator, not a shape copy (D-scaffold-validate).
   - Verifier:
     `python3 project-template/validate-scaffold.py <stamped-repo-dir>` → exit 0
     (manifest parses, every declared repo exists, every field the manager
     reads is present); and required files (manifest, requirements/,
     verification/, WORKING-STATE.md) exist and are non-empty:
     `find <stamped-repo-dir> -type f \( -name 'project.yaml' -o -path '*/requirements/*' -o -path '*/verification/*' -o -name 'WORKING-STATE.md' \) -size +0c` — the required set must all appear.

**Workflow expectation:** gate logged PASS in
`deploy-v2/onboarding/evidence/` with one line per assertion (PASS/SKIP +
the command output). Any FAIL names the carried-over artifact and its
source project — the fix is a teardown/teardown-project pass for the
offending scope, never hand-deleting inside the new pair.

## Static run (before estate access)

`deploy-v2/onboard-project.sh <name> --check-only` covers what is verifiable
without VM contact: the inputs declare the project, `render-inputs.py
--check` passes, `hosts.env.<name>` exists, and the tracked flow scripts
pass `bash -n`. The live assertions above remain the gate.
