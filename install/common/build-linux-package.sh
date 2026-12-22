#!/bin/bash
set -xeo pipefail

# Usage: build-linux-package.sh deb|rpm
# Downloads sources, applies package branding/versioning, invokes the packaging tool.
#
# Expects in env: BRANCH_BUILDTOOLS, BRANCH_CLIENT, BRANCH_SERVER,
# and either GITHUB_RUN_NUMBER or BUILD_NUMBER.
# PACKAGE_SYSNAME/PRODUCT/LEGACY_PRODUCT/SOURCE_REPO/NODE_VERSION/NODE_MIN_VERSION/JAVA_VERSION/
# DOTNET_VERSION/OPENSEARCH_VERSION/OPENRESTY_MIN_VERSION can be overridden via env; otherwise the defaults below apply.
# Set SKIP_DEB_BUILDDEPS_CHECK=true where nodejs/dotnet/java aren't installed as
# system packages (e.g. nvm-based agents), so dpkg-checkbuilddeps doesn't false-positive.
# The packages of meetings and chat take their files from the images MEET_IMAGE and CHAT_IMAGE (default: the 4testing image
# of the server branch, else of develop), so Docker is needed.
# Must be run with the working directory at the repository root.

PACKAGE_TYPE=${1:?Usage: $0 deb|rpm}
RUN_NUMBER="${GITHUB_RUN_NUMBER:-${BUILD_NUMBER:?GITHUB_RUN_NUMBER or BUILD_NUMBER must be set}}"
: "${BRANCH_BUILDTOOLS:?BRANCH_BUILDTOOLS must be set}"
: "${BRANCH_CLIENT:?BRANCH_CLIENT must be set}"
: "${BRANCH_SERVER:?BRANCH_SERVER must be set}"

PACKAGE_SYSNAME="${PACKAGE_SYSNAME:-onlyoffice}"
PRODUCT="${PRODUCT:-Apps}"
LEGACY_PRODUCT="${LEGACY_PRODUCT:-docspace}"
SOURCE_REPO="${SOURCE_REPO:-DocSpace}"
NODE_VERSION="${NODE_VERSION:-26}"
NODE_MIN_VERSION="${NODE_MIN_VERSION:-26.15.0}"
JAVA_VERSION="${JAVA_VERSION:-25}"
DOTNET_VERSION="${DOTNET_VERSION:-11.0}"
OPENSEARCH_VERSION="${OPENSEARCH_VERSION:-3.5.0}"
OPENRESTY_MIN_VERSION="${OPENRESTY_MIN_VERSION:-1.31.9.1}"
DOCUMENT_FORMATS_REF=$(git rev-parse HEAD:config/document-formats)

PRODUCT_VERSION=$(grep -oP '\d+\.\d+\.\d+' <<< "${BRANCH_BUILDTOOLS//\//} ${BRANCH_CLIENT//\//} ${BRANCH_SERVER//\//}" | head -n1) || true
PRODUCT_VERSION=${PRODUCT_VERSION:-4.0.0}

case "$PACKAGE_TYPE" in
  deb) SOURCE_DIR="install/deb/debian/source" ;;
  rpm) SOURCE_DIR="install/rpm/SPECS/SOURCES" ;;
  *) echo "Unknown package type: $PACKAGE_TYPE" >&2; exit 1 ;;
esac

[[ "${BRANCH_SERVER}" != "master" ]] && { PLUGINS_BRANCH="develop"; MCP_BRANCH="develop"; } || { PLUGINS_BRANCH="master"; MCP_BRANCH="main"; }
download() { wget -q -O "${SOURCE_DIR}/$3.tar.gz" "https://codeload.github.com/${PACKAGE_SYSNAME}/$1/tar.gz/$2" && echo -e "\e[32m[OK] $3\e[0m" || { echo -e "\e[31m[FAILED] $3\e[0m"; return 1; }; }

