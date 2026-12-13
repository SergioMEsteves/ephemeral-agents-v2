#!/usr/bin/env python3
"""validate-scaffold.py — assert a stamped project repo against the
MANAGER's actual manifest-validation rules (ADR-0007 D-scaffold-validate).

The gate is the real validator, not a shape copy: what is checked here is
what the manager/pipeline actually reads (V2-M1-cos-design.md §10):

  - project.yaml parses as YAML (PyYAML when installed; otherwise a
    minimal built-in parser for the manifest's simple block-style subset);
  - every field the manager reads is present with a valid value:
      project (non-empty), project_type (code|legal|business|research|
      custom), isolation_tier (xlg|xsm), max_parallel_agents (int >= 1),
      repos (list; each entry name/url/role with role in
      primary|docs|infrastructure, unique names, exactly one primary,
      non-empty url);
  - every declared repo exists as a path (the primary repo by convention
    is the stamped repo root itself; any entry with an explicit `path:`
    must exist on disk);
  - `requirements_standard` (optional) — when declared, must be a
    non-empty string pointing at a file that exists in the repo (the
    organization's own requirements convention; D-requirements-standard);
  - `toolchains` (optional list, ADR-0014 OQ-T1 — list from day one) —
    each declared block: `version` non-empty (the exact pin),
    `packages` non-empty list of strings, `commands.build` and
    `commands.test` required plain non-empty strings, `commands.lint`
    optional (OQ-T3: warn-only at the gate), `notes` optional string.
    Absent = the project declares no toolchain (pre-ADR-0014 stamps
    keep validating).
  - the required scaffold files exist and are non-trivial (> 0
    meaningful bytes);
  - requirements/traceability.md carries its table skeleton.

Usage:
  validate-scaffold.py <stamped-repo-root>
  validate-scaffold.py --self-test [template-dir]

--self-test stamps the template the way deploy-v2/init-project.sh does
(into a temp dir, placeholders filled) and validates that copy. Exits 0
on success, 1 with a printed failure list otherwise.
"""

import os
import re
import shutil
import sys
import tempfile

# --- the manager-read enum values (mirrored from the Go/inputs layer) ---
PROJECT_TYPES = ("code", "legal", "business", "research", "custom")
ISOLATION_TIERS = ("xlg", "xsm")          # inputs.schema.json enum (ADR-0002)
REPO_ROLES = ("primary", "docs", "infrastructure")

# Scaffold files that must exist and carry meaningful content. Paths are
# relative to the stamped repo root. ( adr/ and deliverables/ subfolders
# are created by the project itself; only their READMEs are required. )
REQUIRED_FILES = [
    "project.yaml",
    "README.md",
    "decision-log.md",
    "WORKING-STATE.md",
    "ISSUE-LEDGER.md",
    "requirements/README.md",
    "requirements/business/README.md",
    "requirements/behavioral/README.md",
    "requirements/behavioral/spec-template.md",
    "requirements/traceability.md",
    "verification/README.md",
    "verification/tests/README.md",
    "verification/compliance/README.md",
    "verification/review/README.md",
    "deliverables/README.md",
    "standards/README.md",
    "standards/design/README.md",
    "standards/ui-styling/README.md",
    "standards/coding/README.md",
    "adr/README.md",
    "reports/README.md",
    "docs/README.md",
]

MIN_MEANINGFUL_BYTES = 40  # README skeletons are short, but not this short


# ---------------------------------------------------------------- YAML ---
def _try_pyyaml(text):
    """Parse with PyYAML; returns (data, None) or (None, error string)."""
    try:
        import yaml  # type: ignore
    except ImportError:
        return None, "pyyaml not available"
    try:
        return yaml.safe_load(text), None
    except Exception as exc:  # yaml.YAMLError and friends
        return None, f"YAML parse error: {exc}"


class _MiniYamlError(Exception):
    pass


def _mini_scalar(tok):
    tok = tok.strip()
    if tok and tok[0] in "\"'" and tok[-1] == tok[0] and len(tok) >= 2:
        return tok[1:-1]
    if tok.startswith("[") and tok.endswith("]"):
        inner = tok[1:-1].strip()
        return [t.strip() for t in inner.split(",")] if inner else []
    try:
        return int(tok)
    except ValueError:
        pass
    try:
        return float(tok)
    except ValueError:
        pass
    if tok in ("true", "True"):
        return True
    if tok in ("false", "False"):
        return False
    if tok in ("null", "~", ""):
        return None
    return tok


