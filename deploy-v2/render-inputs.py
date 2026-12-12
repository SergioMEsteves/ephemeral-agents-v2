#!/usr/bin/env python3
"""render-inputs.py — validate deploy-v2/inputs.yaml and render the estate files.

Usage:
  python3 deploy-v2/render-inputs.py deploy-v2/inputs.yaml --check
  python3 deploy-v2/render-inputs.py deploy-v2/inputs.yaml --render

--check  validates against inputs.schema.json, verifies every referenced
         key/cert file exists, and asserts no secret-looking values are
         embedded in the yaml (de-identification rule).
--render additionally writes deploy-v2/m0/hosts.env (the install scripts'
         single source of truth for VM names/IPs/VMIDs) and prints the
         per-stage staging plan.

Exit 0 = clean; exit 1 = any validation failure (lists every failure).
"""
import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
SCHEMA = HERE / "inputs.schema.json"

try:
    import yaml  # PyYAML
except ImportError:
    sys.exit("PyYAML required: pip install pyyaml")

# Secret-shaped values that must NEVER appear as literals in inputs.yaml
# (de-identification rule: secrets live in files, referenced by path).
SECRET_PATTERNS = [
    re.compile(r"(ghp|github_pat|sk-|rk-|shpat_)"),
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(r"Bearer\s+[A-Za-z0-9._-]{20,}"),
]
KEYISH_FIELDS = re.compile(r"(key_path|token|secret|password)", re.I)


def load(inputs_path: pathlib.Path):
    return yaml.safe_load(inputs_path.read_text()), inputs_path


def validate(doc) -> list[str]:
    errs = []
    schema = json.loads(SCHEMA.read_text())
    try:
        import jsonschema
        validator = jsonschema.Draft202012Validator(schema)
        for e in sorted(validator.iter_errors(doc), key=lambda e: list(e.absolute_path)):
            loc = ".".join(str(p) for p in e.absolute_path) or "<root>"
            errs.append(f"schema: {loc}: {e.message}")
    except ImportError:
        errs.append("schema: python jsonschema module not installed — structural validation skipped "
                    "(pip install jsonschema); continuing with semantic checks only")

    # Fallback semantic checks (schema module missing)
    roles = [m.get("role") for m in doc.get("machines", [])]
    if sorted(roles) != ["execution", "front_of_house", "memory", "registry", "vault"]:
        errs.append(f"semantic: machines roles = {roles}, expected all five exactly once")

    # Semantic checks that always run
    machines = doc.get("machines", [])
    ips = [m.get("ip") for m in machines]
    if len(set(ips)) != len(ips):
        errs.append(f"semantic: duplicate machine IPs: {ips}")
    names = [m.get("name") for m in machines]
    if len(set(names)) != len(names):
        errs.append(f"semantic: duplicate machine names: {names}")

    # Projects (ADR-0004 §2): unique names, unique pair IPs, IPs not reused.
    # Pooled entries (one shared VM-Xb, N VM-Xa fronts) flatten to one
    # effective pair per Xa — named <pool>-<xa> — before the uniqueness run.
    projects, perrs = flatten_projects(doc)
    errs.extend(perrs)
    pnames = [p.get("name") for p in projects]
    if len(set(pnames)) != len(pnames):
        errs.append(f"semantic: duplicate effective project names: {pnames}")
    # Xa fronts must be unique; a shared VM-Xb pool INTENTIONALLY repeats its
    # ip_xb across flattened pairs, so Xb IPs are only checked against Xa/machine IPs.
    pxa = [p.get("ip_xa") for p in projects]
    if len(set(pxa)) != len(pxa):
        errs.append(f"semantic: duplicate VM-Xa IPs: {pxa}")
    pips = [p.get(k) for p in projects for k in ("ip_xa", "ip_xb")]
    overlap = set(ips) & set(pips)
    if overlap:
        errs.append(f"semantic: project IPs overlap machine IPs: {sorted(overlap)}")
    nr = doc.get("estate", {}).get("name_resolution")
    if nr not in ("pve_dns", "hosts_file"):
        errs.append(f"semantic: estate.name_resolution must be pve_dns|hosts_file, got {nr!r}")

    # De-identification: no secret-shaped literals anywhere in the file
    text = json.dumps(doc)
    for pat in SECRET_PATTERNS:
        if pat.search(text):
            errs.append("de-identification: secret-shaped value found in inputs.yaml — "
                        "secrets are referenced BY PATH only; move the value into the file it points to")
    for k, v in _walk(doc):
        if KEYISH_FIELDS.search(str(k)) and isinstance(v, str) and "path" not in k.lower() and len(v) > 40:
            errs.append(f"de-identification: field '{k}' holds a long literal value — "
                        "path-referencing fields must end in _path")
    return errs


