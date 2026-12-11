#!/usr/bin/env bash
# D-40 acceptance: executor selection + priority through the gateway.
# Runs from the laptop (git-bash) or ea-ws. Synthetic briefs only. Never prints secrets.
#  T1 reject: bad executor / bad priority / unknown field -> HTTP 400 at the gateway
#  T2 executor=coder via gateway -> lifecycle spawns ea/claude-coder; report success, task/<id> branch
#  T3 executor=hermes explicit -> hermes image, AGENT START marker in task log
#  T4 priority: with the cap temporarily at 1, a blocker + low + high are queued;
#     high must start before low (Temporal StartTime order)
set -uo pipefail
GW=${GW:-http://192.168.1.212:8083}; XB=${XB:-poc@192.168.1.211}
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/1001 podman'
CAP=${EA_MAX_CONCURRENT_TASKS_RESTORE:-5}
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }; ko(){ echo "FAIL $*"; fail=$((fail+1)); }
AGENT=ephemeral-org/eph-backend-engineer
post(){ curl -s -o /tmp/d40.out -w '%{http_code}' -X POST "$GW/" -H 'content-type: application/json' --data-binary "$1"; }
jget(){ python3 -c "import json,sys;print(json.load(open('/tmp/d40.out')).get('$1',''))" 2>/dev/null; }
wait_report(){ local t=$1 n=${2:-90}; for i in $(seq 1 $n); do c=$(curl -s -o /tmp/d40.rep -w '%{http_code}' "$GW/gateway/reports/$t"); [ "$c" = 200 ] && { python3 -c "import json;print(json.load(open('/tmp/d40.rep'))['status'])"; return; }; sleep 10; done; echo none; }
# DOCKER_RUN spans several log lines: take the range up to the spawn event
image_of(){ ssh "$XB" "$P logs --since 30m ea-m2-lifecycle-1 2>&1 | sed -n '/DOCKER_RUN.*--name ea-$1 /,/msg.:.spawn/p' | grep -oE 'ea/(hermes-ephemeral|claude-coder|executor-stub)' | head -1"; }

echo "== T1 gateway rejects"
[ "$(post '{"title":"t","agent_capability":"'$AGENT'","task_brief":"b","executor":"root"}')" = 400 ] && ok "T1a bad executor 400" || ko "T1a bad executor: $(cat /tmp/d40.out)"
[ "$(post '{"title":"t","agent_capability":"'$AGENT'","task_brief":"b","priority":"urgent"}')" = 400 ] && ok "T1b bad priority 400" || ko "T1b bad priority: $(cat /tmp/d40.out)"
[ "$(post '{"title":"t","agent_capability":"'$AGENT'","task_brief":"b","executer":"coder"}')" = 400 ] && ok "T1c unknown field 400" || ko "T1c unknown field: $(cat /tmp/d40.out)"

if [ "${SKIP_EXEC:-0}" != 1 ]; then
echo "== T2 executor=coder"
c=$(post '{"title":"D-40 coder selection","agent_capability":"'$AGENT'","priority":"normal","executor":"coder","ttl_s":900,"task_brief":"In the repository, create docs/d40-executor-check.md containing one line: executor selection via gateway works. Commit it."}')
T2=$(jget task_id); echo "  http=$c task=$T2 executor=$(jget executor)"
echo "== T3 executor=hermes (explicit)"
c=$(post '{"title":"D-40 hermes selection","agent_capability":"'$AGENT'","priority":"normal","executor":"hermes","ttl_s":600,"task_brief":"Reply with exactly one line: hermes executor selected via gateway."}')
T3=$(jget task_id); echo "  http=$c task=$T3 executor=$(jget executor)"
s2=$(wait_report "$T2"); s3=$(wait_report "$T3")
i2=$(image_of "$T2"); i3=$(image_of "$T3")
[ "$s2" = success ] && [ "$i2" = ea/claude-coder ] && ok "T2 coder: report=$s2 image=$i2 artifact=$(python3 -c "import json;print(json.load(open('/tmp/d40.rep')).get('artifact',''))" 2>/dev/null)" || ko "T2 coder: report=$s2 image=$i2"
curl -s "$GW/gateway/reports/$T2" > /tmp/d40.t2; echo "  T2 report: $(tr -d '\n' < /tmp/d40.t2 | cut -c1-300)"
[ "$s3" = success ] && [ "$i3" = ea/hermes-ephemeral ] && ssh "$XB" "grep -q 'AGENT END.*rc=0' /var/ea/tasks/$T3.log" && ok "T3 hermes: report=$s3 image=$i3 agent rc=0" || ko "T3 hermes: report=$s3 image=$i3"
fi

if [ "${SKIP_PRIO:-0}" != 1 ]; then
echo "== T4 priority ordering (cap temporarily 1)"
ssh "$XB" "cd /opt/ea/deploy-v2/m1 && sudo -u poc env XDG_RUNTIME_DIR=/run/user/1001 EA_MAX_CONCURRENT_TASKS=1 podman compose up -d --force-recreate topic-bridge >/dev/null 2>&1"; sleep 8; ssh "$XB" "$P logs --since 1m ea-m1-topic-bridge-1 2>&1 | grep 'concurrency cap'"
post '{"title":"D-40 blocker","agent_capability":"'$AGENT'","priority":"normal","executor":"hermes","ttl_s":600,"task_brief":"Run the shell command: sleep 45. Then reply with one line: blocker done."}' >/dev/null; TB=$(jget task_id)
sleep 6
post '{"title":"D-40 low","agent_capability":"'$AGENT'","priority":"low","executor":"hermes","ttl_s":600,"task_brief":"Reply with one line: low done."}' >/dev/null; TL=$(jget task_id)
sleep 2
post '{"title":"D-40 high","agent_capability":"'$AGENT'","priority":"high","executor":"hermes","ttl_s":600,"task_brief":"Reply with one line: high done."}' >/dev/null; TH=$(jget task_id)
echo "  blocker=$TB low=$TL high=$TH"
sb=$(wait_report "$TB"); sh=$(wait_report "$TH"); sl=$(wait_report "$TL")
st(){ ssh "$XB" "$P exec ea-m0-temporal-temporal-1 sh -c 'temporal workflow describe --address \$(hostname -i | cut -d\" \" -f1):7233 -w $1 -o json' 2>/dev/null" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['workflowExecutionInfo']['startTime'])"; }
tb=$(st "$TB"); th=$(st "$TH"); tl=$(st "$TL")
echo "  start: blocker=$tb high=$th low=$tl  reports: $sb/$sh/$sl"
[[ "$th" < "$tl" ]] && [[ "$tb" < "$th" ]] && ok "T4 high started before low (both queued behind blocker)" || ko "T4 order wrong"
ssh "$XB" "$P logs --since 10m ea-m1-topic-bridge-1 2>&1 | grep 'concurrency gate' | tail -4"
ssh "$XB" "cd /opt/ea/deploy-v2/m1 && sudo -u poc env XDG_RUNTIME_DIR=/run/user/1001 EA_MAX_CONCURRENT_TASKS=$CAP podman compose up -d --force-recreate topic-bridge >/dev/null 2>&1 && sleep 5 && $P logs --since 1m ea-m1-topic-bridge-1 2>&1 | grep 'concurrency cap'"
fi
echo "== D-40 acceptance: $pass pass, $fail fail"; [ $fail = 0 ]
