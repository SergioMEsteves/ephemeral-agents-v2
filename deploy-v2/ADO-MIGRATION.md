# D-35: GitHub → Azure DevOps migration plan (estate `ea-ditb-v1`)

Status: **Phase 1–2 applied 2026-12-10**, architect approval received 2026-12-09 (owner: "Company data lives there"). GitHub stays live until the ADO path passes the gates; then it is retired (Phase 4).

## Why

Company code and knowledge live in Azure DevOps. The upstream design assumes GitHub: the agent roster, the llm-wiki, project repos, and short-lived GitHub App tokens. For this estate to work on real company projects (and be compared fairly with v1), its repos and credentials must live on ADO.

## What does not change

- The architecture's rules: CoS proposes, the owner approves, the gateway is the only door, executors run in ephemeral containers, and the CoS holds no write credential.
- The broker, Temporal, lifecycle, Hindsight, the llm-proxy and the model route.
- Git itself. ADO repos are plain git over HTTPS, so clones and pushes work the same once the URL and credential format change.

## What changes (inventory from `git grep`, 2026-12-09)

| Area | File(s) | GitHub-specific today | ADO change |
|---|---|---|---|
| Repo URLs | `m5/compose.yaml` (`AGENT_LIST_REPO`), `m5/install.sh`, `m4/install.sh`, `m3/m3.env.example`, `m3/tests/boot-time.sh`, `m1-cos/install.sh` | `https://github.com/<owner>/<repo>` | `https://dev.azure.com/<org>/<project>/_git/<repo>` as config vars (`GIT_HOST_BASE`) |
| Manager clone URL | `services/manager/main.go` (~L217–222) | Rewrites `git@github.com:` and injects `x-access-token:<tok>@github.com` | Host-neutral: keep the URL, pass the token as an HTTP auth header instead of in the URL |
| Token minting | `m3/issue-token.sh`, `services/lifecycle/internal/service/service.go` (~L144–173) | GitHub App JWT → 1 h installation token, read and write variants | Token provider switch: `github-app` (kept for rollback) / `ado-pat` / `ado-entra` (Entra service principal, client-credentials, ~1 h token) |
| Executor entrypoints | `m3/hermes-ephemeral/entrypoint.sh`, `m3/claude-coder/entrypoint.sh` | `x-access-token:` in the clone URL; env `GITHUB_TOKEN` / `GITHUB_READ_TOKEN` | `git -c http.extraHeader="Authorization: Basic|Bearer …"`; neutral env names (`GIT_READ_TOKEN`, `GIT_WRITE_TOKEN`), old names accepted |
| CoS | `m1-cos/stage-repo-read-token.sh`, `m1-cos/install.sh` (denial list) | `https://<user>:<pat>@github.com` in `git-credentials` | `https://<user>:<pat>@dev.azure.com` (read-only); denial list gains the new names |
| Gates | `m3/install.sh` §1 (`github_side`), `m5/install.sh` (token scope probes on `api.github.com`, F1/F2 `block_github_443`) | GitHub API probes and a GitHub-only egress block | ADO REST probes (in-scope 200 / out-of-scope 401–404 / write denied); F1/F2 block `dev.azure.com` |
| Tests | `services/manager/message_test.go`, `services/topic-bridge/cmd/adapter/adapter_test.go` | GitHub URLs in fixtures | Add ADO URL cases |

No code path opens GitHub pull requests: executors push a branch. On ADO that branch shows up in Repos → Branches, and the owner opens the PR (same as today).

## Credentials (decision needed)

| Option | How | Pros | Cons |
|---|---|---|---|
| **A. PATs (POC start)** | Owner creates two ADO PATs: **read** (Code: Read) for CoS, manager and Hermes executors; **write** (Code: Read & Write) for the coder executor. Org-scoped to the one ADO org, shortest expiry policy allows | Works today, no admin needed | Tied to the owner's user; static; must be renewed |
| **B. Entra service principals (target)** | Two app registrations (reader, writer) added to the ADO org with Basic access; repo permissions set per identity; lifecycle mints ~1 h tokens per spawn (like the GitHub App today) | Self-renewing, not tied to a person, matches the upstream design | Needs Entra and ADO org admin rights |

Recommendation: start with A to prove the path, then move to B before anything beyond the POC. Either way the read and write separation is enforced by **ADO permissions on separate identities/tokens**, and gate checks prove it (write with the read token must fail).

