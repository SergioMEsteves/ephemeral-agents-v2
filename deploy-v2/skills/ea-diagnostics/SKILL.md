---
name: ea-diagnostics
description: Use when the system feels off or down. Tiered diagnostics.
version: 1.0.0
author: Ronald A Steinhauer (arvisdev) / Hermes Agent
license: Apache-2.0
platforms: [linux]
metadata:
  hermes:
    tags: [diagnostics, resilience, estate, ephemeral-agents]
---

# ea-diagnostics — tiered diagnosis of the ephemeral-agents estate

## When to Use

The user says the system "feels off", "isn't responding", work has stopped
flowing, or a pair/spine component appears down. This skill answers "what's
wrong" in tiers matched to what the desktop agent is allowed to touch.
It NEVER remediates: diagnostics are read-only; fixes belong to the
watchdog (ADR-0005 D-watchdog) and the operator runbook
(`deploy-v2/RUNBOOK-V2-INCIDENT.md`).

## Report persistence (always)

Every run leaves a timestamped report. On-VM runs default to
`/var/lib/ea-diagnostics/`; when running Tier B **from the CoS**, always pass
`--out <repo>/deploy-v2/diagnostics/ea-diag-<topic>-<UTCtimestamp>.log` so
the report lands in the project repo (the paper trail for support and
post-mortems). Copy the report into the conversation as a summary of the
verdict table plus the evidence lines; attach the full file when escalating.

## Hard rules (never violate)

1. **Tier order is fixed: A → B → C.** Always run Tier A first, even if the
   user is sure which VM is down — Tier A needs no credentials and works
   precisely when VM-Xa is dead.
2. **The desktop holds no estate secrets.** No vault tokens, no project
   env files, no staged credentials on the workstation beyond the
   operator's own ssh keys. Tier C is the operator-authorized path: the
   ssh self-reports may be run only after the operator says so, and the
   commands carry no credentials — BatchMode ssh to the VM's own
   `ea-diagnostics.sh --self-report`.
3. **Never restart, bring up, or "fix" anything from this skill.** If a
   check fails, report it, point at the runbook section, and stop.
4. **Mask credentials in anything you relay.** The diagnostic scripts
   already mask credential-shaped output; do not undo that by catting an
   env file yourself. Verify by path, never by display.

## The three tiers

### Tier A — reachability (desktop-local, zero-credential) — ALWAYS FIRST

Run from the workstation terminal; no approvals needed:

```bash
bash deploy-v2/resilience/ea-reachcheck.sh
```

Reads only `deploy-v2/m0/hosts.env` (IPs/ports; `--host VAR=value` overrides
if the file is missing). Probes: ICMP + ARP per VM, router ping, TCP to
gateway `:8083` and CoS `:8084` on VM-Xa, registry `:5000`, hindsight
`:8081`/`:8082`, vault `:443`, then unauthenticated `/healthz` where a port
answers. Classifies each VM: `REACHABLE` / `PORT-OPEN-APP-FAILING` /
`UNREACHABLE`, and prints a network-level verdict (router vs VM vs service).

### Tier B — full diagnostic (CoS-side sweep)

Only when the CoS/gateway connection is alive (Tier A showed VM-Xa
reachable). Drive VM-Xa's own terminal tool:

```bash
bash /opt/ea/deploy-v2/resilience/ea-diagnostics.sh --full [--quick] [--out /tmp/ea-diag.md]
```

Sweeps the local role (services + healthchecks + restart counts, watchdog
timer + degraded markers, xb work pipeline if the role is xb, substrate
unless `--quick`) plus the connectivity matrix from VM-Xa. No writes, no
restarts. Fetch the report text back into the conversation.

### Tier C — per-VM self-reports (operator-authorized)

Only with the operator's explicit go. VM-Xa down, or a deeper per-VM look
is needed. The desktop runs, via its own ssh (BatchMode, the workstation's
operator keys — the ONLY estate credential the desktop may hold):

```bash
ssh <vm-alias> 'bash /opt/ea/deploy-v2/resilience/ea-diagnostics.sh --self-report'
```

…once per reachable VM listed in hosts.env (xb, hindsight, registry,
vault — whichever apply). Concatenate the tables and report. If a VM is
unreachable over ssh, say so — do not retry with credentials.

## Reading the report

- **Verdict table**: one line per check, `FAIL > DEGRADED > PASS` ranked —
  the top line is the headline problem.
- **Evidence**: printed only for non-PASS items; it is the basis for the
  plain-language relay below.
- **Runbook pointers**: each failed group names the runbook section that
  applies (`deploy-v2/RUNBOOK-V2-INCIDENT.md §0–§6`). Hand that pointer to
  the operator with the report — do not paraphrase the runbook procedure
  unless asked.
- Exit codes: 0 all green, 1 something DEGRADED, 2 something FAIL.

## Plain-language relays (to a non-technical user)

| Verdict | Say |
|---|---|
| All PASS (Tier A + B) | "Everything is healthy — network, services, and the work pipeline all check out." |
| `PORT-OPEN-APP-FAILING` on VM-Xa | "Your work in progress is safe — nothing is lost. The machine is up but the front-door service is degraded. The runbook section that fixes it: RUNBOOK-V2-INCIDENT §2." |
| VM-Xa `UNREACHABLE` | "Your work is safe: tasks queue up durably and nothing is lost; in-flight work completes and no new work starts until the machine is back. It self-heals on reboot. Runbook section: §6 (VM-Xa down)." |
| Registry `UNREACHABLE`/failing | "Work continues — only NEW assistant spawns pause while the image server is down. It self-heals; runbook §4." |
| Vault failing | "Running work is unaffected; only new credential issuance pauses until the vault is back. Runbook §4." |
| Hindsight failing | "Reports still flow; assistants boot without long-term memory until it's back — no data loss. Runbook §0 memory row." |
| Broker/queue FAIL on Xb | "That pair's task intake is paused; other pairs are unaffected. The watchdog already attempted one self-heal and left a marker — operator action: runbook §0/§2." |
| Router UNREACHABLE | "The local network's router isn't answering — that's why everything looks down. Check the router first, not the estate." |

## Never

- Restart or bring up a service ("diagnostics never mutate").
- Read, print, or copy any env file, token, or vault value.
- Skip Tier A or run Tier C without operator authorization.
- Improve the report by inventing values — an unverifiable check is
  reported as absent/degraded, not assumed.
