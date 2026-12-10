#!/usr/bin/env bash
# Estate D-35 ADO gate (runs inside ea-ws). Executors against Azure DevOps:
#  G1 hermes executor: roster + llm-wiki cloned from ADO (self-report sources true)
#  G2 coder executor: pushes task/<id> to ditb-test/ea-demo-repo on ADO
#  G3 read token cannot push (ADO permission split)
set -uo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2; D="$REPO/deploy-v2"; . "$D/m0/hosts.env"
export ENGINE=podman VM_XB
BASE="https://dev.azure.com/pccarx/ditb-test/_git"
EV="$D/m0/evidence/d35-ado-gate-$(date +%Y%m%d-%H%M).txt"
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'
say(){ echo "$*" | tee -a "$EV"; }
say "D-35 ADO gate — estate ditb-v1, $(date -u +%FT%TZ), repo host $BASE"

t1="d35h-$(date +%H%M%S)"
bash "$D/m2/tests/run-task.sh" "{\"task_id\":\"$t1\",\"executor\":\"hermes\",\"agent_ref\":\"$BASE/agent-roster#ephemeral-org/eph-backend-engineer\",\"repo_folder\":\"ephemeral-org/eph-backend-engineer\",\"task_prompt\":\"Reply with one sentence naming your role.\",\"behavioral_spec\":\"WP-C01\",\"repo_target\":\"repos/ea-demo-repo\",\"requester\":\"d35-gate\",\"ttl_s\":300}" > /tmp/$t1.log 2>&1; rc=$?
sr="$(ssh "$VM_XB" "sudo head -1 /var/ea/tasks/$t1.log 2>/dev/null")"   # self-report is line 1 of the task artifact
say "G1 hermes run-task rc=$rc self-report: ${sr:-<not found>}"
echo "$sr" | grep -q '"agent_repo":true' && echo "$sr" | grep -qE '"llm-wiki":"?(true|https://dev.azure.com[^"]*)"?' \
  && say "G1 PASS hermes executor hydrated roster + llm-wiki from ADO" || { say "G1 FAIL"; tail -15 /tmp/$t1.log | tee -a "$EV"; }

[ "${ONLY_G1:-0}" = 1 ] && { echo "evidence: $EV"; exit 0; }
t2="d35c-$(date +%H%M%S)"
bash "$D/m2/tests/run-task.sh" "{\"task_id\":\"$t2\",\"executor\":\"coder\",\"agent_ref\":\"$BASE/agent-roster#ephemeral-org/eph-backend-engineer\",\"repo_folder\":\"ephemeral-org/eph-backend-engineer\",\"task_prompt\":\"Add a file HELLO.md containing one line: hello from the ephemeral agents estate.\",\"behavioral_spec\":\"WP-C01\",\"repo_target\":\"repos/ea-demo-repo\",\"requester\":\"d35-gate\",\"ttl_s\":600}" > /tmp/$t2.log 2>&1; rc=$?
say "G2 coder run-task rc=$rc"
RT=$(tr -d '\r\n' </root/secrets/ADO-read.token)
if GIT_TERMINAL_PROMPT=0 git -c credential.helper= ls-remote "https://x:$RT@${BASE#https://}/ea-demo-repo" "refs/heads/task/$t2" | grep -q "task/$t2"; then
  say "G2 PASS coder pushed task/$t2 to ADO ea-demo-repo"
else say "G2 FAIL branch task/$t2 not on ADO"; tail -20 /tmp/$t2.log | sed -E 's#//[^@/]*@#//***@#g' | tee -a "$EV"; fi

tmp=$(mktemp -d); git init -q -b main "$tmp"; git -C "$tmp" -c user.name=g -c user.email=g@l commit -q --allow-empty -m probe
if GIT_TERMINAL_PROMPT=0 git -C "$tmp" -c credential.helper= push -q "https://x:$RT@${BASE#https://}/ea-demo-repo" "HEAD:refs/heads/d35-read-probe" 2>/dev/null; then
  say "G3 FAIL read token pushed"; else say "G3 PASS read token push refused"; fi
rm -rf "$tmp"; unset RT
say "orphans: $(ssh "$VM_XB" "$P ps -a --filter label=ea.task --format '{{.Names}}' | wc -l")"
echo "evidence: $EV"
