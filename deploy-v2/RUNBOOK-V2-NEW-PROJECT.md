# V2 New-Project Runbook — onboarding project N via the role-script path

> **Status (honest):** re-aligned to the ADR-0007 role-script path — the
> one-command flow is `deploy-v2/onboard-project.sh` (D-onboard), which
> wraps the ADR-0004 role scripts. **Live estate execution is gated** on
> router access (ADR-0007 §3, O4; converges with ADR-0004 P6): the flow and
> the gate case are built and statically verified (`--check-only`, `bash
> -n`), the live run — project 2 onboarding with a green CLEAN-SLATE gate —
> is still pending. The milestone-era steps below are RETIRED history, kept
> for the record only.
>
> **Audience:** the technical operator (ADR-0007 D-operator) — a build-host
> workstation with a `check-workstation.sh`-green toolchain, the deploy-tree
> clone, estate ssh keys, and gh org auth; NOT the end user (Desktop +
> session token only). Pairs with `RUNBOOK-V2-BUILD.md` (initial build),
> `RUNBOOK-V2-INCIDENT.md` (operations), `RUNBOOK-V2-OFFBOARD.md` (the end),
> and `deploy-v2/onboarding/CLEAN-SLATE.md` (the standing gate case).
>
> **The repeatable recipe:** new project = one new (VM-Xa, VM-Xb) pair +
> `deploy-v2/onboard-project.sh <name>` + one approval + one browser action
> + one paste (D-onboard-hitl). The shared spine — vault (Infisical),
> memory (Hindsight), registry — is project-agnostic and untouched by
> onboarding. Each pair's stack is deployed by the role scripts
> (`deploy-v2/project/xa/install.sh`, `deploy-v2/project/xb/install.sh`),
> never milestone-era scripts.

## Onboarding steps (per new project)

### 0. Declare the project (HITL — conversation)

The onboarding is proposed by the CoS as work packages and approved by the
owner before anything executes (desk-never-door). Approval is what makes
onboarding auditable in the tracker (plan of record shows what was created
and who approved). This conversation decides `isolation_tier` and the pair
capacity — see the table in the retired milestone section for context.

### 1. Inputs → onboarding declaration

1. Add the project to `deploy-v2/inputs.yaml` `projects:` (name, tier,
   `vmid_xa`/`ip_xa`/`vmid_xb`/`ip_xb` — unique names, unique pair IPs,
   no overlap with the shared-spine machine IPs).
2. Re-render: `python3 deploy-v2/render-inputs.py deploy-v2/inputs.yaml --render`
   → writes `deploy-v2/project/hosts.env.<name>` (0600, gitignored).

### 2. The one-command flow (AUTOMATED after approval)

```
bash deploy-v2/onboard-project.sh <name>
```

That runs, in order (each step marked AUTOMATED or HITL in its verdict):

1. **verify inputs** (AUTOMATED) — inputs.yaml entry, `render-inputs.py
   --check`, `hosts.env.<name>` present.
2. **emit** (AUTOMATED) — the standalone
   `deploy-v2/deploy-project-<name>.sh` via `deploy.sh --emit-script`.
3. **deploy the pair** (AUTOMATED) — `deploy.sh --project <name> --only
   project-xa` then `project-xb`. If the pair's VMs are already built
   (pre-provisioned clones), run
   `onboard-project.sh <name> --attach-existing` instead — this step and
   step 6 are skipped and the standalone script covers later re-deploys.
   VM cloning itself remains the PVE-side provisioning step
   (`RUNBOOK-V2-BUILD.md` stage S0 shape) — onboarding does not create VMs.
4. **Infisical scope** (AUTOMATED, graceful skip) — scope created via the
   vault API with the operator's bootstrap token. If the vault is not yet
   deployed, the script prints the manual step (UI scope + scope-limited
   service token → `deploy-v2/project/.infisical-token`, project id →
   `hosts.env.<name>`) and continues.
5. **memory scope key** (AUTOMATED, graceful skip) — Hindsight scope-key
   registration; if hindsight is unreachable the manual step is printed.
   Scope-key isolation is what makes cross-project recall return zero
   (CLEAN-SLATE assertion 2).
6. **scaffold stamp + push** (HITL-AIDED) — `deploy-v2/init-project.sh`
   stamps the project scaffold; repo create/push runs via `gh` when
   authenticated, else the manual step is printed. The **GitHub App
   install on the new repo** is always a manual browser action — the
   deliberate credential boundary (D-onboard-hitl; the App private key
   never passes a vault read).
7. **comm-check ONLY** (AUTOMATED) — `comm-check.sh --project <name>`.
   Never the full suite: the full system-test suite ran ONCE at initial
   validation; subsequent projects get a comm-check only.
8. **verdict + evidence** (AUTOMATED) — per-step PASS/SKIP/HITL/FAIL table
   and the log under `deploy-v2/onboarding/evidence/` (gitignored runtime;
   committed deliberately as the record).

Every step is idempotent — a re-run re-verifies green steps instead of
redoing them; interrupted onboarding is resumed by re-running the command.

### 3. The standing gate

Run `deploy-v2/onboarding/CLEAN-SLATE.md` (WP-O1) against the fresh pair:
fresh vault scope (prior token 401), fresh memory scope (zero cross-project
recall), namespace audit, no orphaned credentials, scaffold manifest-valid.
A FAIL names the carried-over artifact; the fix is a teardown pass, never
hand-editing inside the new pair.

### 4. The two HITL actions (owner, after the flow)

1. **GitHub App install** on the new repo (one-minute settings action) —
   before the first coder-style task.
2. **Desktop connection paste** — create a named remote gateway connection
   on the owner's Desktop (session-token auth, `COS_SESSION_TOKEN` from the
   project's vault scope); verify reconnect survives a VM reboot. The
   desktop stays stateless — a team = a named connection.

### 5. First request

One trivial approved task end-to-end on the new project: report lands,
zero survivors, session token never leaves the Desktop connection. Record
the onboarding (project id, pair, repo, scope key) in the decision log.

## Capacity notes (multi-team)

- Each project's concurrency is independent (`max_parallel_agents`,
  default 5) but pairs **share** the registry's image pipeline and the
  llm-proxy's aggregate caps — the soak-test gate (§9.3) measures the
  shared ceiling before scaling past ~2 concurrent teams. One Xb per pair
  concentrates broker + Temporal + up to 5 executors on one VM (review
  finding F9) — the soak gate remains the scaling control.
- The registry's GC policy (keep-last-N) applies estate-wide; teams share
  image digests (no per-team rebuilds).
- Cross-pair isolation is the VM boundary + per-project Infisical scope +
  per-project Hindsight scope key + per-project queue/compose namespace
  (`ea-<project>-*`, D-pair-crash-domain). Two pairs coexist without
  collisions (each VM belongs to one pair).

## Retired: milestone-era steps (record only — do NOT follow)

The pre-ADR-0004 version of this runbook onboarded by cloning the
front-of-house VM and walking milestones (m0-style staged config, manual
manifest authoring, hand-built CoS profile, per-step smoke). Those steps
are superseded by the role-script path above; the milestone scripts are
retired to gate/evidence harnesses. Two template ideas survive as context:
the Xlg/Xsm tier choice (declared in `inputs.yaml` `tier: xlg|xsm`; the Xsm
multi-project-VM chassis is NOT built yet — all onboarding is Xlg pairs)
and the per-project components table (pair VM, CoS profile, primary repo,
Hindsight scope, desktop connection, tracker project, App install,
concurrency knob) — now all produced/declared by the flow in §2.
