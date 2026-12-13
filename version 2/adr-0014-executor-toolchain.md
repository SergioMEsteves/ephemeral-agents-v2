# ADR-0014 — Executor Toolchains: project-declared build layers for the coder

**Status:** ACCEPTED (owner ruling 2026-12-13 — OQ-T1..T4 resolved; see
§7 rulings table).
**Date:** 2026-12-13
**Origin:** The review that produced ADR-0008 also surfaced the coder
executor's structural gap: `ea/claude-coder` (node:22-slim + git + the
pinned Claude Code CLI) writes real source code but carries **no language
toolchain** for any non-Node project. A Go project's coder cannot compile
or test its own output, and the deterministic post-flight build/test gate
is impossible. Today the coder's only quality control on its own output is
diff review after the push.

---

## 1. Context

The coder executor's contract is **brief-only** (entrypoint.sh: it
receives TASK_PROMPT + BEHAVIORAL_SPEC, never the roster, never hydrated
personas/skills/memory — ADR-0008's executor-hydration companion,
`checkExecutorHydration`/`hydrationDependent`, rejects hydration-dependent
definitions manager-side). Brief-only means the executor's identity and
instructions are whatever the brief states — and there is no in-image
safety net for the *artifact itself*: the entrypoint chain is
clone → branch → Claude Code edit → commit → push → report.json, with no
lint/build/test step anywhere in it. Quality control is the review of the
pushed diff; a broken build is detected only after the branch lands in the
review loop.

That gap is invisible for Node projects (the base image has node/npm) and
total for every other language. It is also the priority item the
deterministic-replacement review ranked: without a toolchain, the
deterministic build/test gate that replaces human diff review for coder
output cannot exist.

## 2. Decision

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-tool-declared** | Each project's `project.yaml` (the ADR-0007 onboarding surface) declares a `toolchain:` block: language, pinned version, packages, and the exact build/test/lint commands. The block is **declarative strings all the way down** — the estate never learns a language name. Onboarding reads the fields generically; the coder entrypoint executes the declared commands. | Language-agnostic by construction. Adding Rust or Java requires zero estate-code changes. |
| **D-tool-baked** | The onboarding/image build consumes the declaration **generically** to bake a project-scoped toolchain layer **over the language-free base coder image**, at onboarding time (ADR-0007's flow). Boot-time install is rejected (D-tool-alt-boot). | Baked-at-onboarding keeps boot fast, keeps ADR-0006's pinned-snapshot lifecycle intact (one more pinned layer), and keeps zero-survivor teardown trivial — no per-boot state. |
| **D-tool-pin** | The toolchain layer's versions are pinned under the **ADR-0006 lifecycle**: the declared versions land in `versions.env` as a per-project extension, and the `ea-img-check` 24h upstream probe gains a per-project extension that checks the pinned toolchain versions the same way it checks Hermes/Claude Code pins. The layer gets a MAJOR.MINOR.PATCH image tag produced by the ADR-0006 refresh path (cache-bust on the toolchain RUN stages, trivy, gate-before-push). | A toolchain layer that silently drifts from its declaration reopens the same-tag/different-bytes hole ADR-0006 closed for the base executors. |
| **D-tool-gate** | The coder entrypoint runs the declared gate **deterministically AFTER the Claude Code edit step and BEFORE commit+push**, in lint → build → test order. Any gate failure exits 2 with a structured reason; report.json carries `status: "failed"` + `reason` (unchanged schema, additive fields). The declared commands are the same strings in the image and the run — no re-interpretation. | Pushing a branch that cannot build is what the review flagged; the gate closes the loop deterministically, before anything is visible to review. |
| **D-tool-boundary** | The toolchain applies to the **coder executor only**. The hermes executor's post-flight remains its own contract (it hydrates its own environment and is not brief-only); this ADR does not touch it. | The hermes post-flight has its own chain; unifying it here would re-open a settled contract for zero gain. |

## 3. Manifest schema

```yaml
# project.yaml (project-template scaffold, ADR-0007)
toolchain:
  language: go            # advisory only — the estate never reads this as a behavior switch
  version: "1.22.5"       # exact pin; the image layer installs this version
  packages:               # declarative list, installed by the generic onboarding layer
    - gotest              # mechanism-neutral strings, consumed not understood
  commands:
    lint:   go vet ./...
    build:  go build ./...
    test:   go test ./...
  notes: >
    Free-text for reviewers; never executed, never parsed.
```

**Language-agnosticism statement.** The estate code contains no language
names and no per-language branches. Onboarding reads `version` and
`packages` as opaque strings, runs the package-install mechanism appropriate
to the *declared image layer recipe*, and the coder entrypoint executes
`commands.lint/build/test` verbatim via a shell — the same treatment every
field in the manifest gets (ADR-0007: the manager reads only the fields it
validates; nothing interprets). `language` is metadata for humans and the
probe labels, never a code path. **Consequence accepted:** the generic
package-install recipe must therefore itself be language-neutral (it
executes declarative install strings, not apt/yum/pip logic per language).

## 4. Two-harness boundary

The toolchain block, the baked project-scoped layer, and the entrypoint
gate apply to the **coder executor** (`ea/claude-coder` harness) only. The
**hermes executor** keeps its existing post-flight contract — its own
environment, its own verification chain — and is unaffected by this ADR.
The manager already distinguishes the two (`checkExecutorHydration` gates
only the `coder` class); the toolchain declaration is likewise consumed
only where the coder image is built. Nothing in this ADR changes what a
hermes run may execute.

## 5. Entrypoint gate mechanics

Insert between step 3 (Claude Code edit) and step 4 (commit+push) of the
M3 §2b artifact chain:

1. **Lint** — run `toolchain.commands.lint`. Fail → exit 2, reason
   `lint_failed:<stage stderr tail reference>`.
2. **Build** — run `toolchain.commands.build`. Fail → exit 2, reason
   `build_failed:<...>`.
3. **Test** — run `toolchain.commands.test`. Fail → exit 2, reason
   `test_failed:<...>`.
4. Only on gate PASS: commit + push (step 4), then report.json (step 5).

Order rationale: lint first (cheapest, fastest signal), build second
(compile gate), test last (needs a successful build). Each declared command
runs deterministically — no shell-fallbacks, no "best effort" — a gate that
cannot run is a gate failure, not a warning.

**Fail-2 structured reason.** Gate failure exits 2 with a structured reason
on stderr, matching the entrypoint's existing error convention (missing
env, clone failure, push failure). The reason is machine-parsable by the
CoS: `gate=<lint|build|test> command="<declared string>" exit=<n>`.

