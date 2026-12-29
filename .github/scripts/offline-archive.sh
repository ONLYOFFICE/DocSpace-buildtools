#!/bin/bash
# Usage:
#   offline-archive.sh prepare        — stop containers, free space, pull and retag DocumentServer images
#   offline-archive.sh create ARCH    — patch install scripts, download Docker static binaries, create archives
#   offline-archive.sh build ARCH     — assemble final self-extracting .sh and report size
#   offline-archive.sh upload         — upload artifact to S3 and invalidate CDN cache

set -e

COMMAND="$1"; shift
INSTALL_PATH="${GITHUB_WORKSPACE}/install"

# Bundled Docker components, pinned with the sha256 of every file; Renovate bumps a "renovate:" version and ga-common's pin-checksums.mjs the "checksum:" files' sums
# renovate: datasource=github-releases depName=moby/moby extractVersion=^docker-v(?<version>[0-9.]+)$
DOCKER_STATIC_VERSION="29.10.2"
# checksum: moby/moby https://download.docker.com/linux/static/stable/x86_64/docker-{{version}}.tgz
# checksum: moby/moby https://download.docker.com/linux/static/stable/aarch64/docker-{{version}}.tgz
declare -A DOCKER_STATIC_SHA256=([x86_64]="6813af07af22b513006ef8c5a06ce9de8e19342274fdd300999ebd11ef5501d9" [aarch64]="99b00c61e432feedd1c723fb95c9d8b639e7d46948d527346764f467611d205f")
# renovate: datasource=github-releases depName=docker/compose
COMPOSE_VERSION="v5.8.1"
# checksum: docker/compose https://github.com/docker/compose/releases/download/{{version}}/docker-compose-linux-x86_64
# checksum: docker/compose https://github.com/docker/compose/releases/download/{{version}}/docker-compose-linux-aarch64
declare -A COMPOSE_SHA256=([x86_64]="cf2713394ca63900da5d00e0be12045634cea93a504e1ab2f2ae24eed7f2d359" [aarch64]="e169103deb35aa6633a78eca0a2a0658275d573dd689a33c839c71badfa00cce")
# renovate: datasource=github-releases depName=containernetworking/plugins
CNI_VERSION="v1.10.0"
# checksum: containernetworking/plugins https://github.com/containernetworking/plugins/releases/download/{{version}}/cni-plugins-linux-amd64-{{version}}.tgz
# checksum: containernetworking/plugins https://github.com/containernetworking/plugins/releases/download/{{version}}/cni-plugins-linux-arm64-{{version}}.tgz
declare -A CNI_SHA256=([amd64]="ce8603d6a1bd448efba5bd6dc44f38dce349f821aa57e1bb354b52628ebf1853" [arm64]="4f25d7f136be368746185fba6557d799cf3e1890f7556d450744ea20d300d68c")

prepare() {
  docker ps -a -q | xargs -r docker stop
  docker ps -a -q | xargs -r docker rm
  docker volume ls -q | xargs -r docker volume rm 2>/dev/null || true
  sudo CLEAN_DOCKER=0 bash "${GITHUB_WORKSPACE}/.github/scripts/free-disk-space-linux.sh"

  local ARCH; ARCH="$(uname -m | sed -E 's/^(x86_64|amd64)$/amd64/; s/^(aarch64|arm64)$/arm64/')"

  for repo in onlyoffice/$( [ "${IS_4TESTING:-true}" != "false" ] && echo 4testing- )documentserver{,-de}; do
    tag=$(curl -s "https://registry.hub.docker.com/v2/repositories/${repo}/tags?page_size=100" \
          | jq -r --arg arch "$ARCH" '.results[] | select(.images[]?.architecture==$arch) | .name' \
          | grep -E '^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$' | sort -Vr | head -n1)
    [ -z "$tag" ] && { echo "Failed to get ${ARCH} tag for $repo"; exit 1; }
    docker pull "${repo}:${tag}"
  done

  while IFS= read -r IMAGE; do
    CLEAN=$(echo "$IMAGE" | sed -E 's/4testing-//; s/([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+/\1/')
    docker tag "$IMAGE" "$CLEAN"
    docker rmi "$IMAGE"
  done < <(docker images --format "{{.Repository}}:{{.Tag}}" | grep "4testing-")
}

