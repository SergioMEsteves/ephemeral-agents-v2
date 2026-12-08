#!/usr/bin/env bash
# One-time WSL workstation setup for the EA build. Run INSIDE WSL Ubuntu:
#   bash /mnt/c/Users/sesteves/Projects/AI/ephemeral-agents-v2/deploy-v2/local/wsl-setup.sh
# Prompts once for your WSL sudo password.
set -euo pipefail
sudo -S -p '' apt-get update
sudo -S -p '' apt-get install -y golang-go rsync make jq curl python3-yaml python3-jsonschema python3-pika openssh-client
# gh (official apt repo)
if ! command -v gh >/dev/null; then
  sudo -S -p '' install -d -m 755 /etc/apt/keyrings
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo -S -p '' tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo -S -p '' tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  sudo -S -p '' apt-get update && sudo -S -p '' apt-get install -y gh
fi
# temporal CLI
command -v temporal >/dev/null || { curl -sSf https://temporal.download/cli.sh | sh; sudo -S -p '' install -m 755 ~/.temporalio/bin/temporal /usr/local/bin/temporal; }
# passwordless sudo for this user (so the agent can run builds non-interactively)
echo "$USER ALL=(ALL) NOPASSWD:ALL" | sudo -S -p '' tee /etc/sudoers.d/$USER-nopasswd >/dev/null && sudo -S -p '' chmod 440 /etc/sudoers.d/$USER-nopasswd
# reuse the Windows SSH key + host aliases (same key the VMs already trust)
install -d -m 700 ~/.ssh
cp /mnt/c/Users/sesteves/.ssh/id_ed25519 /mnt/c/Users/sesteves/.ssh/id_ed25519.pub ~/.ssh/
cp /mnt/c/Users/sesteves/.ssh/config ~/.ssh/config
chmod 600 ~/.ssh/id_ed25519 ~/.ssh/config
ln -sfn /mnt/c/Users/sesteves/Projects ~/Projects
echo "== verify =="
go version; gh --version | head -1; temporal --version; rsync --version | head -1
for h in pve ditb-v1-execution-host-211 ditb-v1-front-host-212 ditb-v1-memory-host-213 ditb-v1-registry-host-214; do
  ssh -o BatchMode=yes -o ConnectTimeout=8 $h true && echo "ssh $h PASS" || echo "ssh $h FAIL"; done
docker info --format 'docker {{.ServerVersion}} PASS' 2>/dev/null || echo "docker FAIL — enable Docker Desktop > Settings > Resources > WSL integration > Ubuntu"
echo "== now run: gh auth login  (GitHub.com, HTTPS, login with browser) =="