def _mini_parse(text):
    """Minimal block-style YAML parser for the manifest subset: nested
    mappings and block sequences at any depth (2-space indents), sequence
    items whose first key rides the dash, and block scalars (>, |).
    Inline comments are stripped. Enough for project.yaml — including the
    ADR-0014 `toolchains` list (nested lists/mappings inside sequence
    items) — NOT a general YAML implementation."""
    lines = []
    for raw in text.splitlines():
        stripped = raw
        # strip comment lines / trailing comments (naive: no quoting of #)
        out = ""
        in_q = None
        for ch in stripped:
            if in_q:
                out += ch
                if ch == in_q:
                    in_q = None
            elif ch in "\"'":
                in_q = ch
                out += ch
            elif ch == "#":
                break
            else:
                out += ch
        stripped = out.rstrip()
        if not stripped.strip():
            lines.append((None, None))
            continue
        indent = len(stripped) - len(stripped.lstrip(" "))
        lines.append((indent, stripped.strip()))

    def parse_block(idx, min_indent):
        """Parse a nested block (mapping or sequence). Returns (value, next_idx)."""
        # find first content line
        while idx < len(lines) and lines[idx][0] is None:
            idx += 1
        if idx >= len(lines):
            return None, idx
        base = lines[idx][0]
        if base < min_indent:
            return None, idx
        if lines[idx][1].startswith("- "):
            return _parse_seq(idx, base)
        return _parse_map(idx, base)

    def _parse_seq(idx, base):
        """Parse a block sequence whose items start with '- ' at `base`."""
        seq = []
        while idx < len(lines) and lines[idx][0] == base and \
                lines[idx][1].startswith("- "):
            item_text = lines[idx][1][2:]
            if ":" in item_text:
                # sequence of mappings: first key on the dash line
                key, _, val = item_text.partition(":")
                val = val.strip()
                item = {}
                idx += 1
                if val:
                    item[key.strip()] = _mini_scalar(val)
                else:
                    # value is a nested block (list or mapping)
                    nested, idx2 = parse_block(idx, base + 1)
                    idx = idx2
                    item[key.strip()] = nested
                # remaining keys of this item sit at deeper indent as a
                # mapping (e.g. `packages:`/`commands:` after `version:`,
                # whether or not the first key carried a nested block)
                if idx < len(lines) and lines[idx][0] is not None \
                        and lines[idx][0] > base \
                        and not lines[idx][1].startswith("- "):
                    sub, idx = _parse_map(idx, lines[idx][0])
                    item.update(sub)
                seq.append(item)
            else:
                seq.append(_mini_scalar(item_text))
                idx += 1
        return seq, idx

    def _parse_map(idx, base):
        mapping = {}
        while idx < len(lines):
            indent, content = lines[idx]
            if indent is None:
                idx += 1
                continue
            if indent < base:
                break
            if indent > base:
                raise _MiniYamlError(f"unexpected indent at line {idx + 1}")
            key, _, val = content.partition(":")
            val = val.strip()
            if val in ("", ">", ">-", "|", "|-", "|+", ">+"):
                # nested block, empty value, or block scalar
                idx += 1
                if val:  # block scalar: fold deeper-indented lines to text
                    text_lines = []
                    while idx < len(lines) and lines[idx][0] is not None \
                            and lines[idx][0] > base:
                        text_lines.append(lines[idx][1])
                        idx += 1
                    mapping[key.strip()] = "\n".join(text_lines).strip()
                    continue
                nested, idx = parse_block(idx, base + 1)
                mapping[key.strip()] = nested
            else:
                mapping[key.strip()] = _mini_scalar(val)
                idx += 1
        return mapping, idx

    value, idx = parse_block(0, 0)
    if idx < len(lines) and lines[idx][0] is not None:
        raise _MiniYamlError(f"unparsed content near line {idx + 1}")
    return value


def parse_manifest(text):
    """Parse project.yaml text; returns (data, None) or (None, error)."""
    data, err = _try_pyyaml(text)
    if err is None:
        return data, None
    try:
        return _mini_parse(text), None
    except _MiniYamlError as exc:
        return None, f"YAML parse error: {exc}"