download_verify() {
  [ -n "${3:-}" ] || { echo "::error::No pinned checksum for $1"; return 1; }
  curl -fsSL "$1" -o "$2"
  echo "$3  $2" | sha256sum -c
}

create() {
  local ARCH="$1"
  local DOCKER_ARCH CNI_ARCH
  if [ "$ARCH" = "arm" ]; then DOCKER_ARCH="aarch64"; CNI_ARCH="arm64";
  else                          DOCKER_ARCH="x86_64";  CNI_ARCH="amd64"; fi

  sed -i -e 's~\(OFFLINE_INSTALLATION="\|SKIP_HARDWARE_CHECK="\|NON_INTERACTIVE="\).*"$~\1true"~g' -e 's~^\(DEPLOYMENT_MODE="\).*"$~\1standalone"~g' \
    "${INSTALL_PATH}/OneClickInstall/install-Docker.sh"
  APPS_VERSION=$(docker images --format "{{.Repository}}:{{.Tag}}" | grep "apps:" \
    | sed -E "s/.*:([0-9]+\.[0-9]+\.[0-9]+).*/\1/" | head -n1)
  [ -n "$APPS_VERSION" ] || { echo "::error::Failed to determine APPS_VERSION"; exit 1; }
  sed -i "s~\(APPS_VERSION=\)\"[^\"]*\"~\1\"${APPS_VERSION}\"~g" \
    "${INSTALL_PATH}/common/offline-self-extracting.sh"

  echo "Downloading Docker static binaries..."
  local DOCKER_URL="https://download.docker.com/linux/static/stable/${DOCKER_ARCH}/docker-${DOCKER_STATIC_VERSION}.tgz"
  local COMPOSE_URL="https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-${DOCKER_ARCH}"
  local CNI_URL="https://github.com/containernetworking/plugins/releases/download/${CNI_VERSION}/cni-plugins-linux-${CNI_ARCH}-${CNI_VERSION}.tgz"

  mkdir -p "${INSTALL_PATH}/docker-static"
  cp -r "${INSTALL_PATH}/common/systemd/offline" "${INSTALL_PATH}/docker-static/systemd"

  download_verify "$DOCKER_URL"  "${INSTALL_PATH}/docker-static/docker.tgz"      "${DOCKER_STATIC_SHA256[$DOCKER_ARCH]}"
  download_verify "$COMPOSE_URL" "${INSTALL_PATH}/docker-static/docker-compose"  "${COMPOSE_SHA256[$DOCKER_ARCH]}"
  download_verify "$CNI_URL"     "${INSTALL_PATH}/docker-static/cni-plugins.tgz" "${CNI_SHA256[$CNI_ARCH]}"

  echo "Measuring on-disk image size for the disk-space check..."
  local DOCKER_ROOT_DIR; DOCKER_ROOT_DIR=$(docker info -f '{{.DockerRootDir}}')
  local DOCKER_SPACE_MB; DOCKER_SPACE_MB=$(sudo du -sm "${DOCKER_ROOT_DIR}" | awk '{print $1}')
  # Docker root is root-only, an unreadable dir yields a near-zero size
  [ "${DOCKER_SPACE_MB:-0}" -ge 1024 ] || { echo "Unexpected Docker disk usage: ${DOCKER_SPACE_MB:-empty} MB" >&2; exit 1; }
  sed -i "s~\(REQUIRED_DOCKER_SPACE_MB=\)\"[^\"]*\"~\1\"${DOCKER_SPACE_MB}\"~g" \
    "${INSTALL_PATH}/common/offline-self-extracting.sh"

  echo "Creating Docs compressed archives..."
  mapfile -t DOCS_IMAGES < <(docker images --format "{{.Repository}}:{{.Tag}}" | grep -E 'onlyoffice/documentserver')
  docker save "${DOCS_IMAGES[@]}" | xz --verbose -T0 -z -9e > "${INSTALL_PATH}/docs_images.tar.xz"
  docker rmi "${DOCS_IMAGES[@]}"
  mapfile -t ALL_IMAGES < <(docker images --format "{{.Repository}}:{{.Tag}}")
  docker save "${ALL_IMAGES[@]}" | xz --verbose -T0 -z -9e > "${INSTALL_PATH}/apps_images.tar.xz"

  echo "Creating docker configuration archive..."
  ( cd "${INSTALL_PATH}/docker/standalone" && tar -czvf "${INSTALL_PATH}/docker-standalone.tar.gz" .env docker-compose.yml config )
}

