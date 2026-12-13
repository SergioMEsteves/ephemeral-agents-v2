#!/usr/bin/env bash
# =============================================================================
# build-project-toolchain.sh — ADR-0014 D-tool-baked / D-tool-pin: the
# onboarding/image-build step for a project's declared executor toolchains.
#
# Consumes the stamped repo's project.yaml `toolchains:` list (ADR-0007
# onboarding surface, OQ-T1 ruling: a LIST from day one) GENERERICALLY —
# every field is a declarative string; no language name ever reaches this
# code. For each declared block it:
#
#   1. validates the manifest through the manager's real validator
#      (project-template/validate-scaffold.py — check_toolchains enforces
#      the same rules the manager's toolchain.go re-checks at boot). A
#      malformed block fails HERE, deterministically, before anything is
#      built or projected;
#   2. renders a Dockerfile that is FROM the base coder image
#      (ea/claude-coder — node:22-slim + git + the pinned Claude Code CLI;
#      the base image is NEVER mutated) and installs ONLY the declared
#      packages as an apt layer (pinned versions where the manifest's
#      package strings carry them — apt `pkg=version` passes through
#      verbatim);
#   3. tags the layer per the ADR-0006 semver convention as a project-scoped
#      coder tag:  ea/<project>-coder:<toolchain-version>    (single block)
#                  ea/<project>-<n>-coder:<toolchain-version>  (block n)
#      built/loaded the same way deploy-v2/m3/install.sh loads executors:
#      docker build ... | docker save ... | ssh $VM_XB <engine> load;
#   4. projects the validated blocks as COMPACT JSON into the manager's env
#      file as EA_TOOLCHAIN_JSON — the exact shape
#      services/manager/toolchain.go ParseToolchainEnv decodes at manager
#      boot ({version, lint?, build, test} per block). The docker env-file
#      contract is one entry per line, so the projection is one line.
#
# Declared gate commands appear in the rendered Dockerfile as provenance
# comments only — the executable gate is the manager-bound JSON.
#
# Usage:
#   build-project-toolchain.sh <stamped-repo-root> [--project <name>]
#                              [--vm-xb <alias>] [--check-only] [--no-load]
#                              [--env-file <path>] [--render-dir <dir>]
#
#   --check-only   dry-run: validate + render Dockerfile(s) + the env line
#                  to the render dir; NO docker build, NO env write —
#                  mirrors m3/install.sh --check-only semantics
#   --no-load      build + tag locally; skip the docker save | ssh load
#   --env-file     where the EA_TOOLCHAIN_JSON line lands. Default:
#                  deploy-v2/project/xa/.env.toolchain (0600; gitignored
#                  pattern). The manager container's compose environment
#                  interpolates its env from the staged .env on the
#                  project's VM_XA — merge this line there (deploy-v2/
#                  project/xa/install.sh §2's merge-never-clobber contract;
#                  staged keys win, so onboarding is the stager).
#   --project      project name override (default: read from project.yaml)
#   --render-dir   where Dockerfile.N + blocks.json land (default: the
#                  onboarding evidence dir)
#
# Version pins (D-tool-pin / ADR-0006): each toolchain version MUST be
# MAJOR.MINOR.PATCH — the tag is produced by the ADR-0006 refresh path, and
# every build records the pin in deploy-v2/images/versions.env
# (gitignored runtime state) as EA_TOOLCHAIN_<PROJECT>_<n>_VERSION=<v> for
# the ea-img-check per-project probe extension.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VALIDATOR="$REPO_ROOT/project-template/validate-scaffold.py"
EVDIR="$SCRIPT_DIR/evidence"
mkdir -p "$EVDIR"

usage() { sed -n '2,58p' "${BASH_SOURCE[0]}"; exit 2; }

REPO="" ; PROJECT="" ; VM_XB="${VM_XB:-vm-xb}"
CHECK_ONLY=0 ; NO_LOAD=0
ENV_FILE="$REPO_ROOT/deploy-v2/project/xa/.env.toolchain"
RENDER_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --project)    PROJECT="${2:-}"; shift 2 ;;
    --vm-xb)      VM_XB="${2:-}"; shift 2 ;;
    --env-file)   ENV_FILE="${2:-}"; shift 2 ;;
    --render-dir) RENDER_DIR="${2:-}"; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    --no-load)    NO_LOAD=1; shift ;;
    -h|--help)    usage ;;
    *) if [ -z "$REPO" ]; then REPO="$1"; shift
       else echo "unknown argument: $1" >&2; usage; fi ;;
  esac
done
[ -n "$REPO" ] || usage
[ -f "$REPO/project.yaml" ] || { echo "FAIL: no project.yaml in $REPO (pass the stamped repo root)" >&2; exit 1; }
[ -f "$VALIDATOR" ] || { echo "FAIL: validator missing at $VALIDATOR" >&2; exit 1; }
RENDER_DIR="${RENDER_DIR:-$EVDIR/render-$(basename "$REPO")}"
mkdir -p "$RENDER_DIR"

