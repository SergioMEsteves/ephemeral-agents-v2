#!/usr/bin/env python3
"""Read-only Azure DevOps client for the CoS (estate D-38).

Token: the ADO read PAT from /root/.git-credentials (dev.azure.com entry).
Only GET requests and WIQL queries (POST _apis/wit/wiql, a read) are issued.
The token is never printed.
"""
import argparse, base64, json, os, re, sys, urllib.parse, urllib.request, urllib.error

ORG = os.environ.get("ADO_ORG", "pccarx")
API = "api-version=7.1"


def token():
    try:
        for line in open("/root/.git-credentials"):
            m = re.match(r"https://([^:]*):([^@]+)@dev\.azure\.com", line.strip())
            if m:
                return urllib.parse.unquote(m.group(2))
    except OSError:
        pass
    sys.exit("ado-read: no dev.azure.com credential mounted — report this gap to the owner; do not search for another token")


def call(url, body=None):
    hdr = {"Authorization": "Basic " + base64.b64encode((":" + token()).encode()).decode(),
           "Accept": "application/json"}
    data = None
    if body is not None:
        if "/_apis/wit/wiql" not in url:
            sys.exit("ado-read: refusing non-read request")
        data = json.dumps(body).encode()
        hdr["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=hdr, method="POST" if data else "GET")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read().decode("utf-8", "replace")
            return json.loads(raw) if raw[:1] in "{[" else raw
    except urllib.error.HTTPError as e:
        msg = e.read().decode("utf-8", "replace")[:300]
        sys.exit(f"ado-read: HTTP {e.code} — {msg}")


def base(project=None):
    return f"https://dev.azure.com/{ORG}/" + (urllib.parse.quote(project) + "/" if project else "")


def items_by_ids(ids):
    out = []
    for i in range(0, len(ids), 200):
        chunk = ",".join(map(str, ids[i:i + 200]))
        f = "System.Id,System.WorkItemType,System.Title,System.State,System.AssignedTo,System.ChangedDate,System.Parent"
        out += call(f"{base()}_apis/wit/workitems?ids={chunk}&fields={f}&{API}")["value"]
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("cmd")
    p.add_argument("args", nargs="*")
    p.add_argument("--project", default=os.environ.get("ADO_PROJECT", "ditb-test"))
    p.add_argument("--type"); p.add_argument("--state"); p.add_argument("--title")
    p.add_argument("--status", default="active"); p.add_argument("--top", type=int, default=50)
    a = p.parse_args()
    P = a.project
    if a.cmd == "projects":
        for x in call(f"{base()}_apis/projects?{API}")["value"]:
            print(x["name"])
    elif a.cmd == "repos":
        for x in call(f"{base(P)}_apis/git/repositories?{API}")["value"]:
            print(x["name"], x.get("defaultBranch", ""), x.get("webUrl", ""))
    elif a.cmd == "tree":
        repo, path = a.args[0], (a.args[1] if len(a.args) > 1 else "/")
        r = call(f"{base(P)}_apis/git/repositories/{repo}/items?scopePath={urllib.parse.quote(path)}&recursionLevel=OneLevel&{API}")
        for x in r["value"]:
            print(("d " if x.get("isFolder") else "f ") + x["path"])
    elif a.cmd == "file":
        repo, path = a.args[0], a.args[1]
        print(call(f"{base(P)}_apis/git/repositories/{repo}/items?path={urllib.parse.quote(path)}&includeContent=true&$format=text&{API}"))
    elif a.cmd in ("wiql", "items"):
        if a.cmd == "wiql":
            q = a.args[0]
        else:
            cond = ["[System.TeamProject] = @project"]
            if a.type: cond.append(f"[System.WorkItemType] = '{a.type}'")
            if a.state: cond.append(f"[System.State] = '{a.state}'")
            if a.title: cond.append(f"[System.Title] CONTAINS '{a.title}'")
            q = "SELECT [System.Id] FROM WorkItems WHERE " + " AND ".join(cond) + " ORDER BY [System.ChangedDate] DESC"
        r = call(f"{base(P)}_apis/wit/wiql?$top={a.top}&{API}", {"query": q})
        ids = [w["id"] for w in r.get("workItems", [])][: a.top]
        for w in items_by_ids(ids) if ids else []:
            f = w["fields"]
            who = (f.get("System.AssignedTo") or {}).get("displayName", "-")
            print(f'{f["System.Id"]}\t{f["System.WorkItemType"]}\t{f["System.State"]}\t{who}\t{f["System.Title"]}')
        print(f"({len(ids)} items)")
    elif a.cmd == "item":
        print(json.dumps(call(f"{base()}_apis/wit/workitems/{int(a.args[0])}?$expand=relations&{API}"), indent=1)[:20000])
    elif a.cmd == "prs":
        for x in call(f"{base(P)}_apis/git/repositories/{a.args[0]}/pullrequests?searchCriteria.status={a.status}&{API}")["value"]:
            print(x["pullRequestId"], x["status"], x["sourceRefName"], "->", x["targetRefName"], x["title"])
    else:
        sys.exit("commands: projects | repos | tree | file | wiql | items | item | prs")


if __name__ == "__main__":
    main()