## Phases

0. **Owner prerequisites** (below).
1. **Repos on ADO:** create `agent-roster` and `llm-wiki` in the ADO project and push full history from GitHub; create `v1-knowledge-import` (v1 Weaviate export + files) for the CoS triage job. The PCCA repo stays where it is; the read and write tokens are granted on it.
2. **Code:** make host and credential handling neutral (table above), with `GIT_PROVIDER=github|ado`, default `github`, so rollback is a config switch. Unit tests are extended.
3. **Re-gate on ADO:** M3 B-gates (token scope matrix, executor clone and push), M5 E2E + F1/F2, S6 assertion 6, `m1-cos --gate`, contract tests. Every result recorded here and in the register.
4. **Retire GitHub** (only after Phase 3 is green and the owner says so): revoke the fine-grained PAT and the GitHub App (5924110), remove GitHub secrets from the VMs, archive the GitHub repos the owner created for this estate (`SergioMEsteves/*` only; nothing in repos the owner doesn't own).

## Owner prerequisites (Phase 0)

1. ADO organization URL and the project the estate should use (an existing one or a new one, e.g. `ephemeral-agents`), and whether the owner can create repos in it.
2. The PCCA repo URL(s) the agents should work on.
3. Two PATs (option A) saved by the owner, never pasted into chat:
   - `~/secrets/ado-read.pat`: Code (Read)
   - `~/secrets/ado-write.pat`: Code (Read & Write)
4. Confirmation that sending company code and v1 knowledge through the current model provider (Abacus, via the llm-proxy) is allowed.

## Rollback

`GIT_PROVIDER=github` + the existing GitHub secrets (kept until Phase 4). The GitHub-based estate state at commit `c4f2adc` is the reference.

## Progress log

### 2026-12-10
- ADO org `pccarx`, project **ditb-test** (owner choice). Tokens `ADO-read.token` (Code: Read) and `ADO-write.token` (Code: Read, write & manage) in the owner's secrets; the owner was granted Create repository on ditb-test.
- Repos created: `agent-roster`, `llm-wiki` (mirrored from GitHub with full history, ref sets identical), `v1-knowledge-import` (empty, for the v1 export), `ea-demo-repo` (sandbox project repo, README only).
- Read/write split proven on ADO: read token push refused; write token push OK.
- ADO quirk: repo URLs must NOT end in `.git` (TF401019). Manager adds `.git` only for github.com.
- Code: `services/manager/main.go` host-neutral clone URL (+ unit test); `services/lifecycle` static `GIT_WRITE_TOKEN` before the App fallback; `cos-entrypoint.sh` wiki URL overridable; `m1-cos/install.sh` `GIT_BASE`; `stage-repo-read-token.sh` `GIT_CRED_HOST`/`GIT_CRED_USER`.
- Env staged by `local/d35-stage-ado.sh` (values via stdin, backups `*.bak-d35-20261210T152827Z`): vm-xb `m3.env` (wiki URL, URL prefix, read token for roster + wiki, write token); vm-xa `m5/.env` (`AGENT_LIST_REPO`, read token, `REPO_TARGET=repos/ea-demo-repo`); CoS `git-credentials` (dev.azure.com) and roster re-cloned from ADO (old copy `roster.bak-d35-*`).
- Images: lifecycle/worker + manager rebuilt, S2 9/9 digest gate PASS; redeployed by `local/d35-redeploy.sh`. CoS self-report: agent_repo/llm-wiki/hindsight true; wiki origin is ADO.

- **ADO gate PASS** (`local/d35-ado-gate.sh`, evidence `m0/evidence/d35-ado-gate-20261210-153*.txt`):
  - G1 hermes executor: roster + llm-wiki hydrated from ADO (self-report `agent_repo:true`, wiki origin ADO), workflow complete.
  - G2 coder executor: branch `task/d35c-153802` (adds HELLO.md) pushed to `ditb-test/ea-demo-repo`.
  - G3 read token push refused. 0 orphan containers.
- Not yet re-run on ADO: full M5 E2E + F1/F2 (the F1/F2 egress block still targets github.com), `m1-cos --gate`, contract tests.

### Rollback
Restore the `*.bak-d35-*` env files and `cos-entrypoint.sh.bak-d35`, move `roster.bak-d35-*` back, recreate lifecycle/worker/manager/cos. The GitHub App and repos remain untouched until Phase 4.
