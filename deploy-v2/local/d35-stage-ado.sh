#!/usr/bin/env bash
# Estate D-35: point the estate at Azure DevOps (pccarx / ditb-test).
# Rewrites only named VAR= lines in the VM env files; values travel over ssh
# stdin and are never printed. Backups: <file>.bak-d35-<ts>. Run from the
# workstation (git-bash or ea-ws) with ~/secrets/ADO-{read,write}.token present.
set -euo pipefail
S="${SECRETS_DIR:-$HOME/secrets}"
BASE="https://dev.azure.com/pccarx/ditb-test/_git"
XB=poc@192.168.1.211; XA=poc@192.168.1.212
TS=$(date -u +%Y%m%dT%H%M%SZ)
rd=$(tr -d '\r\n' <"$S/ADO-read.token"); wr=$(tr -d '\r\n' <"$S/ADO-write.token")
[ -n "$rd" ] && [ -n "$wr" ] || { echo "token files empty"; exit 1; }

# ship the rewriter (reads KEY=VALUE on stdin, never prints values)
for h in "$XB" "$XA"; do scp -q "$(dirname "$0")/env-rewrite.sh" "$h:/tmp/env-rewrite.sh"; done

printf '%s\n' \
  "LLM_WIKI_REPO_URL=$BASE/llm-wiki" \
  "EA_GITHUB_URL_PREFIX=$BASE/" \
  "GITHUB_READ_TOKEN=$rd" \
  "LLM_WIKI_READ_TOKEN=$rd" \
  "GIT_WRITE_TOKEN=$wr" | ssh "$XB" "bash /tmp/env-rewrite.sh /opt/ea/secrets/m3.env $TS"

printf '%s\n' \
  "AGENT_LIST_REPO=$BASE/agent-roster" \
  "AGENT_LIST_READ_TOKEN=$rd" \
  "REPO_TARGET=repos/ea-demo-repo" | ssh "$XA" "bash /tmp/env-rewrite.sh /opt/ea/deploy-v2/m5/.env $TS"

# CoS read credential (ADO host) + roster re-cloned from ADO
sudo_cp='sudo cp -p /opt/ea/cos/profile/git-credentials /opt/ea/cos/profile/git-credentials.bak-d35-'"$TS"
ssh "$XA" "$sudo_cp"
printf '%s' "$rd" | ssh "$XA" "GIT_CRED_USER=ea GIT_CRED_HOST=dev.azure.com bash /opt/ea/deploy-v2/m1-cos/stage-repo-read-token.sh -"
ssh "$XA" "sudo mv /opt/ea/cos/roster /opt/ea/cos/roster.bak-d35-$TS && sudo -u poc git -c credential.helper='store --file=/opt/ea/cos/profile/git-credentials' clone -q --depth 1 $BASE/agent-roster /opt/ea/cos/roster && git -C /opt/ea/cos/roster remote get-url origin && ls /opt/ea/cos/roster | head -3"
unset rd wr

# verify: names + sha prefixes only
for kf in "$XB /opt/ea/secrets/m3.env GITHUB_READ_TOKEN LLM_WIKI_READ_TOKEN GIT_WRITE_TOKEN" \
          "$XA /opt/ea/deploy-v2/m5/.env AGENT_LIST_READ_TOKEN"; do
  set -- $kf; h=$1; f=$2; shift 2
  for k in "$@"; do echo "$h $k sha=$(ssh "$h" "sudo grep -E '^$k=' $f | cut -d= -f2- | tr -d '\r\n' | sha256sum | cut -c1-12")"; done
done
echo "expected read=$(tr -d '\r\n' <"$S/ADO-read.token" | sha256sum | cut -c1-12) write=$(tr -d '\r\n' <"$S/ADO-write.token" | sha256sum | cut -c1-12)"
ssh "$XA" "sudo stat -c '%n %a %U' /opt/ea/cos/profile/git-credentials /opt/ea/deploy-v2/m5/.env"
ssh "$XB" "sudo stat -c '%n %a %U' /opt/ea/secrets/m3.env; sudo grep -E '^(LLM_WIKI_REPO_URL|EA_GITHUB_URL_PREFIX)=' /opt/ea/secrets/m3.env"
ssh "$XA" "sudo grep -E '^(AGENT_LIST_REPO|REPO_TARGET)=' /opt/ea/deploy-v2/m5/.env"
