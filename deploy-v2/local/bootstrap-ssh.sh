#!/usr/bin/env bash
# One-time bootstrap: authorizes this laptop's key for root@PVE and creates the
# 'poc' user (passwordless sudo, docker group later) on the 4 VMs.
# You'll be prompted for passwords (ssh + sudo) — they are never stored.
set -u
PUB='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOkq9isnnh5WKVZ9XxLKdQ4q0UuSoJ7rpEnI2KM7xOL3 sesteves-laptop-ea-install'
echo "== PVE root@192.168.1.247 =="
ssh -o StrictHostKeyChecking=accept-new root@192.168.1.247 "mkdir -p ~/.ssh && grep -qF '$PUB' ~/.ssh/authorized_keys 2>/dev/null || echo '$PUB' >> ~/.ssh/authorized_keys; chmod 700 ~/.ssh; chmod 600 ~/.ssh/authorized_keys; echo PVE ok"
for ip in 211 212 213 214; do
  echo "== pccaadmin@192.168.1.$ip =="
  ssh -t -o StrictHostKeyChecking=accept-new pccaadmin@192.168.1.$ip "sudo bash -c '
    id poc >/dev/null 2>&1 || useradd -m -s /bin/bash poc
    usermod -aG sudo poc
    echo \"poc ALL=(ALL) NOPASSWD:ALL\" > /etc/sudoers.d/poc && chmod 440 /etc/sudoers.d/poc
    install -d -m 700 -o poc -g poc /home/poc/.ssh
    grep -qF \"$PUB\" /home/poc/.ssh/authorized_keys 2>/dev/null || echo \"$PUB\" >> /home/poc/.ssh/authorized_keys
    chown poc:poc /home/poc/.ssh/authorized_keys && chmod 600 /home/poc/.ssh/authorized_keys
    echo VM ok: $(hostname)'"
done
echo "== verify (BatchMode, no passwords) =="
ssh -o BatchMode=yes root@192.168.1.247 'qm list' && echo PVE-PASS
for ip in 211 212 213 214; do ssh -o BatchMode=yes poc@192.168.1.$ip 'sudo -n true && echo "$(hostname) PASS"'; done