# Meetings and chat are not on GitHub: the files of both platforms come from the images that main-build.yml publishes
fetch_service() {
  local SERVICE=$1 IMAGE=$2 WEB_DIR=$3 WORK_DIR FILES PLATFORM ARCH CONTAINER PROGRAM GLIBC ERROR
  local PROGRAMS=("${@:4}")
  if [[ -z "$IMAGE" ]]; then
    IMAGE="${PACKAGE_SYSNAME}/4testing-${SERVICE}:${BRANCH_SERVER//\//-}"
    # Only a missing tag leads to develop: on a network error the package would get the files of another version
    if ! ERROR=$(docker manifest inspect "$IMAGE" 2>&1 > /dev/null); then
      [[ "$ERROR" == *"no such manifest"* ]] || { echo "::error::${IMAGE}: ${ERROR}"; return 1; }
      IMAGE="${PACKAGE_SYSNAME}/4testing-${SERVICE}:develop"
    fi
  fi
  WORK_DIR=$(mktemp -d); FILES="${WORK_DIR}/${SERVICE}"
  for PLATFORM in arm64:aarch64 amd64:x86_64; do
    ARCH="${PLATFORM#*:}"
    mkdir -p "${FILES}/bin/${ARCH}"
    docker pull -q --platform "linux/${PLATFORM%:*}" "$IMAGE" || return 1
    CONTAINER=$(docker create --platform "linux/${PLATFORM%:*}" "$IMAGE") || return 1
    for PROGRAM in "${PROGRAMS[@]}"; do
      docker cp "${CONTAINER}:/usr/local/bin/${PROGRAM}" "${FILES}/bin/${ARCH}/" || return 1
      # CentOS 9 has the oldest glibc of the supported systems
      GLIBC=$(readelf -V "${FILES}/bin/${ARCH}/${PROGRAM}" | grep -oP 'GLIBC_\K[0-9.]+' | sort -Vu | tail -n1)
      [[ "$(printf '%s\n' "$GLIBC" 2.34 | sort -V | tail -n1)" == "2.34" ]] || { echo "::error::${PROGRAM} of ${IMAGE} (${ARCH}) needs glibc ${GLIBC}, newer than 2.34"; return 1; }
    done
    [[ -d "${FILES}/web" ]] || docker cp "${CONTAINER}:${WEB_DIR}" "${FILES}/web" || return 1
    docker rm "$CONTAINER" > /dev/null
  done
  # No "|| return" here: it would switch off set -e inside, and a failed step would leave settings files with gaps
  "${SERVICE}_settings" "$IMAGE" "$FILES"
  tar -czf "${SOURCE_DIR}/${SERVICE}.tar.gz" -C "$WORK_DIR" "$SERVICE" && rm -rf "$WORK_DIR"
  echo -e "\e[32m[OK] ${SERVICE} (${IMAGE})\e[0m"
}

# The settings of a compose service that are the same on every server; those with a variable are left to product-configuration
compose_settings() {
  yq -r '.services["'"$2"'"].environment | to_entries | .[] | .key + "=" + .value' "install/docker/$1.yml" | grep -vF '${'
}

chat_settings() {
  local FILES=$2
  compose_settings chat onlyoffice-chat | sed -e 's#0\.0\.0\.0:8080#127.0.0.1:5180#' -e 's#0\.0\.0\.0:8081#127.0.0.1:5181#' \
    -e "s#/var/lib/onlyoffice-chat/files#/var/www/${PACKAGE_SYSNAME}/Data/Chat#" > "${FILES}/chat.env"
  echo "CHAT_WEB_ROOT=/var/www/${PACKAGE_SYSNAME}/${PRODUCT,,}/services/Chat/web" >> "${FILES}/chat.env"
  only_local_addresses "${FILES}/chat.env"
}

