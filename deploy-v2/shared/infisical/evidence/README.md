# infisical/evidence/ — captured at run time

This directory is **empty in the repository on purpose**. Evidence is
captured by `install.sh` at deployment time and written here:

- `smoke.log` — one line per smoke assertion (ADR-0004 §4): timestamp,
  PASS/FAIL, label, expected vs actual. The script exits non-zero on the
  first FAIL, so a complete log means the whole suite passed.
- `ufw-policy.log` — the LAN-only firewall policy that was applied (the
  allowlist is recorded as the hosts.env placeholder values, never real IPs).
- `scopes.log` — per-project secret scopes ensured on the vault.
- `bootstrap-state.log` — bootstrap handoff notes (first-run env staging).

Nothing here is committed; the directory ships with this README only so the
evidence location is discoverable. See `../install.sh` for the suite.
