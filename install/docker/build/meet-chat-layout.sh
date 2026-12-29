#!/bin/bash
set -euo pipefail

# Usage: meet-chat-layout.sh <buildtools folder> <folder with the files of the meet image> <services folder of the standalone image> <output folder>
# Lays out the settings of the meetings and the team chat for the standalone image: the files of the DEB/RPM packages and of the
# containers with the addresses and paths of this image. The entrypoint copies template/<service>/etc over /etc of a service that is on.

BUILDTOOLS_DIR=$1 MEET_FILES_DIR=$2 SERVICES_DIR=$3 OUTPUT_DIR=$4
SETTINGS_DIR="${BUILDTOOLS_DIR}/install/common/meet-chat"
DOCKER_CONFIG_DIR="${BUILDTOOLS_DIR}/install/docker/config"
SUPERVISOR_DIR="${BUILDTOOLS_DIR}/install/docker/build/supervisor"
MEET_DIR="${OUTPUT_DIR}${SERVICES_DIR}/Meet"
CHAT_DIR="${OUTPUT_DIR}${SERVICES_DIR}/Chat"
MEET_ETC_DIR="${OUTPUT_DIR}/app/onlyoffice/template/meet/etc"
CHAT_ETC_DIR="${OUTPUT_DIR}/app/onlyoffice/template/chat/etc"

mkdir -p "${MEET_DIR}/config" "${CHAT_DIR}" "${OUTPUT_DIR}/config" \
  "${MEET_ETC_DIR}"/{nginx/{conf.d,includes/{meet,services}},supervisor/conf.d} "${CHAT_ETC_DIR}"/{nginx/includes/services,supervisor/conf.d}

bash "${SETTINGS_DIR}/settings.sh" chat > "${CHAT_DIR}/chat.env"
cp "${DOCKER_CONFIG_DIR}"/chat/router/* "${CHAT_ETC_DIR}/nginx/includes/services/"
cp "${SUPERVISOR_DIR}/standalone-chat.conf" "${CHAT_ETC_DIR}/supervisor/conf.d/chat.conf"

bash "${SETTINGS_DIR}/settings.sh" meet > "${MEET_DIR}/meet.env"
cp "${SETTINGS_DIR}/jicofo.conf" "${MEET_DIR}/config/"
cat "${MEET_FILES_DIR}/config.js" "${SETTINGS_DIR}/config.js" "${DOCKER_CONFIG_DIR}/meet/custom-config.js" > "${MEET_DIR}/config/config.js"
cat "${MEET_FILES_DIR}/interface_config.js" "${DOCKER_CONFIG_DIR}/meet/custom-interface_config.js" > "${MEET_DIR}/config/interface_config.js"
cp "${SETTINGS_DIR}/custom-jvb.conf" "${OUTPUT_DIR}/config/" # The bridge looks for it in /config only
cp "${SETTINGS_DIR}/meet.conf" "${MEET_ETC_DIR}/nginx/conf.d/onlyoffice-meet.conf"
cp "${DOCKER_CONFIG_DIR}/meet/custom-meet.conf" "${MEET_FILES_DIR}/meet-portal-path.conf" "${MEET_ETC_DIR}/nginx/includes/meet/"
cp "${DOCKER_CONFIG_DIR}"/meet/router/* "${MEET_ETC_DIR}/nginx/includes/services/"
cp "${SUPERVISOR_DIR}/standalone-meet.conf" "${MEET_ETC_DIR}/supervisor/conf.d/meet.conf"

mapfile -t FILES < <(find "${MEET_ETC_DIR}/nginx" "${CHAT_ETC_DIR}/nginx" "${MEET_DIR}/meet.env" "${CHAT_DIR}/chat.env" -type f)
sed -i \
  -e 's#//chat-server:8080#//127.0.0.1:5180#' \
  -e 's#//\(meet-web\|127\.0\.0\.1\):8000#//127.0.0.1:5182#' \
  -e 's#//meet-gate:8100#//127.0.0.1:5183#' \
  -e 's#\$connection_upgrade#$proxy_connection#' \
  -e 's#/defaults/#/etc/nginx/includes/meet/#' \
  -e 's#/usr/share/jitsi-meet#/var/www/onlyoffice/apps/services/Meet/web#' \
  -e 's#/etc/openresty/mime\.types#/usr/local/openresty/nginx/conf/mime.types#' \
  -e 's#/etc/openresty/includes/#/etc/nginx/includes/#' \
  -e "s#/var/www/onlyoffice/apps/services/#${SERVICES_DIR}/#" \
  -e 's#/etc/onlyoffice/apps/meet/#/keys/meet/#' \
  -e 's#/var/www/onlyoffice/Data/Chat#/var/lib/onlyoffice-chat/files#' \
  -e 's#/var/www/onlyoffice/Data/Meet#/var/lib/onlyoffice-meet#' \
  "${FILES[@]}"
if grep -nE '//(meet|chat)-|:8000|/defaults/|/usr/share/|\$connection_upgrade|/etc/(openresty|onlyoffice)|/var/www/' "${FILES[@]}"; then
  echo "An address or a path of the containers or the packages is left in the files above, it needs a replacement of its own" >&2; exit 1
fi