build() {
  local ARCH="$1"
  local SUFFIX=""; [ "$ARCH" = "arm" ] && SUFFIX="-arm"
  local ARTIFACT_NAME="4testing-offline-apps-installation${SUFFIX}.sh"

  tar -cf "${INSTALL_PATH}/offline-apps.tar" \
    -C "${INSTALL_PATH}/OneClickInstall" install-Docker-args.sh install-Docker-docs.sh install-Docker.sh common/lib.sh common/docker.sh common/swap.sh common/ready.sh \
    -C "${INSTALL_PATH}" docker-static docker-standalone.tar.gz apps_images.tar.xz docs_images.tar.xz

  local TEMP_BYTES; TEMP_BYTES=$(stat -c%s "${INSTALL_PATH}/docker-standalone.tar.gz" \
    "${INSTALL_PATH}/apps_images.tar.xz" "${INSTALL_PATH}/docs_images.tar.xz" | awk '{s+=$1} END{print s}')
  local TEMP_SPACE_MB=$(( (TEMP_BYTES + 1024*1024 - 1) / 1024 / 1024 ))
  sed -i "s~\(REQUIRED_TEMP_SPACE_MB=\)\"[^\"]*\"~\1\"${TEMP_SPACE_MB}\"~g" \
    "${INSTALL_PATH}/common/offline-self-extracting.sh"

  rm -rf "${INSTALL_PATH}"/{apps_images.tar.xz,docs_images.tar.xz,docker-standalone.tar.gz,docker-static}

  awk '/^__ARGS_SCRIPT_START__$/{print; while((getline line < ARGS_FILE)>0) print line; close(ARGS_FILE); next} 1' \
    ARGS_FILE="${INSTALL_PATH}/OneClickInstall/install-Docker-args.sh" \
    "${INSTALL_PATH}/common/offline-self-extracting.sh" > "${INSTALL_PATH}/offline-self-extracting-patched.sh"

  cat "${INSTALL_PATH}/offline-self-extracting-patched.sh" "${INSTALL_PATH}/offline-apps.tar" \
    > "${INSTALL_PATH}/${ARTIFACT_NAME}"
  rm -f "${INSTALL_PATH}/offline-self-extracting-patched.sh"
  chmod +x "${INSTALL_PATH}/${ARTIFACT_NAME}"

  echo "ARTIFACT_NAME=${ARTIFACT_NAME}" >> "$GITHUB_ENV"
  echo "::notice::Archive sizes — $(du -sh "${INSTALL_PATH}/${ARTIFACT_NAME}" | awk '{printf "%s: %s", $2, $1}')"
}

upload() {
  aws s3 cp "${INSTALL_PATH}/${ARTIFACT_NAME}" \
    "${AWS_BUCKET_URL_OCI}/offline/${ARTIFACT_NAME}" \
    --acl public-read --content-type application/x-xz --metadata-directive REPLACE

  local API_STATUS
  API_STATUS=$(aws apigateway test-invoke-method \
    --rest-api-id "$AWS_REST_API_ID" --resource-id "$AWS_RESOURCE_ID" \
    --http-method PUT --path-with-query-string "/prod/download-oo-com" \
    --body "$(jq -c -n '.paths = $ARGS.positional' --args "/apps/offline/${ARTIFACT_NAME}")" \
    --region us-east-1 --query 'status' --output text || :)
  echo "API Gateway test-invoke status: ${API_STATUS:-<failed>}"
}

case "$COMMAND" in
  prepare) prepare ;;
  create)  create "$@" ;;
  build)   build "$@" ;;
  upload)  upload ;;
  *)       echo "Unknown command: $COMMAND"; exit 1 ;;
esac
