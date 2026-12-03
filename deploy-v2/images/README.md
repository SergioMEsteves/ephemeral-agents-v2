# deploy-v2/images/ — executor image lifecycle (ADR-0006)

The two UPSTREAM-pinned executor images (`ea/hermes-ephemeral`,
`ea/claude-coder`) are refreshed ONLY through this path:

- `ea-img-check.sh` — the 24-hour upstream probe (D-img-check-cron).
  NOTIFY-ONLY: compares the latest upstream versions (GitHub releases for
  Hermes, npm dist-tags for Claude Code) against `versions.env` and, on
  drift, emits REFRESH-AVAILABLE (logger + marker for the watchdog/
  dashboard channel). Install on the build host:
  `cron: 17 4 * * * <repo>/deploy-v2/images/ea-img-check.sh --quiet`
- `refresh.sh <hermes|claude-code> <new-tag> [--approve]` — the only path
  to a new tag: deterministic cache-bust build (ledger 17), trivy,
  gate-before-push on ONE pair (pair smoke + E2E; failure leaves the
  registry untouched), then push + update `versions.env`. Immutable tags;
  the previous tag remains the instant rollback.
- `versions.env` — the canonical pins (tracked). Authorization per OQ-I2:
  agent-proposed + owner approval; PATCH-level bumps standing-approved;
  MINOR/MAJOR explicit.

Authorization note (acceptance record): the hermes executor Dockerfile's
installer default is LATEST-at-build — until the installer URL is pinned to
a revision, a pair build can put different Hermes code under the same tag.
The refresh path always pins; the role-script default inherits the pin from
`versions.env` at the next build-host pass.
