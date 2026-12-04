# M3 — Hermes ephemeral executor image
# Source: version 1/installation-deployment/M3-Executors-Installation-and-Deployment.md §2a
# or the estate's pinned base; record in image-tags.env
FROM debian:trixie-slim

RUN apt-get update && apt-get -y upgrade && apt-get install -y --no-install-recommends \
      ca-certificates git curl gnupg procps python3 && rm -rf /var/lib/apt/lists/*
# Hermes runtime install (per the owner's Hermes packaging):
# HERMES_INSTALLER_URL is a mandatory build-arg: the estate's pinned Hermes
# installer URL+revision. The build FAILS if unset (no silent defaults).
ARG HERMES_INSTALLER_URL
# Estate change D-24 (2026-12-04): drop the installer's package-download caches
# (pnpm store ~390 MB, uv archive ~310 MB) IN THE SAME LAYER. They are build-time
# only (the runtime env lives in /root/.hermes/installs + tools; verified
# `hermes --version` / `hermes chat --help` still run) and carried third-party
# test fixtures that trivy flags as JWT secrets. An rm in a later layer would not
# shrink the image or hide the files from the layer scan.
RUN test -n "$HERMES_INSTALLER_URL" && curl -fsSL "$HERMES_INSTALLER_URL" | bash \
 && rm -rf /root/.hermes/cache/pnpm /root/.hermes/cache/uv
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