# ------------------------------------------------------------- checks ----
def check_manifest(root, failures):
    path = os.path.join(root, "project.yaml")
    if not os.path.isfile(path):
        failures.append("project.yaml missing")
        return None
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError as exc:
        failures.append(f"project.yaml unreadable: {exc}")
        return None
    data, err = parse_manifest(text)
    if err or not isinstance(data, dict):
        failures.append(f"project.yaml does not parse as a mapping: {err or 'not a mapping'}")
        return None

    # project name
    name = data.get("project")
    if not isinstance(name, str) or not name.strip():
        failures.append("project.yaml: 'project' (name) missing or empty")

    # enums the manager reads
    ptype = data.get("project_type")
    if ptype not in PROJECT_TYPES:
        failures.append(
            f"project.yaml: project_type {ptype!r} outside {list(PROJECT_TYPES)}")
    tier = data.get("isolation_tier")
    if tier not in ISOLATION_TIERS:
        failures.append(
            f"project.yaml: isolation_tier {tier!r} outside {list(ISOLATION_TIERS)}")

    mpa = data.get("max_parallel_agents")
    if isinstance(mpa, bool) or not isinstance(mpa, int) or mpa < 1:
        failures.append(
            f"project.yaml: max_parallel_agents {mpa!r} is not an integer >= 1")

    # repos: the manager validates repo_target against this list
    repos = data.get("repos")
    if not isinstance(repos, list) or not repos:
        failures.append("project.yaml: 'repos' missing or empty (need at least one primary)")
    else:
        names = []
        primaries = 0
        for i, entry in enumerate(repos):
            if not isinstance(entry, dict):
                failures.append(f"project.yaml: repos[{i}] is not a mapping")
                continue
            rname = entry.get("name")
            rurl = entry.get("url")
            rrole = entry.get("role")
            if not rname or not str(rname).strip():
                failures.append(f"project.yaml: repos[{i}].name missing/empty")
            else:
                names.append(str(rname))
            if not rurl or not str(rurl).strip():
                failures.append(f"project.yaml: repos[{i}].url missing/empty")
            if rrole not in REPO_ROLES:
                failures.append(
                    f"project.yaml: repos[{i}].role {rrole!r} outside "
                    f"{list(REPO_ROLES)}")
            elif rrole == "primary":
                primaries += 1
            # declared repos exist as paths: primary = the stamped root;
            # any entry with an explicit path must exist on disk
            rpath = entry.get("path")
            if rpath:
                full = os.path.join(root, str(rpath))
                if not os.path.exists(full):
                    failures.append(
                        f"project.yaml: repos[{i}] path {rpath!r} does not exist")
        if len(names) != len(set(names)):
            failures.append("project.yaml: duplicate repo names")
        if primaries != 1:
            failures.append(
                f"project.yaml: exactly one role=primary repo required; found {primaries}")

    # requirements_standard (optional, D-requirements-standard): when
    # declared it is a repo-relative pointer to the organization's own
    # requirements convention — the pointer must resolve; its CONTENT is
    # the organization's responsibility, never validated here.
    std = data.get("requirements_standard")
    if std is not None:
        if not isinstance(std, str) or not std.strip():
            failures.append(
                "project.yaml: requirements_standard declared but empty "
                "(use a repo-relative path, or remove the field)")
        else:
            full = os.path.join(root, std)
            if not os.path.isfile(full):
                failures.append(
                    f"project.yaml: requirements_standard {std!r} does not "
                    "exist in the repo (incorporate the document first)")
    check_toolchains(data, failures)
    return data


