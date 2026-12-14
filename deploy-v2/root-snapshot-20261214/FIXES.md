# Root-install fixes (applied on top of upstream 887bc28)

Each entry = one minimal fix, its own commit, logged for the architect.
Everything not listed here is upstream as-is.

## F1 — project/xa + project/xb `REPO_ROOT` off by one level

- **Upstream code (since b1a9d1e, 2026-12-02):** `REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"`
  in `deploy-v2/project/xa/install.sh:44` and `deploy-v2/project/xb/install.sh:43`.
  `SCRIPT_DIR` is `deploy-v2/project/xa`, so `../..` = `deploy-v2/`, and every later
  path (`$REPO_ROOT/deploy-v2/project/hosts.env`, `$REPO_ROOT/services/...`) points at
  `deploy-v2/deploy-v2/...`.
- **Symptom:** `FAIL: deploy-v2/project/hosts.env missing (copy hosts.env.example)` before any VM contact.
- **Reference:** the sibling shared scripts get it right — `shared/hindsight/install.sh:56-57`
  (`DEPLOY_V2=$SCRIPT_DIR/../..`, `REPO_ROOT=$DEPLOY_V2/..`).
- **Fix:** `../..` → `../../..` in both files (1 line each).
- **Verified:** with the fix, xa loads hosts.env, builds gateway/manager, loads them on the
  Xa VM, stages the vault-derived .env (vault reads OK), and reaches §3 compose up;
  xb loads, verifies docker on Xb, reaches §2 image build.
