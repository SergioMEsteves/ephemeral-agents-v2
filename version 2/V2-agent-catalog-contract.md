# The Agent Catalog Contract

Status: RECORD — describes the contract as built (D-catalog-realization).

The system does not ship an agent catalog. The catalog is a **declared
external dependency**: a Git repository (the roster repo) that the deployer
points the platform at, containing one folder per agent plus a
machine-readable index. This document states that contract as the system's
own fact — what the repo must contain, which components consume which part,
and how a new adopter builds their own.

## 1. What the catalog is

A roster repository holds, at its root:

```
index.json                     ← the machine-readable catalog
<org-dir>/<agent-folder>/      ← one folder per agent
```

Every agent folder carries the agent's definition files. The canonical
authoring set is five uppercase markdowns (PERSONA.md, SKILLS.md, SOUL.md,
USER.md, TOOLS.md); the runtime hydration set is the three lowercase
contract files the executor and CoS actually read:

| File | Consumed by | Role |
|---|---|---|
| `persona.md` | hermes executor (spawn hydration) | who the agent is |
| `skill-and-tools.md` | hermes executor (spawn hydration) | what it may use |
| `behavioral-spec.md` | manager validation + executor | the work contract the package is validated against |

The lowercase files are derived from the uppercase set (the generation
recipe: distill PERSONA + SKILLS + TOOLS into persona.md and
skill-and-tools.md; SOUL + USER constraints into behavioral-spec.md).
Keeping both sets is deliberate: the uppercase files are the human-editable
source; the lowercase trio is the machine contract. A catalog that carries
only the lowercase trio is valid — `deploy-v2/m5/agent-list-example/` is
exactly that shape.

## 2. `index.json` shape

Every consumer parses this shape; the manager's parser is the authority
(`services/manager` ParseAgentIndex) and the contract suite asserts it
(`deploy-v2/contract-tests/run.py --contract catalog`):

```json
{
  "agents": [
    {
      "ref":      "<org>/<folder>",        // unique identity — exact-match key
      "name":     "Backend Engineer",      // display name
      "role":     "backend engineer",      // role string — exact-match key
      "folder":   "<org>/<folder>",        // repo-relative folder path
      "skills":   ["...", "..."],          // free-text skill labels (CoS reads)
      "spec_ref": "<org>/<folder>/behavioral-spec.md"  // repo-relative
    }
  ]
}
```

Contract rules (gate-asserted by the contract suite):

- `ref`, `name`, `role`, `folder`, `spec_ref` are required and non-empty.
- `ref` values are unique.
- every `spec_ref` resolves against the repo root.
- matching is **exact-match on `role` or `ref`** — there is no free-text
  capability field, no fuzzy matching, no keyword fallback. A work package
  carrying a shorthand capability matches nothing and is rejected.

## 3. Who consumes what

| Component | Reads | How it is pointed at the repo |
|---|---|---|
| Manager (VM-Xa) | `index.json` | `AGENT_LIST_REPO` (clone URL; read token `AGENT_LIST_READ_TOKEN` embedded as `x-access-token`) |
| CoS (VM-Xa) | roster markdowns + index (judgment: which agent type) | checkout at `/opt/ea/cos/roster` staged by `deploy-v2/project/xa/install.sh` |
| hermes executor (VM-Xb) | `persona.md` + `skill-and-tools.md` (+ `behavioral-spec.md` via `spec_ref`) | shallow clone of the roster repo at spawn, token scrubbed from env |

Selection is judgment, validation is code: the CoS picks the agent type
semantically from the roster; the manager only verifies the chosen `ref`
exists in `index.json` and the executor is authorized.

## 4. Provenance pinning

Deploy inputs declare the catalog repo (`github.repos.roster`, `owner/repo`
form) and an optional `roster_ref` (a branch, tag, or commit). The rendered
`ROSTER_REF` is recorded at install time in the install log
(`catalog: <repo>@<ref>`) and staged into the project `.env` — the evidence
trail for every gate names the exact catalog state it ran against. When
`roster_ref` is empty the default branch is used and the log records the
clone's resolved HEAD.

## 5. Building your own catalog

An adopter does not inherit anyone's organization design. To onboard:

1. Create a repo with the layout above (one folder per agent; only the
   lowercase trio + `index.json` are required for runtime).
2. Copy `deploy-v2/m5/agent-list-example/` as the minimal valid seed
   (one agent, five files + index).
3. Point `github.repos.roster` (and optionally `roster_ref`) at it in
   `deploy-v2/inputs.yaml`; re-render inputs.
4. Run the catalog contract: `python3 deploy-v2/contract-tests/run.py
   --contract catalog` — it validates index shape and every `spec_ref`
   against the live GitHub repo (a local checkout can be supplied via
   `EA_ROSTER_INDEX` for offline runs).

The domain-neutrality rule applies fully: the catalog is where an adopter
encodes THEIR organization (legal analysts, compliance reviewers, QA
specialists — whatever the work needs). The platform enforces only the
skeleton above.