def flatten_projects(doc) -> tuple[list[dict], list[str]]:
    """Normalize the projects block into one effective pair per VM-Xa.

    Two declared shapes (inputs.schema.json projects oneOf):
      dedicated pair — {name, tier, vmid_xa, ip_xa, vmid_xb, ip_xb}
      shared pool    — {name, tier, pool: {vmid_xb, ip_xb},
                        xas: [{name, vmid_xa, ip_xa}, ...]}
    A pool flattens to N pairs named "<pool.name>-<xa.name>", all sharing the
    pool's VM-Xb — the multi-Xa-on-one-shared-Xb layout. Optional per-Xa
    allow_cidrs / ports ride along on each flattened pair.
    """
    errs: list[str] = []
    out: list[dict] = []
    for p in doc.get("projects", []):
        if "pool" in p or "xas" in p:
            pool = p.get("pool") or {}
            xas = p.get("xas") or []
            if not pool.get("ip_xb") or not pool.get("vmid_xb"):
                errs.append(f"semantic: pooled project '{p.get('name')}' needs pool.vmid_xb + pool.ip_xb")
                continue
            if not xas:
                errs.append(f"semantic: pooled project '{p.get('name')}' needs a non-empty xas list")
                continue
            xnames = [x.get("name") for x in xas]
            if len(set(xnames)) != len(xnames) or not all(xnames):
                errs.append(f"semantic: pooled project '{p.get('name')}' xas names must be non-empty and unique: {xnames}")
                continue
            for x in xas:
                out.append({
                    "name": f"{p['name']}-{x['name']}",
                    "tier": p.get("tier"),
                    "vmid_xa": x.get("vmid_xa"),
                    "ip_xa": x.get("ip_xa"),
                    "vmid_xb": pool["vmid_xb"],
                    "ip_xb": pool["ip_xb"],
                    "allow_cidrs": x.get("allow_cidrs") or p.get("allow_cidrs"),
                    "ports": x.get("ports") or p.get("ports"),
                    "pooled": True,
                })
        else:
            q = dict(p)
            q.setdefault("pooled", False)
            out.append(q)
    return out, errs


def _project_ports(project, doc) -> dict:
    """Effective host ports for a flattened project: per-project overrides
    win, estate-wide ports block is the default."""
    p = doc["ports"]
    o = project.get("ports") or {}
    return {
        "pipeline_gateway": o.get("pipeline_gateway", p["pipeline_gateway"]),
        "cos_backend": o.get("cos_backend", p["cos_backend"]),
        "broker_amqp": o.get("broker_amqp", 5672),
        "temporal": o.get("temporal", 7233),
        "broker_mgmt": o.get("broker_mgmt", p["broker_mgmt"]),
    }


def _walk(doc, prefix=""):
    if isinstance(doc, dict):
        for k, v in doc.items():
            yield k, v
            yield from _walk(v, f"{prefix}.{k}")
    elif isinstance(doc, list):
        for item in doc:
            yield from _walk(item, prefix)


