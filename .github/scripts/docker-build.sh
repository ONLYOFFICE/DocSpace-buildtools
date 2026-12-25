#!/usr/bin/env bash
# The Docker build of the DocSpace images, shared by Build Docker (main-build.yml) and DocSpace Secure Rebuild
# (secure-rebuild.yml). Both run it from the buildtools commit they build, so a release is rebuilt with the very
# commands it was built with, even when later commits change the build. A change to the build goes here, not
# into the workflows.
#
# Usage:
#   docker-build.sh setup
#       Starts the BuildKit daemon (its state on /mnt when the runner has it) and makes it the buildx builder.
#   docker-build.sh bake TARGET...
#       Builds the bake targets of install/docker/build/build.hcl and pushes them to the registry.
#
# Environment of bake:
#   REPO, DOCKER_IMAGE_PREFIX, DOCKER_TAG  image names (build.hcl)
#   SOURCES          sources JSON of secure-rebuild.sh resolve-sources: the pinned commits, as build arguments
#                    and as the com.onlyoffice.docspace.* image labels
#   GIT_BRANCH       base branch of the build
#   PRODUCT_VERSION, BUILD_NUMBER
#   REBUILD          true for the secure rebuild: fresh base images (--pull), no cache, upgraded system packages
#   SOURCE_LABELS    false leaves out the com.onlyoffice.docspace.* labels: for a Dockerfile that ignores the commit
#                    arguments, so its images do not claim commits they were not built from
#   GITHUB_TOKEN     optional, the github_token build secret

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILDKIT_IMAGE="moby/buildkit:v0.35.1@sha256:baf6138eb8c37644800c7c913fba051e840ebb9ba13eaf92d92ef9a1712d0b4c"

die() { echo "::error::$*" >&2; exit 1; }

setup() {
  local STORAGE_ARGS=()
  docker rm -f buildkitd >/dev/null 2>&1 || true
  if mountpoint -q /mnt; then
    sudo mkdir -p /mnt/buildkit && sudo chmod 700 /mnt/buildkit
    STORAGE_ARGS=(-v /mnt/buildkit:/var/lib/buildkit)
  fi
  # Rootful buildkitd needs --privileged; it listens on loopback only, where the remote driver below connects
  docker run -d --name buildkitd --privileged --network host "${STORAGE_ARGS[@]}" "$BUILDKIT_IMAGE" \
    --addr tcp://127.0.0.1:1234 --allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host
  docker buildx create --name builder --driver remote tcp://127.0.0.1:1234 --use
  docker buildx inspect --bootstrap
}

bake() {
  [ $# -gt 0 ] || die "No bake targets"
  local VAR
  for VAR in REPO DOCKER_IMAGE_PREFIX DOCKER_TAG SOURCES GIT_BRANCH PRODUCT_VERSION BUILD_NUMBER; do
    [ -n "${!VAR:-}" ] || die "${VAR} is not set"
  done
  export REPO DOCKER_IMAGE_PREFIX DOCKER_TAG

  local SOURCE_ARGS REBUILD_ARGS=()
  # The pinned commits as build arguments, and as image labels for the release
  SOURCE_ARGS=$(bash "${ROOT}/.github/scripts/secure-rebuild.sh" bake-args "$SOURCES")
  [ -n "$SOURCE_ARGS" ] || die "No source arguments"
  mapfile -t SOURCE_ARGS <<< "$SOURCE_ARGS"
  if [ "${SOURCE_LABELS:-true}" = false ]; then
    local ARG KEPT_ARGS=()
    for ARG in "${SOURCE_ARGS[@]}"; do [[ "$ARG" == "--set=*.labels."* ]] || KEPT_ARGS+=("$ARG"); done
    SOURCE_ARGS=("${KEPT_ARGS[@]}")
  fi
  [ "${REBUILD:-false}" != true ] || REBUILD_ARGS=(--set "*.args.SECURITY_UPGRADE=true" --pull --no-cache)

  cd "${ROOT}/install/docker"
  # The standalone image takes the meetings and the chat from the same images as the other deployments (build.hcl reads
  # them; an older commit without them in .env builds with the defaults of its Dockerfile)
  local NAME
  for NAME in MEET_IMAGE_NAME CHAT_IMAGE_NAME; do export "${NAME}=$(sed -n "s/^ *${NAME}=//p" .env)"; done
  # Layers go out as zstd, base image layers included (force-compression): about 80 MiB less than gzip for the standalone image.
  # BuildKit maps level 19 to its best zstd mode; pulling needs Docker 23+ / containerd 1.5+, install-Docker.sh asks for 24
  docker buildx bake -f build/build.hcl "$@" \
    --set "*.args.GIT_BRANCH=${GIT_BRANCH}" \
    "${SOURCE_ARGS[@]}" \
    --set "*.args.PRODUCT_VERSION=${PRODUCT_VERSION}" \
    --set "*.args.BUILD_NUMBER=${BUILD_NUMBER}" \
    --set "*.platform=linux/amd64,linux/arm64" \
    --set "*.secrets=id=github_token,env=GITHUB_TOKEN" \
    --set "*.output=type=registry,oci-mediatypes=true,compression=zstd,compression-level=19,force-compression=true" \
    "${REBUILD_ARGS[@]}" \
    --sbom=true --provenance=mode=max
}

COMMAND="${1:-}"
shift || true
case "$COMMAND" in
  setup) setup ;;
  bake) bake "$@" ;;
  *) sed -n '2,21p' "$0" >&2; exit 2 ;;
esac
