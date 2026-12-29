#!/bin/bash
set -xeo pipefail

# Usage: meet-chat-build.sh <build path>
# Builds the meetings and the team chat for the packages meet and chat and lays them out in publish/.
# Needs Node.js, cargo-zigbuild and Rust with the targets of PLATFORMS. Their Docker images are built in their own repositories.

BUILD_PATH=$1
SETTINGS_PATH="${BUILD_PATH}/buildtools/install/common/meet-chat"
DOCKER_CONFIG_PATH="${BUILD_PATH}/buildtools/install/docker/config"
ROUTES_DIR="${BUILD_PATH}/publish/routes"
CHAT_DIR="${BUILD_PATH}/publish/services/Chat"
MEET_DIR="${BUILD_PATH}/publish/services/Meet"
# One package holds the programs of all platforms; CentOS 9 has the oldest glibc of the supported systems
PLATFORMS=(x86_64 aarch64)
GLIBC_VERSION=2.34
# The compiler flags of the package build are for the build machine, and zig refuses some of them
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS RUSTFLAGS

# Builds packages of the Rust project in the current folder, each has one program of the same name; zig links them, so one machine builds for every platform and for an older glibc
build_programs() {
  local SERVICE_DIR=$1 PLATFORM TARGETS=()
  shift
  for PLATFORM in "${PLATFORMS[@]}"; do TARGETS+=("--target=${PLATFORM}-unknown-linux-gnu.${GLIBC_VERSION}"); done
  cargo zigbuild --release --locked "${TARGETS[@]}" "${@/#/--package=}"
  for PLATFORM in "${PLATFORMS[@]}"; do
    install -D -m 755 -t "${SERVICE_DIR}/bin/${PLATFORM}" "${@/#/target/${PLATFORM}-unknown-linux-gnu/release/}"
  done
}

mkdir -p "${CHAT_DIR}" "${MEET_DIR}"/{config,web} "${ROUTES_DIR}"/{chat,meet,meet-server}

echo "== Chat build =="; CHAT_START_TIMER=$(date +%s)
cd "${BUILD_PATH}/chat/rust/web"
npm ci --no-audit --no-fund
npm run build
cp -a dist "${CHAT_DIR}/web"
cd "${BUILD_PATH}/chat/rust/server"
build_programs "${CHAT_DIR}" onlyoffice-chat-server
bash "${SETTINGS_PATH}/settings.sh" chat > "${CHAT_DIR}/chat.env"
cp "${DOCKER_CONFIG_PATH}"/chat/router/* "${ROUTES_DIR}/chat/"
echo "::notice::Chat build completed in $(($(date +%s) - CHAT_START_TIMER)) seconds"

echo "== Meet build =="; MEET_START_TIMER=$(date +%s)
cd "${BUILD_PATH}/meet"
grep -q 'jitsi/web:stable-11509-1@' resources/web-image/Containerfile || \
  echo "::warning::Meet is built on another jitsi/web image: compare install/common/meet-chat/meet.conf with the file it generates"
npm ci --no-audit --no-fund
make source-package
tar -xjf jitsi-meet.tar.bz2 -C "${MEET_DIR}/web" --strip-components=1
cp manifest.json "${MEET_DIR}/web/" # The archive lacks it, and index.html asks for it
chmod -R a-x+X "${MEET_DIR}/web" # Some libraries come from npm as executable files
# Browsers keep the bundles by the version in their address, so it is the hash of this build, as in the Docker image
WEB_VERSION=$(cat "${MEET_DIR}"/web/libs/*.min.js | sha256sum | cut -c1-16)
sed -i -E "s/(\.min\.js)\?v=[0-9a-z]+/\1?v=${WEB_VERSION}/g" "${MEET_DIR}/web/index.html" "${MEET_DIR}"/web/static/*.html
cd "${BUILD_PATH}/meet/rust"
build_programs "${MEET_DIR}" meet-gate meet-signal meet-focus meet-bridge
bash "${SETTINGS_PATH}/settings.sh" meet > "${MEET_DIR}/meet.env"
cp "${SETTINGS_PATH}"/{jicofo.conf,custom-jvb.conf} "${MEET_DIR}/config/"
cat "${MEET_DIR}/web/config.js" "${SETTINGS_PATH}/config.js" "${DOCKER_CONFIG_PATH}/meet/custom-config.js" > "${MEET_DIR}/config/config.js"
cat "${MEET_DIR}/web/interface_config.js" "${DOCKER_CONFIG_PATH}/meet/custom-interface_config.js" > "${MEET_DIR}/config/interface_config.js"
cp "${SETTINGS_PATH}/meet.conf" "${ROUTES_DIR}/onlyoffice-meet.conf"
cp "${DOCKER_CONFIG_PATH}/meet/custom-meet.conf" "${BUILD_PATH}/meet/resources/web-image/meet-portal-path.conf" "${ROUTES_DIR}/meet-server/"
cp "${DOCKER_CONFIG_PATH}"/meet/router/* "${ROUTES_DIR}/meet/"
echo "::notice::Meet build completed in $(($(date +%s) - MEET_START_TIMER)) seconds"

# The nginx files shared with the Docker installation get the addresses and paths of the server
NGINX_FILES=("${ROUTES_DIR}"/{chat,meet,meet-server}/*)
sed -i \
  -e 's#//chat-server:8080#//127.0.0.1:5180#' \
  -e 's#//\(meet-web\|127\.0\.0\.1\):8000#//127.0.0.1:5182#' \
  -e 's#//meet-gate:8100#//127.0.0.1:5183#' \
  -e 's#/defaults/#/etc/openresty/includes/meet/#' \
  -e 's#/usr/share/jitsi-meet#/var/www/onlyoffice/apps/services/Meet/web#' \
  -e 's#\$connection_upgrade#$proxy_connection#' \
  "${NGINX_FILES[@]}"
if grep -nE '//(meet|chat)-|:8000|/defaults/|/usr/share/|\$connection_upgrade' "${NGINX_FILES[@]}"; then
  echo "::error::An address or a path of the containers is left in the files above, it needs a replacement of its own"; exit 1
fi

rm -rf "${BUILD_PATH}/chat" "${BUILD_PATH}/meet" # The disk of the build machine is small
