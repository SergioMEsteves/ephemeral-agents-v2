#!/usr/bin/env python3
"""ea-dispatch: the CoS's only delegation path (estate D-38).

draft  -> writes a proposal file (packages + hash) to the board dir; nothing is sent.
submit -> POSTs an APPROVED proposal to the gateway; needs the hash the owner approved.
status -> reads the report for a task_id through the gateway.
record -> writes the Hindsight pointer for a finished task (CoS write class).
roster -> lists or checks roster agents.
"""
import argparse, hashlib, json, os, sys, time, urllib.request, urllib.error

GW = os.environ.get("GATEWAY_URL", "http://gateway:8080").rstrip("/")
HS = os.environ.get("HINDSIGHT_URL", "").rstrip("/")
ROSTER = os.environ.get("EA_ROSTER_INDEX", "/work/roster/index.json")
BOARD = os.environ.get("EA_BOARD_DIR", os.path.join(os.environ.get("HERMES_HOME", "/state"), "ea-board"))


def http(method, url, body=None, token_env=None):
    hdr = {"Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode(); hdr["Content-Type"] = "application/json"
    tok = os.environ.get(token_env or "", "")
    if tok:
        hdr["Authorization"] = "Bearer " + tok
    req = urllib.request.Request(url, data=data, headers=hdr, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read().decode("utf-8", "replace")
            return r.status, (json.loads(raw) if raw[:1] in "{[" else raw)
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        try:
            return e.code, json.loads(raw)
        except ValueError:
            return e.code, raw[:500]


EXEC_FILES = ("persona.md", "skill-and-tools.md", "behavioral-spec.md")


def roster():
    """Dispatchable agents only (estate D-41).

    Roster v2 (1760523) indexes 94 agents, but only the ephemeral-org twins carry
    the persona.md / skill-and-tools.md / behavioral-spec.md trio the executors
    hydrate; persistent bus/ea/legal-org agents use PERSONA.md/SKILLS.md and
    fail at spawn with roster_pull_failed. Keep entries whose folder has the trio."""
    base = os.path.dirname(ROSTER)
    return [x for x in json.load(open(ROSTER))["agents"]
            if all(os.path.isfile(os.path.join(base, x["folder"], f)) for f in EXEC_FILES)]


def resolve(agent):
    ag = roster(); a = agent.strip().lower()
    for key in ("ref", "role"):
        for x in ag:
            if x[key].lower() == a:
                return x
    # roster v2 roles are slugs ("eph-backend-engineer"); accept "backend engineer"
    a = "-".join(a.split())
    for x in ag:
        if x["role"].lower() in (a, "eph-" + a):
            return x
    hits = [x for x in ag if a in x["ref"].lower() or a in x["role"].lower()]
    return hits[0] if len(hits) == 1 else None


def phash(pkgs):
    return hashlib.sha256(json.dumps(pkgs, sort_keys=True).encode()).hexdigest()[:12]


def cmd_roster(a):
    if a.check:
        x = resolve(a.check)
        print(json.dumps(x, indent=1) if x else f"NOT IN ROSTER: {a.check}"); sys.exit(0 if x else 1)
    for x in roster():
        print(f'{x["role"]:38s} {x["ref"]}')


def cmd_draft(a):
    pkgs = json.load(open(a.file)) if a.file != "-" else json.load(sys.stdin)
    if isinstance(pkgs, dict):
        pkgs = [pkgs]
    errs = []
    for i, p in enumerate(pkgs):
        for k in ("title", "agent", "brief"):
            if not str(p.get(k, "")).strip():
                errs.append(f"package {i}: missing {k}")
        x = resolve(p.get("agent", "")) if p.get("agent") else None
        if p.get("agent") and not x:
            errs.append(f"package {i}: agent '{p['agent']}' not in roster (ea-dispatch roster)")
        elif x:
            p["agent"] = x["ref"]
        p.setdefault("ttl_s", 1800); p.setdefault("priority", "normal")
        if p["priority"] not in ("high", "normal", "low"):
            errs.append(f"package {i}: priority must be high|normal|low")
        # estate D-40: optional executor class; absent = estate default (hermes)
        if p.get("executor") not in (None, "", "hermes", "coder"):
            errs.append(f"package {i}: executor must be hermes|coder (or omitted)")
        if len(p.get("brief", "").encode()) > 60000:
            errs.append(f"package {i}: brief over 60 KB")
    if errs:
        sys.exit("\n".join(errs))
    h = phash(pkgs)
    os.makedirs(BOARD, exist_ok=True)
    path = os.path.join(BOARD, f"proposal-{h}.json")
    json.dump({"hash": h, "created": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
               "state": "proposed", "packages": pkgs, "submitted": {}}, open(path, "w"), indent=1)
    print(f"PROPOSAL {h}  ({len(pkgs)} package(s)) saved to {path}")
    for i, p in enumerate(pkgs, 1):
        print(f"  {i}. [{p['priority']}] {p['title']}  -> {p['agent']}  on {p.get('executor') or 'default (hermes)'}  ttl {p['ttl_s']}s")
    print(f"Show this to the owner. Submit only after the owner approves proposal {h}:")
    print(f"  ea-dispatch submit {h} --approved-by '<owner words>'")
    print("NOTE: hermes = analysis/drafting, no repo writes; coder = Claude Code that pushes a task/<id> branch. See ea-estate.")


def load(h):
    path = os.path.join(BOARD, f"proposal-{h}.json")
    if not os.path.exists(path):
        sys.exit(f"no proposal {h} in {BOARD}")
    return path, json.load(open(path))


def cmd_submit(a):
    path, prop = load(a.hash)
    if phash(prop["packages"]) != prop["hash"]:
        sys.exit("proposal was edited after drafting — draft again and re-ask the owner")
    if not a.approved_by.strip():
        sys.exit("--approved-by must quote the owner's approval")
    prop["state"] = "owner-approved"; prop["approved_by"] = a.approved_by   # write-ahead (M1 §6)
    json.dump(prop, open(path, "w"), indent=1)
    for i, p in enumerate(prop["packages"]):
        if str(i) in prop["submitted"]:
            print(f"  {i+1}. already submitted: {prop['submitted'][str(i)]}"); continue
        body = {"title": p["title"], "agent_capability": p["agent"], "task_brief": p["brief"],
                "ttl_s": int(p["ttl_s"]), "priority": p.get("priority", "normal")}
        if p.get("executor"):
            body["executor"] = p["executor"]   # estate D-40
        code, r = http("POST", GW + "/", body, "GATEWAY_API_TOKEN")
        if code in (200, 201, 202) and isinstance(r, dict) and r.get("task_id"):
            prop["submitted"][str(i)] = r["task_id"]
            print(f"  {i+1}. SUBMITTED {p['title']} -> task_id {r['task_id']}")
        else:
            print(f"  {i+1}. FAILED ({code}): {r}  — report this to the owner; do not retry around the gateway")
        json.dump(prop, open(path, "w"), indent=1)
    prop["state"] = "submitted" if len(prop["submitted"]) == len(prop["packages"]) else "partially-submitted"
    json.dump(prop, open(path, "w"), indent=1)
    print(f"proposal {a.hash}: {prop['state']}. Track with: ea-dispatch status <task_id> [--wait 600]")


def cmd_status(a):
    deadline = time.time() + a.wait
    while True:
        code, r = http("GET", f"{GW}/gateway/reports/{a.task_id}", None, "GATEWAY_API_TOKEN")
        if code == 200:
            print(json.dumps(r, indent=1)); return
        if time.time() >= deadline:
            print(f"no report yet for {a.task_id} (HTTP {code}) — still queued or running"); sys.exit(3)
        time.sleep(15)


def cmd_record(a):
    if not HS:
        sys.exit("HINDSIGHT_URL not set")
    code, r = http("GET", f"{GW}/gateway/reports/{a.task_id}", None, "GATEWAY_API_TOKEN")
    if code != 200:
        sys.exit(f"no report for {a.task_id} yet (HTTP {code})")
    summary = a.summary or f"{r.get('status')}: {r.get('outcome', '')}"[:400]
    body = {"task_id": a.task_id, "agent_ref": a.agent or "bus-org/chief-of-staff", "scope": "cross-task",
            "body": {"summary": summary, "artifacts": [x for x in [r.get("artifact")] if x],
                     "learning": a.learning or ""}}
    code, w = http("POST", HS + "/memory/write", body, "HINDSIGHT_WRITE_TOKEN")
    print(f"hindsight write HTTP {code}: {w}")


def main():
    p = argparse.ArgumentParser(prog="ea-dispatch"); s = p.add_subparsers(dest="cmd", required=True)
    r = s.add_parser("roster"); r.add_argument("--check"); r.set_defaults(f=cmd_roster)
    d = s.add_parser("draft"); d.add_argument("file", help="JSON list of {title, agent, brief, priority?, executor?, ttl_s?} or '-'"); d.set_defaults(f=cmd_draft)
    u = s.add_parser("submit"); u.add_argument("hash"); u.add_argument("--approved-by", required=True); u.set_defaults(f=cmd_submit)
    t = s.add_parser("status"); t.add_argument("task_id"); t.add_argument("--wait", type=int, default=0); t.set_defaults(f=cmd_status)
    c = s.add_parser("record"); c.add_argument("task_id"); c.add_argument("--agent"); c.add_argument("--summary"); c.add_argument("--learning"); c.set_defaults(f=cmd_record)
    l = s.add_parser("list"); l.set_defaults(f=lambda a: [print(f'{x["hash"]} {x["state"]:20s} {len(x["packages"])} pkg  {x["created"]}') for x in
                     (json.load(open(os.path.join(BOARD, n))) for n in sorted(os.listdir(BOARD)) if n.startswith("proposal-"))] if os.path.isdir(BOARD) else print("no proposals"))
    a = p.parse_args(); a.f(a)


if __name__ == "__main__":
    main()
