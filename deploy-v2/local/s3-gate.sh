#!/usr/bin/env bash
# S3 gate (Broker + engine) — read-only except one probe message.
#  1. ea-tasks exists, durable, x-max-priority=3 (declared once; never re-declared here)
#  2. binding agent.tasks -> ea-tasks on ea.tasks.#, plus dlq/response queues
#  3. temporal + pg up, default namespace Registered
#  4. cross-VM AMQP publish vm-xa -> vm-xb:5672 lands in ea-tasks (delta >= 1)
# Password is piped vm-xb .env -> vm-xa 0600 tmp file; never printed or put in argv.
set -uo pipefail
D="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
. "$D/m0/hosts.env"
XB="${VM_XB:?}"; XA="${VM_XA:?}"
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'
[ "${ENGINE:-docker}" = podman ] || P=docker
EV="$D/m0/evidence/s3-gate-ditb-v1-$(date +%Y%m%d).txt"
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }; ko(){ echo "FAIL $*"; fail=$((fail+1)); }
rq(){ ssh "$XB" "$P exec -u rabbitmq ea-m0-rabbitmq-rabbitmq-1 rabbitmqctl -q $*"; }
depth(){ rq list_queues name messages | awk '$1=="ea-tasks"{print $2}'; }
{
echo "S3 broker+engine gate — estate ditb-v1, $(date -u +%FT%TZ), vm-xb=$XB engine=${ENGINE:-docker}"
echo "--- queues"; Q="$(rq list_queues name durable arguments)"; echo "$Q"
echo "$Q" | grep -P '^ea-tasks\ttrue\t.*"x-max-priority",3' >/dev/null && ok "1 ea-tasks durable x-max-priority=3" || ko "1 ea-tasks args"
echo "--- bindings"; B="$(rq list_bindings source_name destination_name routing_key | grep -v '^\s')"; echo "$B"
if echo "$B" | grep -P '^agent.tasks\tea-tasks\tea.tasks.#' >/dev/null && echo "$Q" | grep -q '^ea-tasks.dlq' && echo "$Q" | grep -q '^ea-tasks.response'; then
  ok "2 binding agent.tasks->ea-tasks (ea.tasks.#) + dlq + response"; else ko "2 topology"; fi
echo "--- temporal"; ssh "$XB" "$P ps --format '{{.Names}} {{.Status}}'" | grep -E 'temporal|postgres'
NS="$(ssh "$XB" "$P exec ea-m0-temporal-temporal-1 temporal operator namespace describe default" 2>&1 | grep 'NamespaceInfo.State')"
echo "$NS"; echo "$NS" | grep -q Registered && ok "3 temporal default namespace Registered" || ko "3 temporal"
echo "--- cross-VM publish $XA -> ${NETPLAN_IP_XB:-$XB}:5672"
before="$(depth)"
ssh "$XB" "grep '^RABBITMQ_PASS=' /opt/ea/deploy-v2/m0/rabbitmq/.env | cut -d= -f2-" | ssh "$XA" 'umask 077; cat > /tmp/rmq-pw'
ssh "$XA" "RMQ_HOST=${NETPLAN_IP_XB:-$XB} python3 - <<'PY'
import pika, os
pw=open('/tmp/rmq-pw').read().strip()
c=pika.BlockingConnection(pika.ConnectionParameters(host=os.environ['RMQ_HOST'],credentials=pika.PlainCredentials('ea',pw)))
c.channel().basic_publish(exchange='agent.tasks',routing_key='ea.tasks.s3-gate',body='s3-gate',properties=pika.BasicProperties(delivery_mode=2,priority=1))
c.close(); print('published')
PY"; ssh "$XA" 'rm -f /tmp/rmq-pw'
sleep 2; after="$(depth)"; echo "ea-tasks depth before=$before after=$after"
[ "$((after-before))" -ge 1 ] && ok "4 cross-VM AMQP publish landed (+$((after-before)))" || ko "4 cross-VM publish"
echo "S3 gate: $pass/4 PASS, $fail FAIL"
} 2>&1 | tee "$EV"
grep -q '^S3 gate: 4/4 PASS' "$EV"
