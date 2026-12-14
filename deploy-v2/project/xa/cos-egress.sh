#!/bin/bash
# ea-cos-egress.sh — CoS container egress allow-list on the project pair's Xa
# (estate D-37 containment, parameterized for the ADR-0004 project role).
# Values from /usr/local/etc/ea-cos-egress.env (written by xa/install.sh).
# Allowed from the xa compose network: established, Xb llm-proxy/broker (9999, 5672),
# Hindsight, registry :5000, and the public internet. Every other private range is
# dropped (rate-limited LOG first). Intra-network traffic (CoS -> gateway) is untouched.
set -euo pipefail
[ -r /usr/local/etc/ea-cos-egress.env ] && . /usr/local/etc/ea-cos-egress.env
NET="${EA_NET:?EA_NET (docker network name) required}"
SUBNET="$(docker network inspect "$NET" --format '{{(index .IPAM.Config 0).Subnet}}')"
CHAIN=EA-COS-EGRESS
iptables -N "$CHAIN" 2>/dev/null || iptables -F "$CHAIN"
iptables -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A "$CHAIN" -d "$SUBNET" -j RETURN
iptables -A "$CHAIN" -d "${XB:?}" -p tcp -m multiport --dports 9999,5672 -j RETURN
iptables -A "$CHAIN" -d "${HINDSIGHT:?}" -p tcp --dport "${HINDSIGHT_PORT:-8081}" -j RETURN
iptables -A "$CHAIN" -d "${REGISTRY:?}" -p tcp --dport 5000 -j RETURN
for r in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16; do
  iptables -A "$CHAIN" -d "$r" -j LOG --log-prefix "ea-cos-egress-drop " --log-level 4 -m limit --limit 6/min
  iptables -A "$CHAIN" -d "$r" -j DROP
done
iptables -A "$CHAIN" -j RETURN
iptables -C DOCKER-USER -s "$SUBNET" -j "$CHAIN" 2>/dev/null || iptables -I DOCKER-USER 1 -s "$SUBNET" -j "$CHAIN"
echo "ea-cos-egress applied: $NET $SUBNET -> $CHAIN"