# ------------------------------------------------------------------ tests --
# Table-driven cases for the ADR-0014 manifest rules (run with --self-test).
# Each case is project.yaml-shaped YAML validated through the SAME parser +
# checker the manager's manifest rules use (D-scaffold-validate).
TOOLCHAIN_MANIFEST_CASES = [
    # (label, yaml-suffix appended to a minimal valid manifest, expect_failures)
    ("valid single block", """
toolchains:
  - version: "1.22.5"
    packages:
      - pkgbuild
    commands:
      lint: lint ./...
      build: build ./...
      test: test ./...
    notes: >
      Free-text for reviewers; never executed, never parsed.
""", False),
    ("valid multi-block list", """
toolchains:
  - version: "1.22.5"
    packages:
      - pkgbuild
    commands:
      build: build ./...
      test: test ./...
  - version: "3.11.0"
    packages:
      - pkgtwo
    commands:
      lint: check ./...
      build: build2 ./...
      test: test2 ./...
""", False),
    ("missing pinned version", """
toolchains:
  - packages:
      - pkgbuild
    commands:
      build: build ./...
      test: test ./...
""", True),
    ("empty packages", """
toolchains:
  - version: "1.22.5"
    packages: []
    commands:
      build: build ./...
      test: test ./...
""", True),
    ("missing build command", """
toolchains:
  - version: "1.22.5"
    packages:
      - pkgbuild
    commands:
      test: test ./...
""", True),
    ("missing test command", """
toolchains:
  - version: "1.22.5"
    packages:
      - pkgbuild
    commands:
      build: build ./...
""", True),
    # OQ-T3: lint absent → valid; the gate treats lint as warn-only.
    ("lint absent is warn-only (valid)", """
toolchains:
  - version: "1.22.5"
    packages:
      - pkgbuild
    commands:
      build: build ./...
      test: test ./...
""", False),
]

MIN_VALID_MANIFEST = """project: self-test
project_type: code
isolation_tier: xlg
max_parallel_agents: 5
repos:
  - name: self-test
    url: github.com/example/self-test
    role: primary
"""


def manifest_rule_self_tests():
    """Run the ADR-0014 manifest-rule cases through parse_manifest +
    check_toolchains. Returns a list of failure strings."""
    failures = []
    for label, suffix, expect_fail in TOOLCHAIN_MANIFEST_CASES:
        data, err = parse_manifest(MIN_VALID_MANIFEST + suffix)
        if err:
            failures.append(f"[{label}] manifest does not parse: {err}")
            continue
        local = []
        check_toolchains(data, local)
        if expect_fail and not local:
            failures.append(f"[{label}] expected rejection, got none")
        elif not expect_fail and local:
            failures.append(f"[{label}] expected valid, rejected: {local}")
        # every reported failure must name the offending field path
        for f in local:
            if "toolchains" not in f:
                failures.append(f"[{label}] failure does not name the field: {f}")
    return failures


# ADR-0014 (OQ-T1 ruling: `toolchains` is a LIST schema from day one).
# Declarative strings all the way down: the estate never learns a language
# name — every field here is an opaque string consumed, not understood.
def check_toolchains(data, failures):
    """Validate the optional `toolchains` list in the parsed manifest.
    Deterministic errors name the offending field path."""
    toolchains = data.get("toolchains")
    if toolchains is None:
        return  # absent: no toolchain declared — nothing to check
    if not isinstance(toolchains, list):
        failures.append(
            "project.yaml: 'toolchains' must be a list of toolchain blocks "
            f"(got {type(toolchains).__name__})")
        return
    for i, tc in enumerate(toolchains):
        if not isinstance(tc, dict):
            failures.append(f"project.yaml: toolchains[{i}] is not a mapping")
            continue
        # version: the exact pin — required, non-empty (D-tool-pin)
        version = tc.get("version")
        if not isinstance(version, str) or not version.strip():
            failures.append(
                f"project.yaml: toolchains[{i}].version missing/empty — "
                "pin the exact version (D-tool-pin)")
        # packages: non-empty list of strings (mechanism-neutral install
        # strings)
        packages = tc.get("packages")
        if not isinstance(packages, list) or not packages:
            failures.append(
                f"project.yaml: toolchains[{i}].packages must be a "
                "non-empty list of package strings")
        else:
            for j, pkg in enumerate(packages):
                if not isinstance(pkg, str) or not pkg.strip():
                    failures.append(
                        f"project.yaml: toolchains[{i}].packages[{j}] "
                        "is not a non-empty string")
        # commands: build + test REQUIRED plain strings; lint optional
        # (OQ-T3: warn-only at the gate); notes optional string.
        commands = tc.get("commands")
        if not isinstance(commands, dict):
            failures.append(
                f"project.yaml: toolchains[{i}].commands missing or not a "
                "mapping (commands.build and commands.test are required)")
        else:
            for req in ("build", "test"):
                val = commands.get(req)
                if not isinstance(val, str) or not val.strip():
                    failures.append(
                        f"project.yaml: toolchains[{i}].commands.{req} "
                        "missing/empty — required plain string")
            lint = commands.get("lint")
            if lint is not None and (not isinstance(lint, str) or not lint.strip()):
                failures.append(
                    f"project.yaml: toolchains[{i}].commands.lint must be "
                    "a plain string when declared (or remove the field)")
        notes = tc.get("notes")
        if notes is not None and not isinstance(notes, str):
            failures.append(
                f"project.yaml: toolchains[{i}].notes must be a string "
                "(free text for reviewers; never executed, never parsed)")


