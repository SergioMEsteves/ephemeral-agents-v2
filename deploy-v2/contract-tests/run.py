#!/usr/bin/env python3
"""V2 contract test suite — the reusable suite (platform §9.6 lesson 2:
"contract tests before gates, not during them"). This suite replaces
per-milestone scripts for the contract boundaries; the milestone-specific
integration tests (deploy-v2/m*/tests) stay where they are.

Contracts covered (each names the artifact it proves — lesson 3):
  1. message-v1   — schemas/message-v1.json: required fields, enums,
                    additive fields (priority, approval_hash), rejection
                    of unknown fields and bad values.
  2. catalog      — the roster index.json shape every consumer parses
                    (manager ParseAgentIndex; CoS roster reads).
  3. spawn-env    — every executor entrypoint guards every env reference
                    (lesson 9: $TASK_PROMPT under set -u): no unguarded
                    ${VAR} expansions in set -u scripts.

Usage:
  python3 run.py                      # all contracts, repo defaults
  python3 run.py --contract message   # one contract
Exit 0 = all green; nonzero = failing contract (blocks the gate).
"""

import argparse
import glob
import json
import os
import re
import sys
import urllib.request

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCHEMA = os.path.join(REPO, "schemas", "message-v1.json")

# The roster catalog is a runtime dependency on its GitHub repository
# (same repo the manager clones via AGENT_LIST_REPO); a local clone path
# can be supplied explicitly via EA_ROSTER_INDEX for offline runs.
ROSTER_REPO_URL = os.environ.get(
    "EA_ROSTER_REPO_URL", "https://github.com/arvisdev/agent-roster")
ROSTER_RAW_BASE = ROSTER_REPO_URL.replace(
    "https://github.com/", "https://raw.githubusercontent.com/")
ROSTER_SPEC = os.environ.get(
    "EA_ROSTER_INDEX", f"{ROSTER_RAW_BASE}/main/index.json")
DEPLOY = os.path.join(REPO, "deploy-v2")


def roster_load():
    """Return (entries, spec_ref_resolver).

    ROSTER_SPEC may be a URL (default: the roster repo's GitHub raw
    index.json) or a local path (explicit offline override). URL mode
    fetches the index and resolves spec_refs against the same raw base;
    local mode resolves them on disk as before.
    """
    if ROSTER_SPEC.startswith("http://") or ROSTER_SPEC.startswith("https://"):
        with urllib.request.urlopen(ROSTER_SPEC, timeout=30) as r:
            idx = json.load(r)
        entries = idx["agents"] if isinstance(idx, dict) else idx

        def spec_exists(spec_ref):
            url = f"{ROSTER_RAW_BASE}/main/{spec_ref}"
            try:
                with urllib.request.urlopen(url, timeout=30) as resp:
                    return resp.status == 200
            except Exception:
                return False
        return entries, spec_exists
    if not os.path.exists(os.path.expanduser(ROSTER_SPEC)):
        return None, None
    roster_path = os.path.expanduser(ROSTER_SPEC)
    idx = json.load(open(roster_path))
    entries = idx["agents"] if isinstance(idx, dict) else idx
    roster_root = os.path.dirname(roster_path)
    return entries, (lambda ref: os.path.exists(os.path.join(roster_root, ref)))

results = []


def check(contract, name, ok, detail=""):
    results.append((contract, name, ok, detail))


# ---------------------------------------------------------------- message-v1
def test_message_contract():
    import jsonschema
    schema = json.load(open(SCHEMA))
    required = ["task_id", "agent_ref", "behavioral_spec", "repo_target", "requester"]
    uuid = "12345678-1234-4234-8234-123456789012"
    base = {"task_id": uuid, "agent_ref": "r#f", "behavioral_spec": "s",
            "repo_target": "rt", "requester": "o"}

    cases = [
        ("required-fields-present", base, True),
        ("optional-fields-absent-ok",
         {k: v for k, v in base.items() if k == "task_id"} | {k: base[k] for k in required}, True),
        ("ttl-below-minimum-rejected", base | {"ttl_s": 0}, False),
        ("ttl-valid", base | {"ttl_s": 900}, True),
        ("priority-enum-accepted", base | {"priority": "high"}, True),
        ("priority-out-of-enum-rejected", base | {"priority": "urgent"}, False),
        ("approval-hash-64hex-accepted", base | {"approval_hash": "a" * 64}, True),
        ("approval-hash-bad-pattern-rejected", base | {"approval_hash": "xyz"}, False),
        ("unknown-field-rejected", base | {"priority_x": 1}, False),
        ("missing-required-rejected",
         {k: v for k, v in base.items() if k != "requester"}, False),
    ]
    for name, doc, ok in cases:
        try:
            jsonschema.validate(doc, schema)
            valid = True
        except jsonschema.ValidationError:
            valid = False
        check("message-v1", name, valid == ok,
              "" if valid == ok else f"want {'valid' if ok else 'invalid'}")