def check_files(doc) -> list[str]:
    errs = []
    import os
    refs = [
        ("ssh.key_path", doc.get("ssh", {}).get("key_path")),
        ("github.app_key_path", doc.get("github", {}).get("app_key_path")),
        ("model.provider_key_path", doc.get("model", {}).get("provider_key_path")),
    ]
    emb = doc.get("embedding") or {}
    if emb.get("enabled") and emb.get("provider_key_path"):
        refs.append(("embedding.provider_key_path", emb["provider_key_path"]))
    for name, path in refs:
        if path and not os.path.exists(os.path.expanduser(str(path))):
            errs.append(f"file: {name} -> {path}: file does not exist")
    return errs


def _model_access_lines(doc) -> list[str]:
    """llm-proxy provider-access config, rendered as env vars (NO key value —
    the key stays on disk at model.provider_key_path / in the vault)."""
    a = doc["model"].get("provider_access") or {}
    lines = [f"MODEL_ACCESS_MODE={a.get('mode', 'openrouter')}"]
    lines.append(f"MODEL_UPSTREAM_URL={a.get('upstream_url', '')}")
    lines.append(f"MODEL_REFERER={a.get('referer', '')}")
    lines.append(f"MODEL_TITLE={a.get('title', '')}")
    return lines


def render_hosts_env(doc) -> str:
    lines = [
        "# hosts.env — GENERATED by render-inputs.py from inputs.yaml. Do not hand-edit;",
        "# edit inputs.yaml and re-render. Gitignored; the single source of truth",
        "# for VM names/IPs/VMIDs. Every script auto-loads it.",
        f"# estate: {doc['estate']['name']}  (name resolution: {doc['estate']['name_resolution']})",
        "",
    ]
    role_env = {"front_of_house": "VM_XA", "execution": "VM_XB",
                "memory": "VM_HINDSIGHT", "registry": "VM_REGISTRY",
                "vault": "VM_VAULT"}
    for m in doc["machines"]:
        var = role_env[m["role"]]
        lines.append(f"# {m['role']}")
        lines.append(f"{var}={m['ip']}")
        lines.append(f"{var}_NAME={m['name']}")
        lines.append(f"{var}_VMID={m['vmid']}")
        lines.append("")
    # Projects (ADR-0004 §2): one project = one (VM-Xa, VM-Xb) pair.
    # ADDITIVE: project vars are namespaced PROJECT_<NAME>_* so existing
    # hosts.env consumers (VM_XA/VM_XB/VM_HINDSIGHT/VM_REGISTRY/ENGINE/...)
    # are untouched; project pair install scripts read the namespaced vars.
    projects, _ = flatten_projects(doc)   # validated already — errors would have exited
    for p in projects:
        safe = re.sub(r"[^A-Za-z0-9]", "_", p["name"]).upper()
        tag = " (shared VM-Xb pool)" if p.get("pooled") else ""
        lines.append(f"# project: {p['name']} (tier: {p['tier']}){tag}")
        lines.append(f"PROJECT_{safe}_VMID_XA={p['vmid_xa']}")
        lines.append(f"PROJECT_{safe}_IP_XA={p['ip_xa']}")
        lines.append(f"PROJECT_{safe}_VMID_XB={p['vmid_xb']}")
        lines.append(f"PROJECT_{safe}_IP_XB={p['ip_xb']}")
        if p.get("allow_cidrs"):
            lines.append(f"PROJECT_{safe}_ALLOW_CIDRS={','.join(p['allow_cidrs'])}")
        lines.append("")
    # Container engine: podman = ROOTLESS Podman on the EXECUTION VM only;
    # every other VM is Docker (see decision-log.md). The install scripts
    # read ENGINE from hosts.env and branch on it for vm-xb commands.
    lines.append(f"ENGINE={doc['config']['engine']}")
    lines.append("")
    lines.append("# Ports (host-published)")
    for name, val in doc["ports"].items():
        lines.append(f"PORT_{name.upper()}={val}")
    lines.append("")
    c = doc["config"]
    lines += [
        f"EA_TTL_DEFAULT={c['ttl_default']}",
        f"MAX_PARALLEL_AGENTS={c['max_parallel_agents']}",
        f"REGISTRY_GC_KEEP_LAST={c['registry_gc_keep_last']}",
        f"REGISTRY_DISK_ALERT_PCT={c['registry_disk_alert_pct']}",
        f"ISOLATION_TIER={c['isolation_tier']}",
        "",
    ]
    g = doc["github"]
    lines += [f"GITHUB_ORG={g['org']}", f"GITHUB_APP_ID={g['app_id']}",
              f"ROSTER_REPO={g['repos']['roster']}",
              f"ROSTER_REF={g['repos'].get('roster_ref', '')}",
              f"WIKI_REPO={g['repos']['wiki']}",
              f"DEMO_REPO={g['repos']['demo']}", f"MODEL_PROVIDER={doc['model']['provider']}",
              f"MODEL_DEFAULT={doc['model']['default_model']}",
              *_model_access_lines(doc)]
    return "\n".join(lines) + "\n"