**report.json contract unchanged.** The report schema stays as-is; a failed
gate emits the same JSON shape the failure paths use —
`{"status":"failed","reason":"gate=build ..."}` — with the existing
success fields absent. The artifact-chain consumer's contract (branch +
commit + files changed on success; status + reason on failure) is
additive-only.

## 6. Alternatives rejected

- **Boot-time toolchain install at container start.** Rejected: spawn
  latency balloons (network fetch per task), every spawn gains
  package-repo egress (a new external dependency on the hot path, against
  the zero-survivor / no-pull property), and a failed install at boot
  fails a live task mid-flight rather than at onboarding, where it is
  cheap and gated.
- **Per-language pre-baked executor images** (`ea/claude-coder-go`,
  `-rust`, …). Rejected: reintroduces per-language estate knowledge —
  exactly what D-tool-declared exists to avoid — and forces a fork of the
  coder image lineage per language under the ADR-0006 refresh path.
- **Verifier-side build (post-push detection in the verification layer).**
  Rejected: detects the broken build after the push and after review
  consumption — the instability the deterministic-replacement review is
  removing. A gate before push prevents the artifact; a check after push
  merely reports it.

## 7. Open questions for owner review

- **OQ-T1:** Polyglot projects — a single `toolchain:` block, or a list of
  blocks (`toolchains: []`)? A single block cannot express a JS frontend +
  Go backend project.
  **RULING (2026-12-13): the schema is a list from day one
  (`toolchains: []`).** Cost is nil (the consumer is already generic), and
  it avoids a schema change the first time a polyglot project onboards.
- **OQ-T2:** Disk cost — every project's baked layer adds registry +
  host-image storage per project (packages + caches can be large).
  **RULING (2026-12-13): accept the cost; record it; prune on trigger.**
  The per-project layer is a cache on the execution VM, not a store — the
  registry is the master copy, so a housekeeping prune of unused project
  layers is free (re-pull on next demand). Task capacity already buffers
  naturally on the RabbitMQ concurrency ceiling; disk is a precondition,
  not a queue, so the trigger rule is: when the total image footprint on
  the execution VM approaches a declared threshold (or project count grows
  materially under the multi-domain model), prune toolchain layers for
  projects with no recent tasks. Recorded as an explicit accepted cost per
  the project's evidence discipline.
- **OQ-T3:** Should **lint failures block push** or be warn-only (build +
  test always block)? Lint is noisier; blocking on style churns tasks.
  **RULING (2026-12-13): build + test block the push; lint is warn-only
  for the first generation.** Lint noise on first-generation codebases is
  high and would delay the stability win the gate delivers; the warn is
  recorded in the self-report. Tightening lint to blocking is a one-line
  follow-up once a project's lint is clean-by-default.
- **OQ-T4:** Who approves a project's toolchain declaration — the same
  onboarding HITL flow as the rest of project.yaml (ADR-0007
  D-onboard-hitl), or an additional per-refresh approval when the pinned
  version bumps? **RULING (2026-12-13): one approval path, not two.** The
  initial declaration rides the onboarding HITL flow; every subsequent
  version bump follows the ADR-0006 refresh rule exactly (agent-proposed,
  patch-level standing-approval, minor/major explicit), extending
  versions.env and the ea-img-check probe to toolchain pins.

## 8. Consequences

- Image build cost moves into onboarding: each project onboarding produces
  one project-scoped image tag (base coder + toolchain layer) built through
  the ADR-0006 refresh/gate path. The base coder image is never mutated.
- `project.yaml` grows a required-for-coder-projects section; the scaffold
  validator (D-scaffold-validate) gains the field checks; the manager's
  manifest validation need not change (the manager routes; it does not
  build).
- The gate closes the deterministic-replacement review's priority item #3
  for coder tasks: broken builds and failing tests stop at the executor,
  before push, deterministically — quality control stops being diff review
  only.
- Version drift risk is bounded by D-tool-pin: the same-tag/different-bytes
  hole stays closed for the toolchain layer, and the probe flags upstream
  toolchain releases the same way it flags Hermes/Claude Code releases.
