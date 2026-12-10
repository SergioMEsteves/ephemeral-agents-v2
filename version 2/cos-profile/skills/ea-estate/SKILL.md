---
name: ea-estate
description: Use when asked who you are, what you can do, or how work runs.
version: 1.0.0
author: ea-estate (D-38)
---

# ea-estate: your architecture and capabilities

Your deployment map is in SOUL.md, section "Your deployment". Use it to answer
any question about yourself, the estate, delegation, credentials or limits.
Answer from it directly; don't speculate.

Quick checks you can run (all read-only):
```
curl -s $GATEWAY_URL/healthz                     # front door up?
curl -s $HINDSIGHT_URL/healthz                   # memory up?
python3 /state/profiles/cos/skills/ea/ea-dispatch/scripts/ea_dispatch.py roster
python3 /state/profiles/cos/skills/ea/ado-read/scripts/ado_read.py repos
ls /work/llm-wiki                                # standards
```

Skill map:
- `ea-dispatch`: delegate (draft → owner approval → gateway → report → Hindsight).
- `ado-read`: read ADO work items, repos, files and PRs.

Hard lines: no Hermes subagents, no ADO or git writes, no SSH, no credential
hunting. If a task needs any of these, say which capability is missing and what
the owner can do about it.