ENGINE="${ENGINE:-docker}"
LOG="$EVDIR/toolchain-$(basename "$REPO")-$(date -u +%Y%m%dT%H%M%SZ).log"
[ "$CHECK_ONLY" = 1 ] || exec > >(tee -a "$LOG") 2>&1
log()  { printf '[toolchain %s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die()  { log "FAIL: $*"; exit 1; }

# ---------------------------------------------------------------- step 1 — gate
# The REAL validator, not a shape copy: check_toolchains enforces the same
# manifest rules the manager's toolchain.go re-checks (pinned version
# D-tool-pin, non-empty packages, required build/test, lint optional per
# OQ-T3 warn-only).
log "step 1 — validate manifest via validate-scaffold.py ($REPO)"
python3 "$VALIDATOR" "$REPO" || die "manifest invalid — fix project.yaml (nothing built, nothing projected)"

# ------------------------------------------------- step 2 — render + project
# Generic on purpose: python loads the SAME parser + checker the manager's
# manifest rules use (parse_manifest / check_toolchains), then emits one
# Dockerfile per block plus blocks.json (tag + dockerfile + version). The
# EA_TOOLCHAIN_JSON projection is the compact {version, lint?, build, test}
# shape — exactly what ParseToolchainEnv decodes.
log "step 2 — render toolchain Dockerfile(s) + EA_TOOLCHAIN_JSON ($RENDER_DIR)"
export EA_VALIDATOR="$VALIDATOR"
RENDER_RC=0
python3 - "$REPO" "$RENDER_DIR" "$ENV_FILE" "$CHECK_ONLY" "$PROJECT" <<'PY' || RENDER_RC=1
import importlib.util, json, os, re, sys

repo, outdir, env_file, check_only, project = sys.argv[1:6]
check_only = check_only == "1"

spec = importlib.util.spec_from_file_location("validate_scaffold",
    os.environ["EA_VALIDATOR"])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

data, err = mod.parse_manifest(
    open(os.path.join(repo, "project.yaml"), encoding="utf-8").read())
if err or not isinstance(data, dict):
    sys.exit("FAIL: project.yaml does not parse: %s" % (err or "not a mapping"))
project = (project or str(data.get("project") or "").strip())
if not project:
    sys.exit("FAIL: project.yaml 'project' missing — cannot scope the image tag")
failures = []
mod.check_toolchains(data, failures)
if failures:
    for f in failures:
        print("FAIL: " + f, file=sys.stderr)
    sys.exit(1)

if not re.fullmatch(r"[a-z0-9][a-z0-9_.-]*", project):
    sys.exit("FAIL: project name %r renders an invalid image name" % project)

toolchains = data.get("toolchains") or []
if not toolchains:
    print("(no toolchains declared — no layer baked, base coder image used as-is)")
    sys.exit(0)

blocks = []
for i, tc in enumerate(toolchains):
    version = tc["version"].strip()
    packages = [p.strip() for p in tc["packages"]]
    build = tc["commands"]["build"].strip()
    test = tc["commands"]["test"].strip()
    lint = (tc["commands"].get("lint") or "").strip()
    for label, cmd in (("build", build), ("test", test), ("lint", lint)):
        if "\n" in cmd:
            sys.exit("FAIL: toolchains[%d] command %s contains a newline — the docker env-file contract forbids it" % (i, label))
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        sys.exit("FAIL: toolchains[%d].version %r is not MAJOR.MINOR.PATCH — ADR-0006 semver tag required (D-tool-pin)" % (i, version))
    tag = ("ea/%s-coder:%s" % (project, version) if len(toolchains) == 1
           else "ea/%s-%d-coder:%s" % (project, i, version))
    dockerfile = "\n".join([
        "# GENERATED by deploy-v2/build-project-toolchain.sh — ADR-0014 D-tool-baked.",
        "# Project-scoped toolchain layer OVER the base coder image (never mutated).",
        "# Block %d — version pin %s (D-tool-pin). Declared gate commands appear as"
        % (i, version),
        "# provenance comments; the executable gate is the manager-bound",
        "# EA_TOOLCHAIN_JSON, run per task by the coder entrypoint.",
        "ARG BASE_CODER_TAG=1.0.0",
        "FROM ea/claude-coder:${BASE_CODER_TAG}",
        "# declarative package list (project.yaml toolchains[%d].packages — opaque"
        % i,
        "# strings; pinned versions pass through as apt pkg=version):",
        "RUN apt-get update \\",
        " && apt-get install -y --no-install-recommends %s \\" % " ".join(packages),
        " && rm -rf /var/lib/apt/lists/*",
        "# declared gate commands (executed per task by the coder entrypoint):",
        "#   build: %s" % build.replace("\n", " "),
        "#   test:  %s" % test.replace("\n", " "),
        "#   lint:  %s   (warn-only at the gate — OQ-T3)"
        % (lint if lint else "(absent — the gate skips it)"),
        "",
    ])
    dpath = os.path.join(outdir, "Dockerfile.%d" % i)
    if not check_only:
        with open(dpath, "w", encoding="utf-8") as fh:
            fh.write(dockerfile)
    else:
        with open(dpath + ".preview", "w", encoding="utf-8") as fh:
            fh.write(dockerfile)
    blocks.append({"project": project, "tag": tag, "dockerfile": dpath, "version": version,
                   "packages": packages, "build": build, "test": test, "lint": lint})

blocks_full = [{"version": b["version"], **({"lint": b["lint"]} if b["lint"] else {}),
                "build": b["build"], "test": b["test"]} for b in blocks]

# the manager's env projection: {version, lint?, build, test} — exactly the
# shape services/manager/toolchain.go ParseToolchainEnv decodes. One line.
proj = [{"version": b["version"], **({"lint": b["lint"]} if b["lint"] else {}),
         "build": b["build"], "test": b["test"]} for b in blocks]
env_line = "EA_TOOLCHAIN_JSON=" + json.dumps(blocks_full, separators=(",", ":"))
print(env_line)
if not check_only:
    os.makedirs(os.path.dirname(env_file) or ".", exist_ok=True)
    existing = ""
    if os.path.isfile(env_file):
        with open(env_file, encoding="utf-8") as fh:
            existing = fh.read()
    # merge-never-clobber: replace only our key, preserve every other line
    with open(env_file + ".toolchain.tmp", "w", encoding="utf-8") as fh:
        for line in existing.splitlines():
            if not line.startswith("EA_TOOLCHAIN_JSON="):
                fh.write(line + "\n")
        fh.write(env_line + "\n")
    os.replace(env_file + ".toolchain.tmp", env_file)
    os.chmod(env_file, 0o600)
    print("(env line merged into %s — other keys preserved, mode 0600)" % env_file)
else:
    print("(check-only: env line printed, not written)")
with open(os.path.join(outdir, "blocks.json"), "w", encoding="utf-8") as fh:
    json.dump(blocks, fh)
print("OK: %d toolchain block(s) rendered" % len(blocks))
PY
[ "$RENDER_RC" = 0 ] || die "render failed (see FAIL lines above)"
if [ "$CHECK_ONLY" = 1 ]; then
  log "check-only: complete (validated; rendered; nothing built, nothing projected)"
  exit 0
fi

# ---------------------------------------------------------------- step 3 — build
log "step 3 — build the project-scoped toolchain image(s) over the base coder (base never mutated)"
PROJECT="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[0]["project"])' "$RENDER_DIR/blocks.json")"
TAGS="$(python3 -c 'import json,sys; print("\n".join(b["tag"] for b in json.load(open(sys.argv[1]))))' "$RENDER_DIR/blocks.json")"
i=0
while IFS= read -r TAG; do
  DF="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[int(sys.argv[2])]["dockerfile"])' "$RENDER_DIR/blocks.json" "$i")"
  [ -f "$DF" ] || die "rendered Dockerfile missing: $DF"
  log "  $ENGINE build -t $TAG"
  "$ENGINE" build -f "$DF" --build-arg BASE_CODER_TAG="${BASE_CODER_TAG:-1.0.0}" \
    -t "$TAG" "$RENDER_DIR" || die "docker build failed for $TAG"
  # D-tool-pin: record the pin where the ADR-0006 refresh path reads it
  printf 'EA_TOOLCHAIN_%s_%d_VERSION=%s\n' \
    "$(echo "$PROJECT" | tr 'a-z.-' 'A-Z___')" "$i" "${TAG##*:}" \
    >> "$REPO_ROOT/deploy-v2/images/versions.env"
  i=$((i + 1))
done <<< "$TAGS"

# ---------------------------------------------------------------- step 4 — load
if [ "$NO_LOAD" = 0 ]; then
  log "step 4 — load image(s) onto $VM_XB (docker save | ssh load — m3/install.sh §2 pattern)"
  "$ENGINE" save $TAGS | ssh "$VM_XB" "$ENGINE load" || die "image load failed"
fi
VM_XA="${VM_XA:-vm-xa}"
log "OK — toolchain layer(s) baked; EA_TOOLCHAIN_JSON projected into $ENV_FILE"
log "NEXT (HITL, one-time per project): merge the EA_TOOLCHAIN_JSON line from"
log "  $ENV_FILE into the staged .env on $VM_XA (merge-never-clobber),"
log "  then 'docker compose up -d' the XA stack so ParseToolchainEnv binds it at boot."
