#!/bin/bash
# ea-egress-firewall.sh — executor egress allow-list (D-APlus-egress / H1a+H1b,
# parameterized for the project-role deployment; ADR-0004 D-deploy-roles).
# All topology values come from env (written by xb/install.sh into
# /usr/local/etc/ea-egress.env) — no hardcoded estate addresses.
# Mode 1 (docker): containers on the ea-net bridge in the DOCKER-USER chain.
# Mode 2 (podman): rootless pasta egress carries the pinned host alias
#   (containers pin it via EA_NETWORK=pasta:-o,<PODMAN_ALIAS>); the OUTPUT
#   rules below apply the same allow-list to exactly that source. Host
#   traffic from the VM's own address is untouched.
# Allow-list (both modes): intra-stack, registry :5000, Hindsight :8082,
#   llm-proxy :9999, internet TCP 80/443 (+ DNS :53 in podman mode — pasta
#   egress is host-originated and uses the host resolver path).
# Everything else drops (LAN lateral movement, other VMs, PVE host, router).
set -euo pipefail
[ -r /usr/local/etc/ea-egress.env ] && . /usr/local/etc/ea-egress.env
LAN="${LAN:-192.0.2.0/24}"
EA_NET="${EA_NET:-172.18.0.0/16}"
REGISTRY="${REGISTRY:-192.0.2.13}"
HINDSIGHT="${HINDSIGHT:-192.0.2.12}"
HINDSIGHT_PORT="${HINDSIGHT_PORT:-8081}"   # FIX-ADR0004-G26: shared/hindsight default port
BROKER="${BROKER:-192.0.2.11}"
PODMAN_SRC="${PODMAN_SRC:-192.0.2.15}"
PODMAN_IF="${PODMAN_IF:-ens18}"

# docker mode: DOCKER-USER is traversed before Docker's own rules; insert
# each rule at position 1 in REVERSE policy order so the final chain order
# is established -> intra-net -> registry -> hindsight -> llm-proxy -> internet -> DROP.
add() { iptables -C "$1" "${@:2}" 2>/dev/null || iptables -I "$1" 1 "${@:2}"; }

# FIX-ADR0004-G32: on a podman-only VM the DOCKER-USER chain does not exist; under
# set -e the first insert aborted the whole policy (podman rules never applied).
if iptables -n -L DOCKER-USER >/dev/null 2>&1; then
  # NOTE: reversed order on purpose — see comment above.
  add DOCKER-USER -s "$EA_NET" -j DROP
  add DOCKER-USER -s "$EA_NET" -p tcp -m multiport --dports 80,443 ! -d "$LAN" -j ACCEPT
  add DOCKER-USER -s "$EA_NET" -d "$BROKER" -p tcp --dport 9999 -j ACCEPT
  add DOCKER-USER -s "$EA_NET" -d "$HINDSIGHT" -p tcp --dport "$HINDSIGHT_PORT" -j ACCEPT
  add DOCKER-USER -s "$EA_NET" -d "$REGISTRY" -p tcp --dport 5000 -j ACCEPT
  add DOCKER-USER -s "$EA_NET" -d "$EA_NET" -j ACCEPT
  add DOCKER-USER -s "$EA_NET" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

fi
# podman mode: pasta user-space egress pinned to the alias (OUTPUT chain).
ip addr show dev "$PODMAN_IF" | grep -q "$PODMAN_SRC/" || ip addr add "$PODMAN_SRC/24" dev "$PODMAN_IF" 2>/dev/null || true
add OUTPUT -s "$PODMAN_SRC" -j DROP
add OUTPUT -s "$PODMAN_SRC" -p tcp -m multiport --dports 80,443 ! -d "$LAN" -j ACCEPT
add OUTPUT -s "$PODMAN_SRC" -p udp --dport 53 -j ACCEPT
add OUTPUT -s "$PODMAN_SRC" -d "$HINDSIGHT" -p tcp --dport "$HINDSIGHT_PORT" -j ACCEPT
add OUTPUT -s "$PODMAN_SRC" -d "$REGISTRY" -p tcp --dport 5000 -j ACCEPT
add OUTPUT -s "$PODMAN_SRC" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

echo "ea egress policy applied (docker DOCKER-USER + podman OUTPUT alias pin)"