def check_required_files(root, failures):
    for rel in REQUIRED_FILES:
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            failures.append(f"missing required scaffold file: {rel}")
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                body = fh.read()
        except OSError as exc:
            failures.append(f"unreadable scaffold file {rel}: {exc}")
            continue
        if len(body.strip()) < MIN_MEANINGFUL_BYTES:
            failures.append(
                f"trivial/empty scaffold file: {rel} "
                f"(< {MIN_MEANINGFUL_BYTES} meaningful bytes)")


def check_traceability(root, failures):
    path = os.path.join(root, "requirements", "traceability.md")
    if not os.path.isfile(path):
        return  # already reported by check_required_files
    with open(path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    header_cells = ["business requirement", "behavioral spec",
                    "work package", "verification evidence", "deliverable"]
    header_row = next((ln for ln in text.splitlines()
                       if all(cell in ln.lower() for cell in header_cells)), None)
    if header_row is None:
        failures.append(
            "traceability.md: no table header (business requirement / "
            "behavioral spec / work package / verification evidence / deliverable)")
    if not re.search(r"^\s*\|[\s:|-]+\|\s*$", text, re.M):
        failures.append("traceability.md: table skeleton missing (no |---| separator row)")


def validate_repo(root, label=""):
    root = os.path.abspath(root)
    failures = []
    if not os.path.isdir(root):
        return [f"{label}: repo root {root} does not exist"]
    check_manifest(root, failures)
    check_required_files(root, failures)
    check_traceability(root, failures)
    return failures


# ------------------------------------------------------------ self-test --
def stamp_template(template_dir, project_name, project_type, target):
    """Fill <project-name>/<project-type> placeholders the way
    init-project.sh does; returns the stamped path."""
    for dirpath, dirnames, filenames in os.walk(template_dir):
        dirnames[:] = [d for d in dirnames if d != "__pycache__"]
        rel = os.path.relpath(dirpath, template_dir)
        dest = os.path.join(target, rel) if rel != "." else target
        os.makedirs(dest, exist_ok=True)
        for fname in filenames:
            src = os.path.join(dirpath, fname)
            dst = os.path.join(dest, fname)
            if fname.endswith((".pyc", ".pyo")) or fname == "validate-scaffold.py":
                continue  # binaries / the validator itself do not ship in a stamp
            try:
                with open(src, encoding="utf-8") as fh:
                    raw = fh.read()
            except UnicodeDecodeError:
                continue  # non-text file: copied verbatim, not substituted
            text = raw.replace("<project-name>", project_name)
            text = text.replace("<project-type>", project_type)
            with open(dst, "w", encoding="utf-8") as fh:
                fh.write(text)


def self_test(template_dir):
    failures = []
    tmp = tempfile.mkdtemp(prefix="scaffold-self-test-")
    try:
        target = os.path.join(tmp, "stamped")
        stamp_template(template_dir, "self-test-project", "code", target)
        failures = validate_repo(target, label="self-test stamped copy")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return failures


def main(argv):
    if "--self-test" in argv:
        args = [a for a in argv if a != "--self-test"]
        template_dir = args[1] if len(args) > 1 else os.path.dirname(
            os.path.abspath(__file__))
        failures = self_test(template_dir)
        failures += manifest_rule_self_tests()
        label = f"SELF-TEST ({template_dir})"
    elif len(argv) == 2:
        failures = validate_repo(argv[1])
        label = argv[1]
    else:
        print(__doc__)
        return 2
    if failures:
        print(f"FAIL {label} — {len(failures)} failure(s):")
        for f in failures:
            print(f"  - {f}")
        return 1
    print(f"OK {label} — scaffold valid against the manager's manifest rules")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