meet_settings() {
  local IMAGE=$1 FILES=$2 CONTAINER CONFIG_DIR="/etc/${PACKAGE_SYSNAME}/${PRODUCT,,}/meet" SERVICE_DIR="/var/www/${PACKAGE_SYSNAME}/${PRODUCT,,}/services/Meet"
  { compose_settings meet onlyoffice-meet-gate; compose_settings meet onlyoffice-meet; } | grep -vE '^(MEET_SERVICE|TZ|DISABLE_HTTPS|ENABLE_HTTP_REDIRECT|ENABLE_LETSENCRYPT)=' \
    | sed -e 's#//meet-gate:8101#//127.0.0.1:5184#g' -e 's#//meet-web:5280#//127.0.0.1:5280#g' -e "s#/keys/meet/#${CONFIG_DIR}/#g" > "${FILES}/meet.env"
  printf '%s\n' MEET_GATE_LISTEN=127.0.0.1:5183 MEET_GATE_PRIVATE_LISTEN=127.0.0.1:5184 XMPP_SERVER=127.0.0.1 JVB_MUC_NICKNAME=bridge \
    "MEET_SIGNAL_CERTS=/var/www/${PACKAGE_SYSNAME}/Data/Meet/certs" "MEET_SIGNAL_DATA=/var/www/${PACKAGE_SYSNAME}/Data/Meet/signal" >> "${FILES}/meet.env"
  mkdir -p "${FILES}/config"

  # The image writes the settings of its web server and of the focus when it starts: started once with the values above, it gives the files for the package
  CONTAINER=$(docker run -d --network none --env-file "${FILES}/meet.env" -e MEET_SERVICE=web,focus -e DISABLE_HTTPS=1 -e PUBLIC_URL=https://localhost \
    -e XMPP_BOSH_URL_BASE=http://127.0.0.1:5280 -e JICOFO_AUTH_PASSWORD=MEET_FOCUS_PASSWORD -e NGINX_RESOLVER=127.0.0.1 "$IMAGE") || return 1
  timeout 60 bash -c 'until docker exec "$1" sh -c "test -s /run/jicofo/config/jicofo.conf && test -s /run/web/config/interface_config.js" 2>/dev/null; do sleep 1; done' _ "$CONTAINER" \
    || { docker logs "$CONTAINER" | tail -n 30; return 1; }
  docker exec "$CONTAINER" cat /run/web/config/config.js        | cat - install/docker/config/meet/custom-config.js           > "${FILES}/config/config.js"
  docker exec "$CONTAINER" cat /run/web/config/interface_config.js | cat - install/docker/config/meet/custom-interface_config.js > "${FILES}/config/interface_config.js"
  docker exec "$CONTAINER" cat /run/jicofo/config/jicofo.conf > "${FILES}/config/jicofo.conf.template"
  {
    echo 'map $http_upgrade $meet_connection_upgrade { default upgrade; "" close; }'
    echo 'server {'
    echo 'listen 127.0.0.1:5182;'
    echo 'include /etc/openresty/mime.types;'
    echo 'types { audio/wav wav; }'
    docker exec "$CONTAINER" cat /run/web/config/nginx/meet.conf
    grep -v '^include /defaults/' install/docker/config/meet/custom-meet.conf
    docker exec "$CONTAINER" cat /defaults/meet-portal-path.conf
    echo '}'
  } | sed -e 's#\$connection_upgrade#$meet_connection_upgrade#g' -e 's#127\.0\.0\.1:8000#127.0.0.1:5182#g' -e 's#//meet-gate:8100#//127.0.0.1:5183#g' \
      -e "s#/run/web/config/\(config\|interface_config\)\.js#${SERVICE_DIR}/config/\1.js#g" -e "s#/usr/share/jitsi-meet#${SERVICE_DIR}/web#g" -e '/nginx-custom/d' -e '/^[[:space:]]*\(#.*\)\?$/d' \
      -e '1i # The web server of the meetings, reached through /meet/ of the portal only' > "${FILES}/config/meet.conf"
  docker rm -f "$CONTAINER" > /dev/null
  # The bridge's own HTTP server would take the port of the identity service
  echo 'videobridge.http-servers.private { host = 127.0.0.1, port = 5185 }' > "${FILES}/config/custom-jvb.conf"
  grep -q 'MEET_FOCUS_PASSWORD' "${FILES}/config/jicofo.conf.template" || { echo "::error::No place for the password in the settings of the focus"; return 1; }
  only_local_addresses "${FILES}/meet.env" "${FILES}/config/meet.conf"
}

# A setting added to the compose file with a container's address or path needs its own replacement above
only_local_addresses() {
  ! grep -nE '//(meet|chat|onlyoffice)-|0\.0\.0\.0|/keys/|/run/|/defaults/|/usr/share/' "$@" || { echo "::error::A setting of the containers is left in $*"; return 1; }
}

PIDS=()
fetch_service chat "${CHAT_IMAGE:-}" /usr/share/onlyoffice-chat/web onlyoffice-chat-server & PIDS+=($!)
fetch_service meet "${MEET_IMAGE:-}" /usr/share/jitsi-meet meet-gate meet-signal meet-focus meet-bridge & PIDS+=($!)
download  "$SOURCE_REPO-buildtools"    "$BRANCH_BUILDTOOLS"        buildtools & PIDS+=($!)
download  "$SOURCE_REPO-client"        "$BRANCH_CLIENT"            client & PIDS+=($!)
download  "$SOURCE_REPO-server"        "$BRANCH_SERVER"            server & PIDS+=($!)
download  "document-templates"         "main/community-server"     DocStore & PIDS+=($!)
download  "$SOURCE_REPO-plugins"       "$PLUGINS_BRANCH"           plugins & PIDS+=($!)
download  "$SOURCE_REPO-mcp"           "$MCP_BRANCH"               mcp & PIDS+=($!)
download  "ASC.Web.Campaigns"          "master"                    campaigns & PIDS+=($!)
download  "document-formats"           "$DOCUMENT_FORMATS_REF"     document-formats & PIDS+=($!)
DOWNLOAD_STATUS=0
for PID in "${PIDS[@]}"; do wait "$PID" || DOWNLOAD_STATUS=1; done
[[ $DOWNLOAD_STATUS -eq 0 ]] || exit $DOWNLOAD_STATUS

if [[ "$PACKAGE_TYPE" == "deb" ]]; then
  cd install/deb/

  if ! grep -qF "${PRODUCT_VERSION}" debian/changelog; then
    TMP=$(mktemp)
    { printf '{{package_name}} ({{package_header_tag_version}}) unstable; urgency=medium\n\n'
      printf '  * Upstream has been updated to version %s.\n\n' "${PRODUCT_VERSION}"
      printf ' -- Ascensio System SIA <support@onlyoffice.com>  %s\n\n' "$(date -R)"
      cat debian/changelog
    } > "${TMP}" && mv "${TMP}" debian/changelog
  fi

  rename -f -v "s/product([^\/]*)$/${PACKAGE_SYSNAME}-${PRODUCT,,}\$1/g" debian/*
  find debian/ -type f -exec sed -i -e "s/{{package_name}}/${PACKAGE_SYSNAME}-${PRODUCT,,}/g" -e "s/{{package_sysname}}/${PACKAGE_SYSNAME}/g" -e "s/{{product}}/${PRODUCT,,}/g" -e "s/{{product_name}}/${PACKAGE_SYSNAME^^} ${PRODUCT}/g" -e "s/{{legacy_product}}/${LEGACY_PRODUCT}/g" -e "s/{{package_header_tag_version}}/${PRODUCT_VERSION}.${RUN_NUMBER}/g" -e "s/{{node_version}}/${NODE_VERSION}/g" -e "s/{{node_min_version}}/${NODE_MIN_VERSION}/g" -e "s/{{java_version}}/${JAVA_VERSION}/g" -e "s/{{dotnet_version}}/${DOTNET_VERSION}/g" -e "s/{{opensearch_version}}/${OPENSEARCH_VERSION}/g" -e "s/{{openresty_min_version}}/${OPENRESTY_MIN_VERSION}/g" {} +
  yq -r '.files[] | .name as $n | "cat <<EOF > debian/\($n)\n" + .content + "\nEOF"' debian/files-bundle.yaml | bash

  export DEB_BUILD_OPTIONS="parallel=$(nproc)"
  DPKG_BUILDPACKAGE_ARGS=(-uc -us)
  [[ "${SKIP_DEB_BUILDDEPS_CHECK:-false}" == "true" ]] && DPKG_BUILDPACKAGE_ARGS+=(-d)
  dpkg-buildpackage "${DPKG_BUILDPACKAGE_ARGS[@]}"

elif [[ "$PACKAGE_TYPE" == "rpm" ]]; then
  cd install/rpm/SPECS/

  RPM_PACKAGER="Ascensio System SIA <support@onlyoffice.com>"

  if ! grep -qF "${PRODUCT_VERSION}" changelog.spec; then
    TMP=$(mktemp)
    awk -v DATE="$(date '+%a %b %d %Y')" -v VERSION="${PRODUCT_VERSION}" -v RELEASE="${RUN_NUMBER}" -v PACKAGER="${RPM_PACKAGER}" ' /^%changelog$/ {
        print
        print "* " DATE " " PACKAGER " - " VERSION "-" RELEASE
        print "  - Upstream has been updated to version "VERSION".\n"
        next
      } { print } ' changelog.spec > ${TMP} && mv ${TMP} changelog.spec
  fi

  mv ./SOURCES/product.rpmlintrc ./SOURCES/${PRODUCT,,}.rpmlintrc
  sed -i -e '/BuildRequires/d' product.spec
  rpmbuild -D "packager ${RPM_PACKAGER}" \
           -D "_topdir $(pwd)" \
           -D "version ${PRODUCT_VERSION}" \
           -D "release ${RUN_NUMBER}" \
           -D "node_version ${NODE_VERSION}" \
           -D "node_min_version ${NODE_MIN_VERSION}" \
           -D "openresty_min_version ${OPENRESTY_MIN_VERSION}" \
           -D "java_version ${JAVA_VERSION}" \
           -D "dotnet_version ${DOTNET_VERSION}" -ba product.spec
fi
