# ea-stack.service.tpl — boot-time bring-up unit (ADR-0005 D-self-heal-boot)
#
# Template placeholders (substituted by install-selfheal.sh at stage time —
# never edited by hand on a VM):
#   __EA_ROLE__          role name: xb | xa | hindsight | registry | vault
#   __EA_STACK_HOME__    repo root on the VM (default /opt/ea)
#   __EA_AFTER__         container-engine readiness target:
#                          docker.service (rootful docker) | podman.socket
#   __EA_CONF__          staged role config: /etc/ea-selfheal/<role>.env
#                        (carries EA_BRINGUP_CMD — the role's converged
#                        bring-up command, LOCAL, set by the role's install
#                        script; see README.md "Bring-up command contract").
#
# Enable happens at ROLE-SCRIPT install time (the role install.sh runs
# `systemctl enable ea-stack.service` after staging), NOT by this template —
# a template that enables itself would silently turn a probe-only run into a
# state change (ADR-0004 --check-only discipline).
#
# All deploy-v2 restart/bring-up scripts are idempotent and dependency-ordered
# (proven 2026-12-03), so ExecStart IS the runbook: a reboot re-runs the same
# converged path that incident triage used manually.
[Unit]
Description=EA stack boot bring-up — role __EA_ROLE__ (ADR-0005 D-self-heal-boot)
Documentation=file:/opt/ea/version-2/adr-0005-operational-resilience.md
# Engine readiness first; the watchdog timer is the steady-state net below this.
After=network-online.target __EA_AFTER__
Wants=network-online.target
ConditionPathExists=__EA_STACK_HOME__/deploy-v2/resilience/ea-watchdog.sh

[Service]
Type=oneshot
RemainAfterExit=yes
# One converged attempt at boot; failure is NOT escalated here (no marker,
# no logger blast) — the ea-watchdog timer fires within 5 min and applies the
# one-self-heal-then-escalate policy. Boot must not block on a crash-looping
# dependency (the temporal/postgres cold-start race class).
TimeoutStartSec=900
EnvironmentFile=__EA_CONF__
# The bring-up command itself lives in the staged role config
# (/etc/ea-selfheal/<role>.env, staged by install-selfheal.sh from
# EA_BRINGUP_CMD) — resolved and exec'd by the wrapper so the unit stays
# static and greppable.
ExecStart=__EA_STACK_HOME__/deploy-v2/resilience/ea-bringup.sh __EA_ROLE__

[Install]
WantedBy=multi-user.target
