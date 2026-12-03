# Special 5 — The operator environment

> **In plain terms.** The user of this system talks to one machine through
> one token and never touches the machinery behind it. Someone has to
> build and own that machinery. That someone is the **operator** — a
> different role with a different trust tier, different credentials, and
> a different Desktop. This piece walks the operator's environment
> **from nothing**: a bare workstation with a clone of this repository
> becomes a machine that can build, verify, and onboard projects —
> without ever borrowing a user's access. It matches Special 3 and 4 in
> style, but the reader it is written for is the person who *deploys*,
> not the person who *uses*.

## Two roles, two trust tiers

ADR-0007 (D-operator) makes explicit a split the architecture already
embodied in code: SSH keys versus session tokens are two different
trust tiers, and they belong to two different people.

| | **The operator** (tech team) | **The end user** |
| :-- | :-- | :-- |
| What they hold | A build-host workstation: deploy-tree clone, full toolchain, estate-wide SSH keys, `gh` org auth, PVE access | A Hermes Desktop with one CoS session token per project connection |
| Their Desktop | Their own agent on their own machine, driving the install and onboarding skills from the operator's clone | Stateless; talks to a project's CoS through a gateway connection |
| Reach | Every VM, every stage of the build, the whole deploy tree | Exactly one CoS per connection; nothing behind it |
| Credential lifetime | Estate-wide, durable (keys, org token) | Session-scoped, stateless (token only) |
| Why this tier | Somebody must be able to build, repair, and onboard the estate from a clean slate | The system is designed so they never need to be |

The deliberate boundary: **the user's tier cannot build the estate, and
the operator's tier is not the estate.** The operator's Desktop is *not*
project-connected the way a user's is — no session token, no gateway
connection to a CoS. It works from the operator's machine against the
deploy tree. Special 3's link-security rule still applies in the other
direction: a project's CoS can never read the operator's machine.

## Setting up the build-host workstation, from nothing

These are the prerequisites the install scripts assume
(`deploy-v2/INSTALL-INPUTS-CHECKLIST.md` is the authoritative checklist;
`deploy-v2/check-workstation.sh` is the machine-readable version).
Each step below is manual — there is no bootstrap script, because the
machine that would run one is the machine being set up.

1. **Clone the deploy tree.** The repository is the operator's tool
   chest — every script, checklist, and skill runs from the clone. Pick
   a stable location; the deploy tree path is referenced by every
   runbook command (`deploy-v2/…` relative paths).
2. **Install the toolchain.** docker (+ buildx), Go ≥ 1.25, the
   `temporal` CLI, `gh`, `rsync`, python3 (+ `jsonschema`, `pika` for
   the contract tests). There is no package-list shortcut; the
   checklist §E is the list.
3. **Log in to GitHub with org scope.** `gh auth login` on the
   workstation. This is the operator's own token, held in the local
   keyring — it is never staged onto a VM or into any gitignored env
   file.
4. **Place the SSH keys at VM provisioning time.** This is the
   requirement that is easiest to get wrong: the estate-wide keypair
   (authorized for the `poc` user with passwordless sudo + docker
   group, and for the PVE host) is not added later by a script — it is
   placed *when the VMs are provisioned* (the chassis stage's cloud-init
   or provisioning step). A VM without the operator's key at first boot
   is unreachable to every install script, which all SSH as `poc` in
   BatchMode — no password prompts, ever.
5. **Fill in the inventory and inputs.**
   `deploy-v2/m0/hosts.env.example` → `hosts.env` (gitignored) with the
   four static LAN IPs and VMIDs; `inputs.yaml.example` →
   `inputs.yaml`, secrets by PATH only; then validate and render:

   ```
   python3 deploy-v2/render-inputs.py deploy-v2/inputs.yaml --check
   python3 deploy-v2/render-inputs.py deploy-v2/inputs.yaml --render
   ```

6. **Run the workstation check** (see the day-one verification below).

PVE access is the last piece: the operator must be able to run `qm`
against the PVE host (the check script verifies SSH to it directly).
Without PVE access the chassis stage cannot provision anything.

## The operator's own Hermes Desktop

