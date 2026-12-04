#!/usr/bin/env bash
# S2 Images — fresh-estate path ("build/ship the 9 service images ea-named").
# rename-to-ea.sh step1 is the RE-TAG path: it needs pre-rename poc/* images already in the
# registry, which a fresh estate (ditb-v1, registry created in S1) does not have.
# Builds exactly as m1..m5 install.sh do (same Dockerfiles, contexts, build-args), tags
# ea/<img>:1.0.0, pushes to the S1 registry, then verifies per image:
#   local push digest == registry manifest digest == digest pulled on vm-xb  (hard-fail on mismatch)
set -euo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2; D="$REPO/deploy-v2"
. "$D/m0/hosts.env"
RH="$VM_REGISTRY:${PORT_REGISTRY:-5000}"; TAG=1.0.0
HERMES_INSTALLER_URL="${HERMES_INSTALLER_URL:-https://hermes-agent.nousresearch.com/install.sh}"
CLAUDE_CODE_VERSION="${CLAUDE_CODE_VERSION:-2.1.318}"
EV="$D/m0/evidence/s2-images-ditb-v1-$(date +%Y%m%d)${ONLY:+-partial}.txt"
log(){ printf '[s2 %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "FAIL: $*"; exit 1; }

# registry login for the workstation's docker (Docker Desktop daemon): CA + creds
pass(){ grep '^REGISTRY_PASS=' "$D/.env.registry" | cut -d= -f2 | tr -d '\n'; }
USER_R="$(grep '^REGISTRY_USER=' "$D/.env.registry" | cut -d= -f2)"

# ONLY="a b" rebuilds just those build units (others reuse the local image); gate always covers all 9
b(){ if [ -n "${ONLY:-}" ] && ! [[ " $ONLY " == *" $1 "* ]]; then log "skip build $1 (reuse)"; return 0; fi
     log "build $1${NO_CACHE:+ (no-cache, pull)}"; shift; docker build -q ${NO_CACHE:+--no-cache --pull} "$@" >/dev/null; }  # NO_CACHE=1: fresh base + apt layers (D-29)
# vm-xb engine: rootless podman as poc when ENGINE=podman (hosts.env)
xb(){ if [ "${ENGINE:-docker}" = podman ]; then echo 'sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'; else echo docker; fi; }
if [ "${SKIP_BUILD:-0}" != 1 ]; then
b topic-bridge    -f "$D/m1/Dockerfile" -t ea/topic-bridge:$TAG "$REPO/services/topic-bridge"
b lifecycle+worker -f "$D/m2/Dockerfile.services" -t ea/lifecycle:$TAG -t ea/worker:$TAG "$REPO/services/lifecycle"
b executor-stub   -f "$D/m2/executor-stub/Dockerfile" -t ea/executor-stub:$TAG "$D/m2/executor-stub"
b hermes-ephemeral -f "$D/m3/hermes-ephemeral/Dockerfile" --build-arg HERMES_INSTALLER_URL="$HERMES_INSTALLER_URL" -t ea/hermes-ephemeral:$TAG "$D/m3/hermes-ephemeral"
b claude-coder    -f "$D/m3/claude-coder/Dockerfile" --build-arg CLAUDE_CODE_VERSION="$CLAUDE_CODE_VERSION" -t ea/claude-coder:$TAG "$D/m3/claude-coder"
b hindsight-api   -f "$D/m4/hindsight/Dockerfile.api" -t ea/hindsight-api:$TAG "$REPO/services/hindsight-api"
b gateway         -f "$D/m5/Dockerfile" -t ea/gateway:$TAG "$REPO/services/gateway"
b manager         -f "$D/m5/Dockerfile" -t ea/manager:$TAG "$REPO/services/manager"
fi
IMAGES="topic-bridge lifecycle worker executor-stub hermes-ephemeral claude-coder hindsight-api gateway manager"
for i in $IMAGES; do docker image inspect ea/$i:$TAG >/dev/null || die "ea/$i:$TAG not built"; done
log "9/9 images built"
# Go-mandate check (as m1 §2)
docker run --rm --entrypoint sh ea/topic-bridge:$TAG -c 'grep -qa1 "go1\." /usr/local/bin/adapter && echo GO' | grep -q GO || die "topic-bridge not a Go build"

# push: docker save -> load on the registry VM (it trusts the S1 CA + is logged in) -> push
{
echo "S2 images gate — estate ditb-v1, $(date -u +%FT%TZ)  (fresh-estate build path; registry $RH; vm-xb engine ${ENGINE:-docker}; rebuilt: ${ONLY:-all})"
fail=0
for i in $IMAGES; do
  src="ea/$i:$TAG"; dst="$RH/ea/$i:$TAG"
  docker save "$src" | ssh "$VM_REGISTRY" "docker load -q >/dev/null && docker tag $src $dst && docker push -q $dst >/dev/null"
  id="$(ssh "$VM_REGISTRY" "docker image inspect --format '{{.Id}}' $dst")"
  pd="$(ssh "$VM_REGISTRY" "docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' $dst" | grep "^$RH/ea/$i@" | head -1)"; pd="${pd##*@}"
  rd="$(curl -s --cacert /root/secrets/ea-registry-ca/ca.crt -u "$USER_R:$(pass)" -I \
        -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
        -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
        "https://$RH/v2/ea/$i/manifests/$TAG" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}')"
  ssh "$VM_XB" "$(xb) pull -q $dst >/dev/null"
  xd="$(ssh "$VM_XB" "$(xb) image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' $dst" | grep "^$RH/ea/$i@" | grep -F "@$rd" | head -1)"; xd="${xd##*@}"  # podman records index+platform digests; match the registry one
  xid="$(ssh "$VM_XB" "$(xb) image inspect --format '{{.Id}}' $dst")"
  # docker(containerd) .Id = manifest digest; podman .Id = config digest -> on podman compare
  # xid to the image-config digest the registry serves (resolving an index to linux/amd64)
  if [ "${ENGINE:-docker}" = podman ]; then
    cfg="$(python3 - "$RH" "$i" "$TAG" "$USER_R" "$(pass)" <<'PY'
import sys,json,ssl,base64,urllib.request as u
rh,img,tag,usr,pw=sys.argv[1:]
ctx=ssl.create_default_context(cafile="/root/secrets/ea-registry-ca/ca.crt")
ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT  # S1 CA has no keyUsage ext; py3.13+ strict mode rejects it (curl/docker/podman accept)
auth="Basic "+base64.b64encode(f"{usr}:{pw}".encode()).decode()
acc=",".join(["application/vnd.oci.image.index.v1+json","application/vnd.docker.distribution.manifest.list.v2+json",
 "application/vnd.oci.image.manifest.v1+json","application/vnd.docker.distribution.manifest.v2+json"])
def get(ref):
    r=u.Request(f"https://{rh}/v2/ea/{img}/manifests/{ref}",headers={"Authorization":auth,"Accept":acc})
    return json.load(u.urlopen(r,context=ctx))
m=get(tag)
if "manifests" in m:
    m=get(next(x["digest"] for x in m["manifests"] if x.get("platform",{}).get("architecture")=="amd64" and x.get("platform",{}).get("os")=="linux"))
print(m["config"]["digest"].split(":",1)[1])
PY
)"
    [ "$xid" = "$cfg" ] && xid="$id"
  fi
  if [ -n "$pd" ] && [ "$pd" = "$rd" ] && [ "$rd" = "$xd" ] && [ "$id" = "$xid" ]; then
    echo "PASS ea/$i:$TAG  manifest $rd  config ${id#sha256:}"
  else
    echo "FAIL ea/$i:$TAG  push=$pd registry=$rd vm-xb=$xd src-id=$id vm-xb-id=$xid"; fail=1
  fi
done
echo "build provenance: HERMES_INSTALLER_URL=$HERMES_INSTALLER_URL CLAUDE_CODE_VERSION=$CLAUDE_CODE_VERSION repo=$(git -C "$REPO" rev-parse --short HEAD)"
} | tee "$EV"
p="$(grep -c '^PASS' "$EV")"
[ "$p" = 9 ] || die "S2 gate: $p/9 digest-identical (see $EV)"
log "S2 gate: 9/9 digest-identical PASS"