def render_project_hosts_env(doc, project) -> str:
    """Per-project hosts.env for the project pair role scripts
    (deploy-v2/project/hosts.env — see project/hosts.env.example for the
    full contract). Derived from inputs.yaml, never hand-edited."""
    safe = re.sub(r"[^A-Za-z0-9]", "_", project["name"]).lower()
    c, g = doc["config"], doc["github"]
    ports = _project_ports(project, doc)
    lines = [
        "# hosts.env — GENERATED by render-inputs.py from inputs.yaml. Do not hand-edit;",
        f"# project: {project['name']} (tier: {project['tier']})",
        "",
        f"PROJECT_NAME={project['name']}",
        "",
        "# --- the pair",
        f"VM_XA={project['ip_xa']}",
        f"VM_XB={project['ip_xb']}",
        f"VMID_XA={project['vmid_xa']}",
        f"VMID_XB={project['vmid_xb']}",
        "",
        "# --- shared spine the pair consumes",
        f"IP_HINDSIGHT={next(m['ip'] for m in doc['machines'] if m['role'] == 'memory')}",
        f"IP_REGISTRY={next(m['ip'] for m in doc['machines'] if m['role'] == 'registry')}",
        f"VAULT_URL=https://{next(m['ip'] for m in doc['machines'] if m['role'] == 'vault')}",
        f"INFISICAL_PROJECT_ID=<fill: per-project scope project id>",
        "INFISICAL_ENVIRONMENT=production",
        "INFISICAL_TOKEN_FILE=deploy-v2/project/.infisical-token",
        "",
        f"ENGINE={c['engine']}",
        # Per-project ports: overrides win; estate-wide ports block is the
        # default. Each Xa front is deployable with distinct ports — required
        # when several fronts share ONE VM-Xb (shared pool).
        f"PORT_PIPELINE_GATEWAY={ports['pipeline_gateway']}",
        f"PORT_COS_BACKEND={ports['cos_backend']}",
        f"PORT_BROKER_AMQP={ports['broker_amqp']}",
        f"PORT_TEMPORAL={ports['temporal']}",
        f"PORT_BROKER_MGMT={ports['broker_mgmt']}",
        # Firewall allow-list: one or more CIDRs (comma-separated when more
        # than one) that may reach the pair's published ports.
        f"GATEWAY_ALLOW_CIDR={','.join(project.get('allow_cidrs') or ['192.0.2.0/24'])}",
        f"EA_NET=172.18.0.0/16",
        f"PODMAN_ALIAS=192.0.2.15",
        f"IMAGE_TAG=1.0.0",
        "",
        f"GITHUB_ORG={g['org']}",
        f"ROSTER_REPO={g['repos']['roster']}",
        f"ROSTER_REF={g['repos'].get('roster_ref', '')}",
        f"WIKI_REPO={g['repos']['wiki']}",
        f"DEMO_REPO={g['repos']['demo']}",
        f"MODEL_PROVIDER={doc['model']['provider']}",
        f"MODEL_DEFAULT={doc['model']['default_model']}",
        *_model_access_lines(doc),
    ]
    return "\n".join(lines) + "\n"