The operator has a Desktop too — but it is wired differently from the
user's, and the difference is the whole point (Special 3 vs this piece):

- The user's Desktop connects **to a project's CoS** with a session
  token and holds nothing else.
- The operator's Desktop connects **to nothing in the estate** as a
  client. Instead, its local agent runs *on the workstation* and drives
  the install and onboarding skills **from the operator's clone**:
  install `deploy-v2/skills/ea-install/` (and, when present,
  `deploy-v2/skills/ea-onboard/`) into the workstation agent's
  `~/.hermes/skills/`, then ask it to run the install or onboard a
  project. That is Special 4's flow, and it is the operator's normal
  way to build — the agent stops at every gate for the operator's
  approval, exactly as a human operator would.

What the operator's Desktop never is: a project connection. It does not
hold a CoS session token, does not appear in any project's registry as
a user, and its credentials are never inherited by any CoS. The
Desktop-side rule from Special 4 holds here too: the install skill
refuses to run from a remote/CoS session — builds only ever run from
the operator's own machine.

## Credential separation — the deliberate boundaries

The two-tier split is enforced by a few specific rules. These are not
conventions; they are where the trust boundary is drawn:

- **Operator keys are estate-wide.** The SSH keypair, `gh` org token,
  and PVE access let the operator build, repair, and onboard every
  project. They live on the workstation only, never staged to a VM.
- **User credentials are session-token-only.** A user holds exactly one
  token per project connection — the door key from Special 3 — and
  nothing behind it: no SSH, no GitHub, no registry, no queue access.
- **The GitHub App install is owner-only.** Installing the App on a new
  repo is a browser action at a credential boundary, deliberately left
  manual (ADR-0007, D-onboard-hitl): automation proposes the onboarding
  plan and the owner approves it, but the App install click is the
  owner's, so the credential grant is always an explicit human act.
  The operator prepares everything up to that step and hands it over.
- **Infisical admin is operator-only.** The vault's scopes and their
  minting/rotation belong to the operator track (per-project scopes are
  created during onboarding and deleted at teardown). A project user
  has no Infisical presence at all — their world is the Desktop and the
  CoS.
- **Model keys never leave the proxy path.** The provider key is held
  by the llm-proxy only; neither the CoS, the executors, nor any
  Desktop ever holds it directly (checklist C4, M1 §5).

## Day-one verification

Before the operator declares the environment ready, these checks must
pass — each one proves a prerequisite the install would otherwise
discover the hard way:

1. **Toolchain:** `bash deploy-v2/check-workstation.sh` (or its `--help`
   for the list) — docker + buildx, Go, `temporal`, `gh`, `rsync` all
   present. It exits non-zero on the first hard failure.
2. **gh org auth:** `gh auth status` — logged in as a member of the
   controlling org, not a personal-account-only login.
3. **SSH reachability:** the same script's SSH section — key
   authentication to the PVE host and to all four VMs as `poc`
   (BatchMode), plus passwordless sudo on each VM. If `hosts.env`
   does not exist yet the script says so and skips the SSH section —
   fill the inventory and re-run.
4. **Inputs validate:** `render-inputs.py --check` passes (schema,
   referenced key files exist, no embedded secrets), and `--render`
   writes `hosts.env` and the staging plan.
5. **Free first gate:** `bash deploy-v2/m0/install.sh --check-only` —
   the first gate costs nothing and reports what the scripts can
   already see. A green `--check-only` is the workstation's diploma.

What these checks prove, and what they do not: they prove the
*environment* is ready — tools, keys, inventory, inputs. They do not
prove the *estate* is built; that is what the runbook's stage gates are
for (Chapter 14, and Special 4 for the agent-driven version). And they
do not prove the operator's Desktop is wired for onboarding — check
that the `ea-install`/`ea-onboard` skills load in a test conversation
before a real build day.

## What this piece is not

It is not the build itself (RUNBOOK-V2-BUILD, Chapter 14), not the
agent-driven walkthrough (Special 4), and not the user's wiring
(Special 3). It is the foundation those assume: one machine, one clone,
one key set, one tier above the users — set up from nothing, by
anybody with the operator role.
