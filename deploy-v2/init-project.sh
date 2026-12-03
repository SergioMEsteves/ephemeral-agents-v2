#!/usr/bin/env bash
# init-project.sh — stamp the project scaffold into a new repo
# (ADR-0007 D-init; declared-configuration pattern, same as
# inputs.yaml + render-inputs.py). One command, no improvisation.
#
# Usage:
#   init-project.sh <target-dir> <project-name> [--type code|legal|business|research|custom]
#                   [--git] [--force] [--check-only]
#
#   <target-dir>    where the new project repo is stamped (must be empty
#                   or nonexistent, unless --force)
#   <project-name>  the project name; substitutes <project-name> in the
#                   scaffold (project.yaml manifest, READMEs, WORKING-STATE)
#   --type          project_type declared in the manifest; default: code
#   --git           git init + initial commit (skipped when git is absent)
#   --force         allow stamping over a non-empty target
#   --check-only    do not write anything: validate the template the way a
#                   stamp would (temp filled copy) and print what would run
#
# After stamping, the result is validated against the manager's actual
# manifest rules via project-template/validate-scaffold.py — a stamped
# repo is proven acceptable to the pipeline before you leave this command.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE_DIR="${SCRIPT_DIR}/../project-template"
VALIDATOR="${TEMPLATE_DIR}/validate-scaffold.py"

usage() { sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 2; }

TARGET=""
PROJECT_NAME=""
PROJECT_TYPE="code"
DO_GIT=0
FORCE=0
CHECK_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --type)       PROJECT_TYPE="${2:-}"; shift 2 ;;
    --git)        DO_GIT=1; shift ;;
    --force)      FORCE=1; shift ;;
    --check-only) CHECK_ONLY=1; shift ;;
    -h|--help)    usage ;;
    *)  if [ -z "$TARGET" ]; then TARGET="$1"
        elif [ -z "$PROJECT_NAME" ]; then PROJECT_NAME="$1"
        else echo "init-project.sh: unexpected argument: $1" >&2; usage
        fi; shift ;;
  esac
done

[ -n "$TARGET" ] || { echo "init-project.sh: <target-dir> required" >&2; usage; }
[ -n "$PROJECT_NAME" ] || { echo "init-project.sh: <project-name> required" >&2; usage; }
[ -d "$TEMPLATE_DIR" ] || { echo "init-project.sh: template not found at $TEMPLATE_DIR" >&2; exit 1; }
[ -f "$VALIDATOR" ] || { echo "init-project.sh: validator not found at $VALIDATOR" >&2; exit 1; }

case "$PROJECT_TYPE" in
  code|legal|business|research|custom) ;;
  *) echo "init-project.sh: --type must be code|legal|business|research|custom (got: $PROJECT_TYPE)" >&2; exit 1 ;;
esac

PYTHON="$(command -v python3 || command -v python)"

if [ "$CHECK_ONLY" -eq 1 ]; then
  echo "--check-only: no files will be written."
  echo "  template:  $TEMPLATE_DIR"
  echo "  target:    $TARGET"
  echo "  name:      $PROJECT_NAME"
  echo "  type:      $PROJECT_TYPE"
  echo "  git:       $([ "$DO_GIT" -eq 1 ] && echo yes || echo no)"
  # validate the template AS IF stamped (temp filled copy)
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  "$PYTHON" "$VALIDATOR" --self-test "$TEMPLATE_DIR"
  echo "--check-only: OK (template stamps into a valid repo)"
  exit 0
fi

# --- idempotency safety: refuse to clobber a non-empty target -----------
if [ -e "$TARGET" ]; then
  if [ ! -d "$TARGET" ]; then
    echo "init-project.sh: $TARGET exists and is not a directory" >&2; exit 1
  fi
  if [ -n "$(ls -A "$TARGET")" ] && [ "$FORCE" -ne 1 ]; then
    echo "init-project.sh: $TARGET is not empty — refusing to overwrite (use --force)" >&2
    exit 1
  fi
fi

# --- stamp ---------------------------------------------------------------
echo "Stamping $TEMPLATE_DIR -> $TARGET (name=$PROJECT_NAME type=$PROJECT_TYPE)"
mkdir -p "$TARGET"
# (the validator's self-machinery — validate-scaffold.py, __pycache__ —
#  is pipeline tooling, not project content; it does not ship in a stamp)
tar -C "$TEMPLATE_DIR" \
    --exclude='./validate-scaffold.py' \
    --exclude='./__pycache__' \
    -cf - . | tar -C "$TARGET" -xf -

# substitute placeholders (read + write in place, text-only files)
find "$TARGET" -type f -print0 | while IFS= read -r -d '' f; do
  if grep -qE '<project-(name|type)>' "$f"; then
    "$PYTHON" - "$f" "$PROJECT_NAME" "$PROJECT_TYPE" <<'PYEOF'
import sys
path, name, ptype = sys.argv[1:4]
with open(path, encoding="utf-8") as fh:
    text = fh.read()
text = text.replace("<project-name>", name).replace("<project-type>", ptype)
with open(path, "w", encoding="utf-8") as fh:
    fh.write(text)
PYEOF
  fi
done

# --- gate: the real validator, not a shape copy ---------------------------
"$PYTHON" "$VALIDATOR" "$TARGET"

# --- git, when asked and available ---------------------------------------
if [ "$DO_GIT" -eq 1 ]; then
  if command -v git >/dev/null 2>&1; then
    git -C "$TARGET" init -q
    git -C "$TARGET" add -A
    git -C "$TARGET" -c user.name="${GIT_AUTHOR_NAME:-init-project}" \
        -c user.email="${GIT_AUTHOR_EMAIL:-init-project@local}" \
        commit -q -m "Scaffold stamped by init-project.sh ($PROJECT_NAME, $PROJECT_TYPE)"
    echo "git: repository initialized with the scaffold commit."
  else
    echo "git: not available — skipping git init." >&2
  fi
fi

echo
echo "Done. Next steps:"
echo "  1. Edit $TARGET/project.yaml — set the real repo URL(s) and isolation_tier."
echo "  2. Fill WORKING-STATE.md and requirements/ from your actual project."
echo "  3. Re-validate any time: $PYTHON $VALIDATOR $TARGET"
