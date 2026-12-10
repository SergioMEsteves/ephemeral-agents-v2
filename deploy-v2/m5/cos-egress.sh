#!/usr/bin/env bash
# Estate D-37 (containment): restrict LAN egress of the ea-m5 compose network on vm-xa.
# Containers on ea-m5_default (cos, manager, gateway) may reach ONLY the estate hosts
# they need on the private ranges; all other RFC1918 destinations are dropped.
# Public internet (dev.azure.com, github.com fallback, model gateway upstream) stays open.
# Idempotent; installed as a systemd oneshot (ea-cos-egress.service) so it survives reboot.
#   allowed: 192.168.1.211 tcp 9999 (llm-proxy), 5672 (rabbitmq, manager)
#            192.168.1.213 tcp 8082 (hindsight api)
#            192.168.1.214 tcp 5000 (registry)
set -euo pipefail
NET="${EA_NET:-ea-m5_default}"
SUBNET="$(docker network inspect "$NET" --format '{{(index .IPAM.Config 0).Subnet}}')"
CHAIN=EA-COS-EGRESS
iptables -N "$CHAIN" 2>/dev/null || iptables -F "$CHAIN"
iptables -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A "$CHAIN" -d 192.168.1.211 -p tcp -m multiport --dports 9999,5672 -j RETURN
iptables -A "$CHAIN" -d 192.168.1.213 -p tcp --dport 8082 -j RETURN
iptables -A "$CHAIN" -d 192.168.1.214 -p tcp --dport 5000 -j RETURN
for r in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16; do
  iptables -A "$CHAIN" -d "$r" -j LOG --log-prefix "ea-cos-egress-drop " --log-level 4 -m limit --limit 6/min
  iptables -A "$CHAIN" -d "$r" -j DROP
done
iptables -A "$CHAIN" -j RETURN
iptables -C DOCKER-USER -s "$SUBNET" -j "$CHAIN" 2>/dev/null || iptables -I DOCKER-USER 1 -s "$SUBNET" -j "$CHAIN"
echo "ea-cos-egress applied: $SUBNET -> $CHAIN"