def staging_plan(doc) -> list[str]:
    g, m = doc["github"], doc["model"]
    # engine choice (config.engine): podman = rootless Podman on the EXECUTION
    # VM only; every other VM stays Docker (see decision-log.md).
    engine = doc["config"]["engine"]
    eng = {"front_of_house": "docker", "execution": engine,
           "memory": "docker", "registry": "docker", "vault": "docker"}
    lines = [
        "STAGING PLAN (runbook stage order; secrets staged 0600, gitignored):",
        f"  S0   hosts.env written — {g['org']} estate, 5 machines + {len(doc.get('projects', []))} project pair(s)",
        "  S0   container engine per VM: "
        + ", ".join(f"{mm['name']}={eng[mm['role']]}" for mm in doc["machines"])
        + ("  (rootless podman on the execution VM only)" if engine == "podman" else ""),
        f"  S1   registry basic-auth + CA minted on the registry VM -> deploy-v2/.env.registry",
        f"  S3   broker password minted -> deploy-v2/m0 (rabbitmq compose env)",
        f"  S6   model key {m['provider_key_path']} -> llm-proxy (executor class) + VM-Xa cos.env (CoS class);",
        "       CoS session token minted on VM-Xa -> paste once into the Desktop connection",
        f"  S5   Hindsight write/read tokens minted -> cos.env / deploy-v2/m4/.env",
        f"  exec App key {g['app_key_path']} -> execution VM /opt/ea/secrets/app-key.pem (tmpfs 0600)",
        f"  demo repo {g['repos']['demo']} must have the GitHub App installed",
    ]
    return lines


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[2] not in ("--check", "--render"):
        print(__doc__)
        return 1
    inputs_path = pathlib.Path(sys.argv[1])
    if not inputs_path.exists():
        print(f"FAIL: {inputs_path} not found — copy inputs.yaml.example first")
        return 1
    doc, _ = load(inputs_path)
    errs = validate(doc) + check_files(doc)
    if errs:
        print(f"FAIL: {len(errs)} problem(s) in {inputs_path}:")
        for e in errs:
            print(f"  - {e}")
        return 1
    print(f"OK: {inputs_path} valid; all referenced files exist; no embedded secrets")
    for line in staging_plan(doc):
        print(line)
    if sys.argv[2] == "--render":
        hosts = HERE / "m0" / "hosts.env"
        hosts.parent.mkdir(parents=True, exist_ok=True)
        hosts.write_text(render_hosts_env(doc))
        hosts.chmod(0o600)
        print(f"WROTE {hosts} (0600) — re-run the m0 --check-only gate to confirm the scripts see it")
        # Per-project pair inputs (ADR-0004 §2): hosts.env.<name> for every
        # project; the FIRST project also becomes the active
        # deploy-v2/project/hosts.env. deploy.sh --project <name> re-points
        # the active file at any listed project before running the pair.
        proj_dir = HERE / "project"
        proj_dir.mkdir(parents=True, exist_ok=True)
        # Flattened view: a shared VM-Xb pool renders one hosts.env per Xa
        # front (named <pool>-<xa>), all pointing at the pool's shared VM-Xb.
        projects = flatten_projects(doc)[0]
        for p in projects:
            sname = re.sub(r"[^A-Za-z0-9]", "_", p["name"]).lower()
            pf = proj_dir / f"hosts.env.{sname}"
            pf.write_text(render_project_hosts_env(doc, p))
            pf.chmod(0o600)
            print(f"WROTE {pf} (0600)")
        if projects:
            active = proj_dir / "hosts.env"
            active.write_text(render_project_hosts_env(doc, projects[0]))
            active.chmod(0o600)
            print(f"WROTE {active} (0600) — active project: {projects[0]['name']}"
                  + (" (use deploy.sh --project <name> to switch)" if len(projects) > 1 else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