# ------------------------------------------------------------------- catalog
def test_catalog():
    entries, spec_exists = roster_load()
    if entries is None or spec_exists is None:
        check("catalog", "roster-index-present", False,
              f"not found: {ROSTER_SPEC}")
        return
    check("catalog", "index-nonempty", len(entries) > 0)
    refs = set()
    bad = []
    for e in entries:
        for field in ("ref", "name", "role", "folder", "spec_ref"):
            if not e.get(field):
                bad.append(f"{e.get('ref', '?')} missing {field}")
        if e.get("ref") in refs:
            bad.append(f"duplicate ref {e['ref']}")
        refs.add(e.get("ref"))
    check("catalog", "entry-shape-complete-unique", not bad, "; ".join(bad[:5]))
    # every entry's spec_ref resolves against the roster repo (repo-relative)
    missing = [e["spec_ref"] for e in entries if not spec_exists(e["spec_ref"])]
    check("catalog", "spec-files-resolvable", not missing,
          f"{len(missing)} unresolvable spec_refs")

    # E2 exact-match semantics (the manager's ref resolution rule), asserted
    # against the LIVE index with expectations derived from it — nothing here
    # hardcodes which agents exist. Exact match = full-string equality on the
    # entry's ref/role; a shorthand or absent ref must resolve to zero.
    def exact_matches(candidate, field="ref"):
        return [e for e in entries if e.get(field) == candidate]

    first = entries[0]
    pos_ref = first.get("ref", "")
    pos_role = first.get("role", "")
    if pos_ref:
        m = exact_matches(pos_ref)
        check("catalog", "exact-ref-matches-one",
              len(m) == 1 and m[0].get("ref") == pos_ref,
              f"ref '{pos_ref}' matched {len(m)} entries (want exactly 1)")
    else:
        check("catalog", "exact-ref-matches-one", False, "first entry has no ref")
    shorthand = pos_ref.split("/")[-1] if "/" in pos_ref else pos_ref
    check("catalog", "shorthand-ref-matches-zero", len(exact_matches(shorthand)) == 0,
          f"shorthand '{shorthand}' matched {len(exact_matches(shorthand))} entries (want 0)")
    check("catalog", "absent-ref-matches-zero", len(exact_matches("ephemeral-org/does-not-exist")) == 0,
          f"absent ref matched {len(exact_matches('ephemeral-org/does-not-exist'))} entries (want 0)")
    if pos_role:
        m = exact_matches(pos_role, field="role")
        check("catalog", "exact-role-matches-one",
              len(m) == 1 and m[0].get("role") == pos_role,
              f"role '{pos_role}' matched {len(m)} entries (want exactly 1)")
    else:
        check("catalog", "exact-role-matches-one", False, "first entry has no role")


# ----------------------------------------------------------------- spawn-env
UNGUARDED = re.compile(r"\$\{[A-Za-z_][A-Za-z0-9_]*\}")  # ${VAR} without :- default


def test_spawn_env():
    scripts = sorted(glob.glob(os.path.join(DEPLOY, "m*", "*", "entrypoint*.sh")))
    if not scripts:
        check("spawn-env", "entrypoints-found", False, "no entrypoint scripts found")
        return
    for path in scripts:
        text = open(path).read()
        guarded = re.search(r"set\s+-[a-z]*u", text) is not None
        name = os.path.relpath(path, REPO)
        if not guarded:
            check("spawn-env", f"{name}: set -u", False, "entrypoint lacks set -u")
            continue
        # under set -u every ${VAR} must carry a default (:- or :=) — the
        # Lesson: an unguarded $TASK_PROMPT crashes the entrypoint.
        # ${VAR%s}/${VAR#pat} are operator expansions on already-set vars —
        # not unguarded references. $VAR and $(cmd) forms are out of scope
        # (set -u catches bare $VAR; $(cmd) is command substitution).
        plain = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")
        assign = re.compile(r"^\s*(?:readonly\s+)?(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=")
        offenders = []
        assigned = set()
        for lineno, line in enumerate(text.splitlines(), 1):
            if (m := assign.match(line)):
                assigned.add(m.group(1))
            for m in UNGUARDED.finditer(line):
                tok = m.group(0)
                if re.search(re.escape(tok) + r":?[-+=?]", line):
                    continue
                # operator expansion? (${VAR<op>...} with op = % or #)
                if not plain.fullmatch(tok):
                    continue
                # plainly assigned earlier in the script → defined under set -u
                fm = plain.fullmatch(tok)
                if fm is None:
                    continue
                var = fm.group(1)
                if var in assigned:
                    continue
                offenders.append(f"line {lineno}: {tok}")
        check("spawn-env", f"{name}: all ${{VAR}} guarded", not offenders,
              "unguarded: " + ", ".join(offenders[:5]))


CONTRACTS = {"message": test_message_contract,
             "catalog": test_catalog,
             "spawn-env": test_spawn_env}


def main():
    ap = argparse.ArgumentParser(description="V2 contract test suite")
    ap.add_argument("--contract", choices=sorted(CONTRACTS), help="run one contract only")
    args = ap.parse_args()
    if args.contract:
        CONTRACTS[args.contract]()
    else:
        for f in CONTRACTS.values():
            f()
    failed = 0
    for contract, name, ok, detail in results:
        mark = "PASS" if ok else "FAIL"
        if not ok:
            failed += 1
        print(f"[{contract}] {mark} {name}" + (f" — {detail}" if detail and not ok else ""))
    print(f"\n{len(results) - failed}/{len(results)} checks green")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
