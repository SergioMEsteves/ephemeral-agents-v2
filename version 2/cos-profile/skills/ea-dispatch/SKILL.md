---
name: ea-dispatch
description: Use when delegating work to agents. Gateway packages, owner-approved.
version: 1.0.0
author: ea-estate (D-38)
---

# ea-dispatch: delegating through the front door

This is the **only** way you delegate. "Delegate", "hand off", "get an agent
to…", "spin up a subagent": all of these mean gateway packages for roster
agents. Never a Hermes subagent (that tool is disabled).

```
D="python3 /state/profiles/cos/skills/ea/ea-dispatch/scripts/ea_dispatch.py"
$D roster                         # who can take work (role + ref)
$D roster --check "solution architect"
$D draft packages.json            # validate + save proposal, prints hash
$D list                           # proposals and their state
$D submit <hash> --approved-by "<owner's words>"   # ONLY after the owner said yes
$D status <task_id> --wait 600    # poll the report through the gateway
$D record <task_id> --summary "..." --learning "..."  # Hindsight pointer (you are the memory writer)
```

`packages.json` is a list of objects:
```json
[{"title": "Map current data flows for X",
  "agent": "data architect",
  "brief": "Goal: …\nInputs: … (ADO repo/paths)\nAcceptance check: …\nOut of scope: …",
  "priority": "normal", "ttl_s": 1800}]
```
Optional `"executor": "hermes" | "coder"` per package (omitted = hermes).
`priority` (high|normal|low) only matters when tasks queue up behind the estate
concurrency cap: a high task starts before waiting normal/low ones; it never
pre-empts a running task.

## Procedure
1. Decompose the request. One package per agent and outcome. Each brief must stand
   on its own: the executor sees only the agent spec plus your brief.
2. `draft` the packages. Fix any roster or validation errors it prints.
3. Show the owner a table: #, title, agent, executor, priority, ttl, dependencies,
   plus the proposal hash and the executor caveat below. Ask for approval. Any
   `coder` package must be called out: it gets repo write access.
4. Only on an explicit yes to that hash: `submit`. Hold dependent packages until
   their upstream report is in. Run at most 5 in parallel.
5. `status --wait` each task_id. When it reports, `record` it, then roll up
   status-first to the owner.
6. A gateway or validation failure goes back to the owner with the error text. No
   retries around the gateway.

## Executor caveat (say it before you submit)
- **hermes** (default): a one-shot Hermes agent with the roster persona works the
  brief (analysis, drafting, reviews). Output is the task log on vm-xb; it cannot
  push to repos. The full deliverable is not readable from vm-xa; the Hindsight
  entry for the task carries an outcome excerpt.
- **coder**: Claude Code edits the project repo (`repos/ea-demo-repo`) and pushes
  a `task/<task_id>` branch to Azure DevOps. Use it only for code changes, and
  only when the owner approved that package as `coder`. The gateway rejects it if
  the estate has not allowed it.
See `ea-estate`.
