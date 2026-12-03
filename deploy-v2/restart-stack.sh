#!/usr/bin/env bash
# restart-stack.sh — post-reboot bring-up for the execution host, in dependency order.
# Companion to version 2/book/ch14 §14.8 ("After a reboot") and ledger lesson L11 ("a reboot
# is not a redeploy"): each compose project restarts independently, and components
# that resolve others by name crash-loop until the named service exists.
#
# Usage:  bash deploy-v2/restart-stack.sh [VM_XB]
#   VM_XB  ssh target of the execution host (from deploy-v2/m0/hosts.env; default env VM_XB)
#
# Order (Chapter 14 §14.8, with the broker FIRST — ledger lessons from the
# 2026-12-03 bring-up: the broker compose was not in the restart path at all;
# temporal can race a cold postgres ("the database system is starting up") —
# re-run once postgres is healthy, compose up is convergent):
#   0. Broker                    (deploy-v2/m0/rabbitmq) — everything resolves it by name
#   1. Workflow engine + store   (deploy-v2/m0/temporal) — its own postgres included
#   2. Worker + lifecycle        (deploy-v2/m2)
#   3. Message bridge            (deploy-v2/m1) — consumes, so it starts after the broker
#   4. Dashboards + proxy        (UI stack; llm-proxy) — consumers, not dependencies
# Then a one-pass verification: containers Up, broker queues visible with
# consumers, worker registered.
#
# Engine rule (ledger): rootless podman on the execution host MUST run in a
# LOGIN shell as poc — `sudo -u poc -i bash -c 'cd <dir> && podman compose …'`.
# A bare `sudo -u poc` inherits the caller's HOME/cwd (poc cannot read them →
# "cannot chdir"), and `-i` alone resets cwd to poc's HOME (compose finds no
# file) — so the cd must ride INSIDE the login shell, never outside it.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_XB="${1:-${VM_XB:-}}"
# hosts.env is the canonical host map — auto-load it if present (it also
# carries ENGINE, the container-engine choice: podman = rootless Podman on
# the execution host).
if [ -f "$HERE/m0/hosts.env" ]; then set -a; . "$HERE/m0/hosts.env"; set +a; fi
ENGINE="${ENGINE:-docker}"
if [ -z "$VM_XB" ]; then
  echo "usage: $0 <execution-host ssh target>   (or export VM_XB)" >&2
  exit 2
fi

step() { printf '\n== %s ==\n' "$*"; }

# run_compose <dir-on-execution-host> [args...] — engine-aware compose up.
run_compose() {
  local dir="$1"; shift
  if [ "$ENGINE" = "podman" ]; then
    ssh "$VM_XB" "sudo -u poc -i bash -c 'cd $dir && podman compose up -d $*'"
  else
    ssh "$VM_XB" "cd $dir && docker compose up -d $*"
  fi
}

step "0/5 broker (deploy-v2/m0/rabbitmq)"
run_compose /opt/ea/deploy-v2/m0/rabbitmq

step "1/5 workflow engine + store (deploy-v2/m0/temporal)"
run_compose /opt/ea/deploy-v2/m0/temporal

step "2/5 worker + lifecycle (deploy-v2/m2)"
run_compose /opt/ea/deploy-v2/m2

step "3/5 message bridge (deploy-v2/m1)"
run_compose /opt/ea/deploy-v2/m1

step "4/5 dashboards + proxy"
# Temporal UI lives in the operator's UI stack on the execution host; the
# request-translation proxy is a standalone container bind-mounting its source
# from the repository copy (ledger L3: nothing a container mounts may live
# outside source control). Start both if present; skip gracefully if absent.
if [ "$ENGINE" = "podman" ]; then
  ssh "$VM_XB" "sudo -u poc -i bash -c 'if [ -d ~/temporal-agent-stack ]; then cd ~/temporal-agent-stack && podman compose up -d --no-deps temporal-ui || true; fi; podman start llm-proxy 2>/dev/null || true; echo dashboards-done'"
else
  ssh "$VM_XB" "if [ -d ~/temporal-agent-stack ]; then (cd ~/temporal-agent-stack && docker compose up -d --no-deps temporal-ui) || true; fi; docker start llm-proxy 2>/dev/null || true; echo dashboards-done"
fi

step "verify"
if [ "$ENGINE" = "podman" ]; then
  ssh "$VM_XB" 'sudo -u poc -i bash -c "set -e; echo -- containers --; podman ps --format \"{{.Names}}\t{{.Status}}\" | sort; echo -- broker-queues --; podman exec ea-m0-rabbitmq-rabbitmq-1 rabbitmqctl list_queues name consumers 2>/dev/null | grep -E \"^name|^ea-tasks\"; echo -- worker --; podman logs ea-m2-worker-1 2>&1 | grep -q \"Started Worker\" && echo worker-registered || { echo worker-NOT-registered; exit 1; }"'
else
  ssh "$VM_XB" 'set -e; echo "-- containers --"; docker ps --format "{{.Names}}\t{{.Status}}" | sort; echo "-- broker-queues --"; docker exec ea-m0-rabbitmq-rabbitmq-1 rabbitmqctl list_queues name consumers 2>/dev/null | grep -E "^name|^ea-tasks"; echo "-- worker --"; docker logs ea-m2-worker-1 2>&1 | grep -q "Started Worker" && echo worker-registered || { echo worker-NOT-registered; exit 1; }'
fi
rc=$?
[ $rc -eq 0 ] || { echo "VERIFY FAILED (exit $rc)" >&2; exit $rc; }
step "RESTART_STACK_OK"
