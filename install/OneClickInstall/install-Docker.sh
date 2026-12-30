#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2027
 #
 # This program is a free software product. You can redistribute it and/or
 # modify it under the terms of the GNU Affero General Public License (AGPL)
 # version 3 as published by the Free Software Foundation, together with the
 # additional terms provided in the LICENSE file.
 #
 # This program is distributed WITHOUT ANY WARRANTY; without even the implied
 # warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. For
 # details, see the GNU AGPL at: https://www.gnu.org/licenses/agpl-3.0.html
 #
 # You can contact Ascensio System SIA by email at info@onlyoffice.com
 # or by postal mail at 20A-6 Ernesta Birznieka-Upisha Street, Riga,
 # LV-1050, Latvia, European Union.
 #
 # The interactive user interfaces in modified versions of the Program
 # are required to display Appropriate Legal Notices in accordance with
 # Section 5 of the GNU AGPL version 3.
 #
 # No trademark rights are granted under this License.
 #
 # All non-code elements of the Product, including illustrations,
 # icon sets, and technical writing content, are licensed under the
 # Creative Commons Attribution-ShareAlike 4.0 International License:
 # https://creativecommons.org/licenses/by-sa/4.0/legalcode
 #
 # This license applies only to such non-code elements and does not
 # modify or replace the licensing terms applicable to the Program's
 # source code, which remains licensed under the GNU Affero General
 # Public License v3.
 #
 # SPDX-License-Identifier: AGPL-3.0-only
 #

# macOS: refuse sudo, get bash 4+ and GNU tools from Homebrew, re-run under Homebrew bash (keep this block bash 3.2 compatible)
if [[ "$OSTYPE" == darwin* ]]; then
    [ "$EUID" -eq 0 ] && { echo "On macOS, run this script without sudo" >&2; exit 1; }
    BREW_BIN=$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v brew)
    if [ -z "$BREW_BIN" ]; then
        echo "Homebrew is required on macOS, see https://brew.sh" >&2
        # Rosetta also reports x86_64, so the hardware is asked about Apple Silicon
        if [ "$(uname -m)" = "x86_64" ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != "1" ]; then
            echo "On Intel Macs the Homebrew installer refuses to run, because Homebrew no longer supports Intel: install it manually" >&2
        fi
        exit 1
    fi
    BREW_PREFIX=$("$BREW_BIN" --prefix)
    [ -n "$BREW_PREFIX" ] || { echo "Could not resolve the Homebrew prefix" >&2; exit 1; }
    MISSING_FORMULAE=()
    for FORMULA in bash coreutils findutils gnu-sed grep gnu-tar jq; do
        [ -d "$BREW_PREFIX/opt/$FORMULA" ] || MISSING_FORMULAE+=("$FORMULA")
    done
    [ ${#MISSING_FORMULAE[@]} -eq 0 ] || "$BREW_BIN" install "${MISSING_FORMULAE[@]}" || exit 1
    # Each directory is checked on its own: the user may already have some of them in PATH
    GNU_PATHS=""
    for FORMULA in coreutils findutils gnu-sed grep gnu-tar; do
        case ":$PATH:" in
            *":$BREW_PREFIX/opt/$FORMULA/libexec/gnubin:"*) ;;
            *) GNU_PATHS="$GNU_PATHS$BREW_PREFIX/opt/$FORMULA/libexec/gnubin:" ;;
        esac
    done
    case "$PATH" in
        "$BREW_PREFIX/bin:"*) ;;
        *) GNU_PATHS="$GNU_PATHS$BREW_PREFIX/bin:" ;;
    esac
    export PATH="$GNU_PATHS$PATH"
    [ "${BASH_VERSINFO[0]}" -ge 4 ] || exec "$BREW_PREFIX/bin/bash" "$0" "$@"
fi

PACKAGE_SYSNAME="onlyoffice"
PRODUCT="apps"
LEGACY_PRODUCT="docspace"
PRODUCT_NAME="${PACKAGE_SYSNAME^^} Apps"
BASE_DIR="/app/$PACKAGE_SYSNAME"
# The root volume is read-only on macOS and Docker Desktop shares /Users by default
[[ "$OSTYPE" == darwin* ]] && BASE_DIR="$HOME/$PACKAGE_SYSNAME"
# Inside BASE_DIR, so that replace_files can rename the new .env over the installed one
STAGING_DIR="${BASE_DIR}/.staging"
STATUS=""
DOCKER_TAG=""
INSTALLATION_TYPE="enterprise"
IDENTITY_CONTAINER_NAME="${PACKAGE_SYSNAME}-identity-api"

NETWORK_NAME=${PACKAGE_SYSNAME}

SWAPFILE="/${PRODUCT}_swapfile"
MAKESWAP="true"

INSTALL_REDIS="true"
INSTALL_RABBITMQ="true"
INSTALL_MYSQL_SERVER="true"
INSTALL_DOCUMENT_SERVER="true"
INSTALL_ELASTICSEARCH="true"
INSTALL_FLUENT_BIT="true"
INSTALL_PRODUCT="true"
# Meetings and the team chat: off unless asked; empty means "keep what is installed" on an update
INSTALL_MEET=""
INSTALL_CHAT=""
MEET_RECORDING=""
MEET_TRANSCRIPTS=""
MEET_TRANSCRIBER_REMOTE=""
UNINSTALL="false"
USERNAME=""
PASSWORD=""

MYSQL_VERSION=""
MYSQL_DATABASE=""
MYSQL_USER=""
MYSQL_PASSWORD=""
MYSQL_ROOT_PASSWORD=""
MYSQL_HOST=""
MYSQL_PORT=""
DATABASE_MIGRATION="true"

POSTGRES_HOST=""
POSTGRES_PORT=""
POSTGRES_USER=""
POSTGRES_PASSWORD=""

ELK_VERSION=""
ELK_SCHEME=""
ELK_HOST=""
ELK_PORT=""

REDIS_HOST=""
REDIS_PORT=""
REDIS_USER_NAME=""
REDIS_PASSWORD=""

BACKUP_BEFORE_UPDATE="false"

RABBIT_PROTOCOL=""
RABBIT_HOST=""
RABBIT_PORT=""
RABBIT_USER_NAME=""
RABBIT_PASSWORD=""

DOCUMENT_SERVER_IMAGE_NAME=""
DOCUMENT_SERVER_VERSION=""
DOCUMENT_SERVER_JWT_SECRET=""
DOCUMENT_SERVER_JWT_HEADER=""
DOCUMENT_SERVER_URL_EXTERNAL=""

APP_CORE_BASE_DOMAIN=""
APP_CORE_MACHINEKEY=""
ENV_EXTENSION=""
LETS_ENCRYPT_DOMAIN=""
LETS_ENCRYPT_MAIL=""
IDENTITY_ENCRYPTION_SECRET=""

DEPLOYMENT_MODE=""
NON_INTERACTIVE="false"
SKIP_HARDWARE_CHECK="false"
CONFIG_OVERRIDE=${CONFIG_OVERRIDE:-""}

EXTERNAL_PORT="80"
EXTERNAL_PORT_HTTPS="443"
DOWNLOAD_URL_PREFIX="https://download.${PACKAGE_SYSNAME}.com/${PRODUCT}"
GIT_BRANCH=""
LOCAL_SCRIPTS=""
OFFLINE_INSTALLATION="false"

# A failed start is reported at the end: the steps after it save the generated secrets and wait for the database migration
START_FAILED="false"

# These choose where the parts below come from, so they are read before install-Docker-args.sh parses all the arguments
for ((ARGUMENT_INDEX = 1; ARGUMENT_INDEX < $#; ARGUMENT_INDEX++)); do
	VALUE_INDEX=$((ARGUMENT_INDEX + 1))
	# Only the values of these three are assigned, the passwords among the arguments would show in the xtrace output
	case "${!ARGUMENT_INDEX}" in
		-gb | --gitbranch ) GIT_BRANCH="${!VALUE_INDEX}" ;;
		-ls | --localscripts ) LOCAL_SCRIPTS="${!VALUE_INDEX}" ;;
		-off | --offline ) OFFLINE_INSTALLATION="${!VALUE_INDEX}" ;;
	esac
done

if [[ -n "${GIT_BRANCH:-}" ]]; then
  DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/${PACKAGE_SYSNAME^^}/${LEGACY_PRODUCT}-buildtools/${GIT_BRANCH}/install/OneClickInstall"
fi

# Loads a part from the folder of this script or from the download server: load_part <path> [argument]...
load_part () {
	local PART="$1"
	shift
	if [ "${LOCAL_SCRIPTS}" = "true" ] || [ "${OFFLINE_INSTALLATION}" = "true" ]; then
		source "$(dirname "${BASH_SOURCE[0]}")/${PART}" "$@" || { echo "Error: failed to load ${PART}" >&2; exit 1; }
		return
	fi
	PART_FILE=$(mktemp) || exit 1
	if ! curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL_PREFIX}/${PART}" -o "${PART_FILE}" || [ ! -s "${PART_FILE}" ] || ! bash -n "${PART_FILE}"; then
		echo "Error: failed to download ${DOWNLOAD_URL_PREFIX}/${PART}" >&2
		exit 1
	fi
	source "${PART_FILE}" "$@"
	rm -f "${PART_FILE}"
}

# install-Docker-args.sh exits on --help and on a wrong parameter
trap 'rm -f "${PART_FILE:-}"' EXIT

load_part common/lib.sh
load_part common/docker.sh
# The call would print the secrets among the arguments in the xtrace output
pause_xtrace
load_part install-Docker-args.sh "$@"
resume_xtrace
load_part common/swap.sh
load_part common/ready.sh
# Docs lifecycle: fresh installs, adoption of an existing container and later updates
load_part install-Docker-docs.sh

# Files has a container of its own only in microservices, the other modes run it in ASC.Monolith
select_deployment_mode () {
  case "${DEPLOYMENT_MODE}" in
    standalone)
      CONTAINER_NAME="${PACKAGE_SYSNAME}-${PRODUCT}"
      FILES_CONTAINER="${CONTAINER_NAME}" FILES_PORT=5051
      IMAGE_NAME="${PACKAGE_SYSNAME}/${STATUS}${PRODUCT}"
      SERVICES=("${PRODUCT}")
      COMPOSE_FILES=(-f "${BASE_DIR}/docker-compose.yml")
      APP_COMPOSE_FILES=(-f "${BASE_DIR}/docker-compose.yml")
      ;;
    stack)
      CONTAINER_NAME="${PACKAGE_SYSNAME}-dotnet-services"
      FILES_CONTAINER="${CONTAINER_NAME}" FILES_PORT=5051
      IMAGE_NAME="${PACKAGE_SYSNAME}/${STATUS}${PRODUCT}-dotnet"
      SERVICES=("${PRODUCT}-stack" proxy)
      COMPOSE_FILES=()
      for SERVICE in "${SERVICES[@]}"; do
        COMPOSE_FILES+=(-f "${BASE_DIR}/${SERVICE}.yml")
      done
      APP_COMPOSE_FILES=(-f "${BASE_DIR}/${PRODUCT}-stack.yml")
      ;;
    *)
      CONTAINER_NAME="${PACKAGE_SYSNAME}-api"
      FILES_CONTAINER="${PACKAGE_SYSNAME}-files" FILES_PORT=5050
      IMAGE_NAME="${PACKAGE_SYSNAME}/${STATUS}${PRODUCT}-dotnet"
      SERVICES=(migration-runner identity "${PRODUCT}" proxy)
      COMPOSE_FILES=()
      for SERVICE in "${SERVICES[@]}"; do
        COMPOSE_FILES+=(-f "${BASE_DIR}/${SERVICE}.yml")
      done
      APP_COMPOSE_FILES=(-f "${BASE_DIR}/${PRODUCT}.yml")
      ;;
  esac
}

detect_current_deployment_mode () {
	is_command_exists docker || return 0

	if [ -n "$(docker ps -a -q -f "name=^${PACKAGE_SYSNAME}-${PRODUCT}$")" ]; then
		CURRENT_DEPLOYMENT_MODE="standalone"
	elif [ -n "$(docker ps -a -q -f "name=^${PACKAGE_SYSNAME}-dotnet-services$")" ]; then
		CURRENT_DEPLOYMENT_MODE="stack"
	elif [ -n "$(docker ps -a -q -f "name=^${PACKAGE_SYSNAME}-api$")" ]; then
		CURRENT_DEPLOYMENT_MODE="microservices"
	fi

	if [ -n "${CURRENT_DEPLOYMENT_MODE}" ] && [ "${DEPLOYMENT_MODE_SET}" != "true" ] && [ "${DEPLOYMENT_MODE}" != "${CURRENT_DEPLOYMENT_MODE}" ]; then
		DEPLOYMENT_MODE="${CURRENT_DEPLOYMENT_MODE}"
		select_deployment_mode
	fi
}

# The pre-update backups hold copies of .env and database dumps, so they go together with the installation directory
remove_local_data () {
	rm -rf "${BASE_DIR:?}" "${BASE_DIR%/}.backup" || echo "Failed to remove directory $BASE_DIR."
}

# Without Docker Desktop on macOS there is no container or volume, only the local files are left
uninstall_local_files () {
	echo "Docker is not installed, only the local files in ${BASE_DIR} are removed."
	remove_apps_renewal_job
	read -p "Keep configuration and Docs data for reinstallation? (Y/n): " KEEP_DATA
	if [[ ! "${KEEP_DATA,,}" =~ ^(y|yes)?$ ]]; then
		remove_local_data
	fi
	echo -e "Uninstallation of $PRODUCT_NAME \e[32mcompleted.\e[0m"
}

uninstall() {
    # Removing the product must not install Docker Desktop, only start it when it is there
    if is_macos && ! prepare_docker_desktop --no-install; then
        uninstall_local_files
        return 0
    fi
    local RESTORE_DOCS=false
    DOWN_ARGS=(down)
    select_deployment_mode
    detect_current_deployment_mode

    DOCKER_COMPOSE="$(docker compose version >/dev/null 2>&1 && echo 'docker compose' || echo 'docker-compose')"

    if [ -d "${BASE_DIR}/.docs-restore" ]; then
        load_document_server_restore || return 1
        RESTORE_DOCS=true
        REMOVE_DATA_SERVICES=n
        # Include all Apps services even after an interrupted uninstall.
        DOWN_ARGS+=(--remove-orphans)
        if [ -f "${BASE_DIR}/.docs-restore/storage.json" ]; then
            COMPOSE_PROJECT_NAME=$(jq -er '.project' "${BASE_DIR}/.docs-restore/storage.json") || return 1
            export COMPOSE_PROJECT_NAME
        fi
        if [ -z "${CURRENT_DEPLOYMENT_MODE}" ] && [ "${DEPLOYMENT_MODE_SET}" != true ] && \
            [ ! -f "${BASE_DIR}/docker-compose.yml" ]; then
            DEPLOYMENT_MODE=microservices
            select_deployment_mode
        fi
        echo "Removing Apps and restoring Docs; keeping Apps data and configuration."
        stop_apps_certificate_renewal "${COMPOSE_PROJECT_NAME:-$PACKAGE_SYSNAME}" || return 1
    fi

    if [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
        echo "Uninstallation of ${PRODUCT_NAME} (standalone)..."

        [ "${RESTORE_DOCS}" = true ] || read -p "Also remove data volumes (mysql, opensearch, documents)? (y/N): " REMOVE_DATA_SERVICES
        [[ "${REMOVE_DATA_SERVICES,,}" =~ ^(y|yes)$ ]] && DOWN_ARGS+=(-v)
        if [ "${RESTORE_DOCS}" != true ]; then
            # A background certbot renewal check (see apps-ssl-setup) may still hold the webroot volume.
            # Matched by repository, not by ancestor: apps-ssl-setup pins the Certbot tag and digest, and older scripts ran certbot/certbot:latest
            docker ps -a --filter "volume=${COMPOSE_PROJECT_NAME:-$PACKAGE_SYSNAME}_webroot_path" --format '{{.ID}} {{.Image}}' | awk '$2 ~ /^(docker\.io\/)?certbot\/certbot([:@]|$)/ {print $1}' | xargs -r docker rm -f >/dev/null
        fi
        compose_with_document_server_mounts "${COMPOSE_FILES[@]}" "${DOWN_ARGS[@]}" || {
            echo "Failed to remove ${PRODUCT_NAME}."
            [ "${RESTORE_DOCS}" != true ] || return 1
        }
        if [[ "${REMOVE_DATA_SERVICES,,}" =~ ^(y|yes)$ ]]; then
            # Data of meetings and chat, also when they are off now or came from another mode: docker-compose.yml does not declare all of it
            docker volume rm -f "${COMPOSE_PROJECT_NAME:-$PACKAGE_SYSNAME}"_{postgres_data,chat_files,meet_keys,meet_config,meet_recordings,meet_transcripts,meet_tracks,meet_models} >/dev/null
        fi
    else
        [ "${RESTORE_DOCS}" = true ] || read -p "Uninstall all dependencies (mysql, opensearch and others)? (y/N): " REMOVE_DATA_SERVICES

        if [ "${RESTORE_DOCS}" = true ] || [[ "${REMOVE_DATA_SERVICES,,}" =~ ^(y|yes)$ ]]; then
            SERVICES+=("db" "postgres" "rabbitmq" "redis" "opensearch" "dashboards" "fluent")
            [ "${RESTORE_DOCS}" = true ] || DOWN_ARGS+=(-v)
        fi

        remove_retired_containers
        for SERVICE in "${SERVICES[@]}" "ds" "meet-recorder" "meet-tracks" "meet" "chat"; do
            if [[ -f "$BASE_DIR/$SERVICE.yml" ]]; then
                echo "Uninstallation of $SERVICE..."
                compose_with_document_server_mounts -f "$BASE_DIR/$SERVICE.yml" "${DOWN_ARGS[@]}" || {
                    echo "Failed to remove $SERVICE."
                    [ "${RESTORE_DOCS}" != true ] || return 1
                }
            fi
        done
    fi

	remove_swap "${SWAPFILE}" "/${LEGACY_PRODUCT}_swapfile"

	if [ "${RESTORE_DOCS}" = true ]; then
		restore_document_server_container || return 1
		echo "Docs restored. Apps data, configuration and the shared network are retained."
		return 0
	fi

	docker network rm "${NETWORK_NAME}" 2>/dev/null || echo "Failed to remove network ${NETWORK_NAME}."
	# macOS keeps the renewal job in launchd; the cron.weekly script of Linux is left as before
	is_macos && remove_apps_renewal_job

	read -p "Keep configuration and Docs data for reinstallation? (Y/n): " KEEP_DATA

	if ! docker network inspect "${NETWORK_NAME}" >/dev/null 2>&1 && [[ -d "$BASE_DIR" ]]; then
		if [[ ! "${KEEP_DATA,,}" =~ ^(y|yes)?$ ]]; then
			remove_local_data
		fi
	fi

	echo -e "Uninstallation of $PRODUCT_NAME" \
		"$( [[ "${REMOVE_DATA_SERVICES,,}" =~ ^(y|yes)$ ]] && echo "and all dependencies" ) \e[32mcompleted.\e[0m"
}

# install-Docker-docs.sh calls it by this name, because it also works with a saved install-Docker.sh of 4.0
get_random_str () {
	random_string "$1"
}

install_docker_compose () {
	local COMPOSE_ASSET COMPOSE_URL COMPOSE_TMP COMPOSE_SHA_TMP

	COMPOSE_ASSET="docker-compose-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
	COMPOSE_URL="https://github.com/docker/compose/releases/latest/download/${COMPOSE_ASSET}"
	COMPOSE_TMP="$(mktemp)"
	COMPOSE_SHA_TMP="$(mktemp)"

	curl -fsSL --retry 3 --retry-delay 2 "${COMPOSE_URL}" -o "${COMPOSE_TMP}" || { rm -f "${COMPOSE_TMP}" "${COMPOSE_SHA_TMP}"; return 1; }
	curl -fsSL --retry 3 --retry-delay 2 "${COMPOSE_URL}.sha256" -o "${COMPOSE_SHA_TMP}" || { rm -f "${COMPOSE_TMP}" "${COMPOSE_SHA_TMP}"; return 1; }
	awk '{print $1 "  '"${COMPOSE_TMP}"'"}' "${COMPOSE_SHA_TMP}" | sha256sum -c - || { rm -f "${COMPOSE_TMP}" "${COMPOSE_SHA_TMP}"; return 1; }
	install -m 755 "${COMPOSE_TMP}" /usr/bin/docker-compose
	rm -f "${COMPOSE_TMP}" "${COMPOSE_SHA_TMP}"
	DOCKER_COMPOSE="docker-compose"
}

check_port_number () {
	[[ "$2" =~ ^[0-9]+$ ]] && (( 10#$2 >= 1 && 10#$2 <= 65535 )) || die "Invalid $1 $2"
}

# Prints the host ports that Apps publishes, as they were given
apps_ports () {
	echo "${EXTERNAL_PORT}"
	# Standalone always publishes HTTPS
	if [ -n "${CERTIFICATE_PATH}" ] || [ -n "${LETS_ENCRYPT_DOMAIN}" ] || [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
		echo "${EXTERNAL_PORT_HTTPS}"
	fi
}

check_ports () {
	local PORT PORTS=()
	check_port_number "external port" "${EXTERNAL_PORT}"
	check_port_number "external HTTPS port" "${EXTERNAL_PORT_HTTPS}"
	[ "${INSTALL_PRODUCT}" = "true" ] || return 0

	for PORT in $(apps_ports); do PORTS+=("$((10#${PORT}))"); done
	check_free_ports "${PORTS[@]}"
}

# The meetings' media port, a UDP one: checked unless a running container of ours has it, also on a portal's update
check_meet_port () {
	local LISTENERS HINT="" PORT="${MEET_PORT:-10000}"
	# Also with the meetings off: Compose takes the port anyway. Leading zeros would hide a busy port
	check_port_number "meetings port" "${PORT}"
	PORT=$((10#${PORT}))
	[ -z "${MEET_PORT}" ] || MEET_PORT="${PORT}"
	[ "${INSTALL_MEET}" = "true" ] || return 0
	if { docker port "${PACKAGE_SYSNAME}-meet"; docker port "${PACKAGE_SYSNAME}-${PRODUCT}"; } 2>/dev/null | grep -q "/udp -> .*:${PORT}$"; then
		return 0
	fi
	if is_macos; then
		LISTENERS=$(netstat -an | awk '$1 ~ /^udp/ {print $4}')
	else
		is_command_exists netstat || install_command ss iproute2 iproute
		# Both print the local address in the fourth field
		LISTENERS=$(if is_command_exists ss; then ss -lnu; else netstat -lnu; fi | awk '{print $4}')
	fi
	grep -q "[.:]${PORT}$" <<< "${LISTENERS}" || return 0

	# The default gives way and stays undecided; chosen or installed meetings stop the run before it changes anything
	if [ "${MEET_ENABLED}" != "true" ]; then
		echo "Note: UDP port ${PORT} is in use, so the meetings stay off; turn them on with --installmeet true --meetport <port>."
		INSTALL_MEET="false"
		return 0
	fi
	# In the other modes "false" leaves a container of the meetings, and the next run would turn them on again
	{ [ "${DEPLOYMENT_MODE}" != "standalone" ] && [ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-meet$" 2>/dev/null)" ]; } || \
		HINT=" To go on without the meetings, run with --installmeet false."
	die "The following UDP Port must be available for the meetings: ${PORT}. Free it or choose another one with --meetport <port>.${HINT}"
}

install_docker () {

	if [ "${DIST}" == "Ubuntu" ] || [ "${DIST}" == "Debian" ] || [[ "${DIST}" == CentOS* ]] || [ "${DIST}" == "Fedora" ] || [[ "${DIST}" == "Red Hat Enterprise Linux"* ]]; then

		run_remote_bash https://get.docker.com || die "Docker installation failed"
		systemctl start docker
		systemctl enable docker

	elif [ "${DIST}" == "SuSe" ]; then

		echo ""
		echo "Your operating system does not allow Docker CE installation."
		echo "You can install Docker EE using the manual here - https://docs.docker.com/engine/installation/linux/suse/"
		echo ""
		exit 1

	elif [ "${DIST}" == "altlinux" ]; then

		update_apt_lists
		apt-get -y install docker-io
		chkconfig docker on
		service docker start
		systemctl enable docker

	elif [ "${DIST}" == "DSM" ]; then

		synopkg install_from_server ContainerManager
		synopkg start ContainerManager

	else

		echo ""
		echo "Docker could not be installed automatically."
		echo "Please use this official instruction https://docs.docker.com/engine/installation/linux/other/ for its manual installation."
		echo ""
		exit 1

	fi

	if ! is_command_exists docker ; then
		echo "error while installing docker"
		exit 1
	fi
}

domain_check () {
	# Keep any domain detected from an existing Docs container.
	APP_DOMAIN_PORTAL=${APP_DOMAIN_PORTAL:-$(cut -d ',' -f 1 <<< "$LETS_ENCRYPT_DOMAIN")}
	APP_DOMAIN_PORTAL=${APP_DOMAIN_PORTAL:-${APP_URL_PORTAL:-$(get_env_parameter "APP_URL_PORTAL" "${PACKAGE_SYSNAME}-files" | awk -F[/:] '{if ($1 == "https") print $4; else print ""}')}}
	# Standalone's external HTTPS domain lives in SSL_DOMAIN.
	APP_DOMAIN_PORTAL=${APP_DOMAIN_PORTAL:-$(get_env_parameter "SSL_DOMAIN" "${PACKAGE_SYSNAME}-${PRODUCT}" | cut -d ',' -f 1)}
	APP_URL_PORTAL=${APP_DOMAIN_PORTAL:+http://${APP_DOMAIN_PORTAL}:${EXTERNAL_PORT}}
}

# The refresh of .env resets APP_URL_PORTAL, so keep the URL of the running container unless --appshost is given.
set_external_docs_callback_url () {
	[[ -n ${DOCUMENT_SERVER_HOST} && "${DOCUMENT_SERVER_ATTACHED}" != "true" && -z ${APP_URL_PORTAL} ]] || return 0
	local PREVIOUS_APP_URL_PORTAL
	PREVIOUS_APP_URL_PORTAL="$(get_env_parameter "APP_URL_PORTAL" "${CONTAINER_NAME}")"
	[[ "${PREVIOUS_APP_URL_PORTAL}" == *:8092 ]] || APP_URL_PORTAL="${PREVIOUS_APP_URL_PORTAL}"
}

# Prints the public IPv4 address of this server, looked up over HTTPS, or nothing when the answer is not an IPv4 address
get_public_ipv4 () {
	local PUBLIC_IP
	PUBLIC_IP="$(curl -fsS -4 --max-time 10 https://ifconfig.me 2>/dev/null)" || return 0
	if [[ "${PUBLIC_IP}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then printf '%s' "${PUBLIC_IP}"; fi
}

# An external Docs calls back to this server, so an address it can reach is required; an empty one would give http://:PORT.
set_apps_url_for_external_docs () {
	[[ -z ${APP_URL_PORTAL} ]] || return 0
	local PUBLIC_IP
	PUBLIC_IP="$(get_public_ipv4)"
	[[ -n "${PUBLIC_IP}" ]] || die "the address of this server for the Document Server callbacks cannot be detected. Pass --appshost."
	APP_URL_PORTAL="http://${PUBLIC_IP}:${EXTERNAL_PORT}"
}

establish_conn() {
	echo -n "Trying to establish $3 connection... "

	exec {FD}<> /dev/tcp/${1}/${2} && { exec {FD}>&-; echo "OK"; } || { echo "FAILURE"; exit 1; }
}

get_env_parameter () {
	local PARAMETER_NAME=$1
	local CONTAINER_NAME=$2
	local CONTAINER_EXIST=""
	local VALUE=""

	if [[ -z ${PARAMETER_NAME} ]]; then
		echo "Empty parameter name"
		exit 1
	fi

	if is_command_exists docker ; then
		[ -n "$CONTAINER_NAME" ] && CONTAINER_EXIST=$(docker ps -aqf "name=$CONTAINER_NAME")

		if [[ -n ${CONTAINER_EXIST} ]]; then
			VALUE=$(docker inspect --format='{{range .Config.Env}}{{println .}}{{end}}' "${CONTAINER_NAME}" | awk -v key="${PARAMETER_NAME}" '{ eq=index($0,"="); name=substr($0,1,eq-1); gsub(/^[ \t]+|[ \t]+$/,"",name); if (eq && name == key) { print substr($0,eq+1); exit } }')
		fi
	fi

	if [ -z "${VALUE}" ] && [ -f "${BASE_DIR}/.env" ]; then
		VALUE=$(awk -v key="${PARAMETER_NAME}" '{ eq=index($0,"="); name=substr($0,1,eq-1); gsub(/^[ \t]+|[ \t]+$/,"",name); if (eq && name == key) { print substr($0,eq+1); exit } }' "${BASE_DIR}/.env" | tr -d '\r')
	fi

	printf '%s\n' "${VALUE//\"/}"
}

get_tag_from_registry () {
	# Keep credentials and the registry token out of the xtrace log
	pause_xtrace
	local CREDENTIALS="" CREDENTIAL_HELPER REGISTRY_HOST TOKEN="" AUTH_HEADER="" ARCH REGISTRY_TAGS_URL JQ_FILTER HUB_FALLBACK="false" CURL_FLAGS="-fsS"

	if [[ -n ${REGISTRY_URL} ]]; then
		if [[ -n ${USERNAME} && -n ${PASSWORD} ]]; then
			CREDENTIALS=$(printf '%s:%s' "$USERNAME" "$PASSWORD" | base64 | tr -d '\n')
		elif [[ -f "$HOME/.docker/config.json" ]]; then
			# docker login names the entry host[:port], without the scheme and the path
			REGISTRY_HOST=$(sed -E 's~^https?://~~; s~/.*$~~' <<< "${REGISTRY_URL}")
			CREDENTIALS=$(jq -r --arg registry "${REGISTRY_HOST}" '.auths[$registry].auth // empty' "$HOME/.docker/config.json")
			CREDENTIAL_HELPER=$(jq -r --arg registry "${REGISTRY_HOST}" '.credHelpers[$registry] // .credsStore // empty' "$HOME/.docker/config.json")
			# Docker Desktop keeps the login in a credential store, which prints plain text instead of JSON when it has none
			if [[ -z ${CREDENTIALS} && -n ${CREDENTIAL_HELPER} ]]; then
				CREDENTIALS=$("docker-credential-${CREDENTIAL_HELPER}" get <<< "${REGISTRY_HOST}" 2>/dev/null | jq -r '"\(.Username):\(.Secret)" | @base64' 2>/dev/null)
			fi
		fi
		# Values written into a curl config must not carry quotes or line breaks
		[[ ${CREDENTIALS} =~ ^[A-Za-z0-9+/=]*$ ]] || CREDENTIALS=""

		AUTH_HEADER=${CREDENTIALS:+Authorization: Basic $CREDENTIALS}

		REGISTRY_TAGS_URL="${REGISTRY_URL%/}/v2/${1}/tags/list"
		JQ_FILTER='.tags | join("\n")'
	else
		if [[ -n ${USERNAME} && -n ${PASSWORD} ]]; then
			# A refused Hub API falls back to the registry API below, so its error is not shown
			HUB_FALLBACK="true"
			CURL_FLAGS="-fs"
			# The Hub API refuses tokens issued from an organization access token, so with one it is read anonymously (public repositories)
			if [[ ${PASSWORD} != dckr_oat_* ]]; then
				# /v2/auth/token takes a password or a personal access token
				# jq reads the credentials from its environment and curl from a pipe, so no process gets them as arguments
				TOKEN=$(HUB_USERNAME="$USERNAME" HUB_PASSWORD="$PASSWORD" jq -n '{identifier: env.HUB_USERNAME, secret: env.HUB_PASSWORD}' \
					| curl -fsS --retry 3 --max-time 30 -H "Content-Type: application/json" -X POST -d @- https://hub.docker.com/v2/auth/token | jq -r '.access_token // empty')
				[[ ${TOKEN} =~ ^[A-Za-z0-9._~+/=-]+$ ]] && AUTH_HEADER="Authorization: Bearer $TOKEN" || warn "Docker Hub login failed for ${USERNAME}; continuing without credentials."
				sleep 1
			fi
		fi
		ARCH="$(uname -m | sed -E 's/^(x86_64|amd64)$/amd64/; s/^(aarch64|arm64)$/arm64/')"
		REGISTRY_TAGS_URL="https://hub.docker.com/v2/repositories/${1}/tags?page_size=100"
		JQ_FILTER='.results[] | select(.name | test("^(?!99\\.).*")) | select(.images[]?.architecture=="'"$ARCH"'") | .name // empty'
	fi

	# Docker Hub pages its tag list through "next"; at most 10 pages (1000 tags) keep busy test repositories fast
	# The authorization header reaches curl as a config on stdin, so it stays off the command line
	local TAGS_URL="${REGISTRY_TAGS_URL}" TAGS_PAGE PAGE_COUNT=0 TAGS_FAILED="false"
	TAGS_RESP=()
	while [ -n "${TAGS_URL}" ] && [ "${PAGE_COUNT}" -lt 10 ]; do
		TAGS_PAGE=$(curl "${CURL_FLAGS}" --retry 3 --max-time 30 -K - -X GET "${TAGS_URL}" <<< "${AUTH_HEADER:+header = \"${AUTH_HEADER}\"}") || { TAGS_FAILED="true"; break; }
		mapfile -t -O "${#TAGS_RESP[@]}" TAGS_RESP < <(jq -r "${JQ_FILTER}" <<< "${TAGS_PAGE}" | grep -v -x "latest")
		TAGS_URL=$(jq -r '.next // empty' <<< "${TAGS_PAGE}" 2>/dev/null)
		# The authorization header goes along, so the next page must come from the same host
		[[ -z ${TAGS_URL} || ${TAGS_URL} == "${REGISTRY_TAGS_URL%%/v2/*}"/* ]] || break
		PAGE_COUNT=$((PAGE_COUNT + 1))
	done

	# The registry API takes every credential docker login does and returns the whole tag list at once, without the architectures
	if [[ "${HUB_FALLBACK}" == "true" && "${TAGS_FAILED}" == "true" && ${#TAGS_RESP[@]} -eq 0 ]]; then
		# The credentials reach curl as a config on a pipe; base64 output needs no escaping there
		TOKEN=$(printf 'header = "Authorization: Basic %s"\n' "$(printf '%s:%s' "$USERNAME" "$PASSWORD" | base64 | tr -d '\n')" \
			| curl -fsS --retry 3 --max-time 30 -K - "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${1}:pull" | jq -r '.token // empty')
		[[ ${TOKEN} =~ ^[A-Za-z0-9._~+/=-]+$ ]] && mapfile -t TAGS_RESP < <(curl -fsS --retry 3 --max-time 60 -K - "https://registry-1.docker.io/v2/${1}/tags/list" <<< "header = \"Authorization: Bearer ${TOKEN}\"" \
			| jq -r '.tags[]? | select(test("^(?!99\\.)") and . != "latest")')
		[ ${#TAGS_RESP[@]} -gt 0 ] || warn "neither the Docker Hub API nor the Docker registry API listed the tags of ${1} for ${USERNAME}."
	fi

	resume_xtrace
}

get_available_version () {
	if [ "${OFFLINE_INSTALLATION}" = "false" ]; then
		get_tag_from_registry "$1"
	else
		mapfile -t TAGS_RESP < <(docker images --format "{{.Tag}}" "$1" | grep -v -x "latest")
	fi

	VERSION_REGEX='^[0-9]+\.[0-9]+(\.[0-9]+){0,2}$'
	[ ${#TAGS_RESP[@]} -eq 1 ] && LATEST_TAG="${TAGS_RESP[0]}" || \
		LATEST_TAG=$(printf "%s\n" "${TAGS_RESP[@]}" | grep -E "$([[ $GIT_BRANCH == "develop" && -n $STATUS ]] && echo '^develop\.[0-9]+$' || echo "$VERSION_REGEX")" | sort -V | tail -n 1)
	# Fallback for 4testing develop tags.
	LATEST_TAG=${LATEST_TAG:-${STATUS:+$(printf "%s\n" "${TAGS_RESP[@]}" | sort -V | tail -n 1)}}

	if [ ! -z "${LATEST_TAG}" ]; then
		echo "${LATEST_TAG}" | sed "s/\"//g"
	else
		if [ "${OFFLINE_INSTALLATION}" = "false" ]; then
			echo "Unable to retrieve tag from ${1} repository" >&2
		else
			echo "Error: The image '${1}' is not found in the local Docker registry." >&2
		fi
		# It runs in a command substitution, where exit would end only that
		kill -s TERM $$
	fi
}

set_secrets () {
	APP_CORE_MACHINEKEY="${APP_CORE_MACHINEKEY:-$(get_env_parameter "APP_CORE_MACHINEKEY" "${CONTAINER_NAME}")}"
	[ "$UPDATE" != "true" ] && APP_CORE_MACHINEKEY="${APP_CORE_MACHINEKEY:-$(random_string 12)}"
	IDENTITY_ENCRYPTION_SECRET="${IDENTITY_ENCRYPTION_SECRET:-$(get_env_parameter "IDENTITY_ENCRYPTION_SECRET" "${IDENTITY_CONTAINER_NAME}")}"
	# A new key would make everything Identity has already encrypted unreadable, so an update must not invent one
	if [ -z "${IDENTITY_ENCRYPTION_SECRET}" ] && [ "${UPDATE}" = "true" ] && [ -n "$(docker ps -aqf "name=${IDENTITY_CONTAINER_NAME}" 2>/dev/null)" ]; then
		die "cannot read the Identity encryption secret of the installed product; set IDENTITY_ENCRYPTION_SECRET and run the update again."
	fi
	IDENTITY_ENCRYPTION_SECRET="${IDENTITY_ENCRYPTION_SECRET:-$(random_string 12)}"
}

set_rabbitmq_password () {
	# A fresh install gives the bundled RabbitMQ its own password; an update keeps the one it already runs with,
	# because the broker takes the password only when its data is first created
	[ -z "${RABBIT_HOST}" ] && [ "${INSTALL_RABBITMQ}" = "true" ] && [ "${UPDATE}" != "true" ] || return 0
	RABBIT_PASSWORD="${RABBIT_PASSWORD:-$(random_string 20)}"
}

set_mysql_params () {
	MYSQL_PASSWORD="${MYSQL_PASSWORD:-$(get_env_parameter "MYSQL_PASSWORD" "${CONTAINER_NAME}")}"
	MYSQL_PASSWORD="${MYSQL_PASSWORD:-$(random_string 20)}"

	MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-$(get_env_parameter "MYSQL_ROOT_PASSWORD" "${CONTAINER_NAME}")}"
	MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-$(random_string 20)}"

	MYSQL_DATABASE="${MYSQL_DATABASE:-$(get_env_parameter "MYSQL_DATABASE" "${CONTAINER_NAME}")}"
	MYSQL_USER="${MYSQL_USER:-$(get_env_parameter "MYSQL_USER" "${CONTAINER_NAME}")}"
	MYSQL_HOST="${MYSQL_HOST:-$(get_env_parameter "MYSQL_HOST" "${CONTAINER_NAME}")}"
	MYSQL_PORT="${MYSQL_PORT:-$(get_env_parameter "MYSQL_PORT" "${CONTAINER_NAME}")}"
}

set_apps_params() {
	ENV_EXTENSION=${ENV_EXTENSION:-$(get_env_parameter "ENV_EXTENSION" "${CONTAINER_NAME}")}
	VOLUMES_DIR=${VOLUMES_DIR:-$(get_env_parameter "VOLUMES_DIR")}
	APP_CORE_BASE_DOMAIN=${APP_CORE_BASE_DOMAIN:-$(get_env_parameter "APP_CORE_BASE_DOMAIN" "${CONTAINER_NAME}")}
	if [ "${EXTERNAL_PORT_SET}" != true ]; then
		EXTERNAL_PORT=$(get_env_parameter "EXTERNAL_PORT" "${CONTAINER_NAME}")
		EXTERNAL_PORT=${EXTERNAL_PORT:-80}
	fi
	if [ "${EXTERNAL_PORT_HTTPS_SET}" != true ]; then
		EXTERNAL_PORT_HTTPS=$(get_env_parameter "EXTERNAL_PORT_HTTPS" "${CONTAINER_NAME}")
		EXTERNAL_PORT_HTTPS=${EXTERNAL_PORT_HTTPS:-443}
	fi

	PREVIOUS_ELK_VERSION=$(get_env_parameter "ELK_VERSION")
	PREVIOUS_MCP_IMAGE=$(get_mcp_image_id)
	ELK_SCHEME=${ELK_SCHEME:-$(get_env_parameter "ELK_SCHEME" "${CONTAINER_NAME}")}
	# (DS v3.2.0) Legacy ELK_SHEME typo fallback.
	ELK_SCHEME=${ELK_SCHEME:-$(get_env_parameter "ELK_SHEME" "${CONTAINER_NAME}")}
	ELK_HOST=${ELK_HOST:-$(get_env_parameter "ELK_HOST" "${CONTAINER_NAME}")}
	ELK_PORT=${ELK_PORT:-$(get_env_parameter "ELK_PORT" "${CONTAINER_NAME}")}

	REDIS_HOST=${REDIS_HOST:-$(get_env_parameter "REDIS_HOST" "${CONTAINER_NAME}")}
	REDIS_PORT=${REDIS_PORT:-$(get_env_parameter "REDIS_PORT" "${CONTAINER_NAME}")}
	REDIS_USER_NAME=${REDIS_USER_NAME:-$(get_env_parameter "REDIS_USER_NAME" "${CONTAINER_NAME}")}
	REDIS_PASSWORD=${REDIS_PASSWORD:-$(get_env_parameter "REDIS_PASSWORD" "${CONTAINER_NAME}")}

	RABBIT_HOST=${RABBIT_HOST:-$(get_env_parameter "RABBIT_HOST" "${CONTAINER_NAME}")}
	RABBIT_PORT=${RABBIT_PORT:-$(get_env_parameter "RABBIT_PORT" "${CONTAINER_NAME}")}
	RABBIT_USER_NAME=${RABBIT_USER_NAME:-$(get_env_parameter "RABBIT_USER_NAME" "${CONTAINER_NAME}")}
	RABBIT_PASSWORD=${RABBIT_PASSWORD:-$(get_env_parameter "RABBIT_PASSWORD" "${CONTAINER_NAME}")}
	RABBIT_VIRTUAL_HOST=${RABBIT_VIRTUAL_HOST:-$(get_env_parameter "RABBIT_VIRTUAL_HOST" "${CONTAINER_NAME}")}
	
	DASHBOARDS_USERNAME=${DASHBOARDS_USERNAME:-$(get_env_parameter "DASHBOARDS_USERNAME" "${CONTAINER_NAME}")}
	DASHBOARDS_PASSWORD=${DASHBOARDS_PASSWORD:-$(get_env_parameter "DASHBOARDS_PASSWORD" "${CONTAINER_NAME}")}

	CERTIFICATE_PATH=${CERTIFICATE_PATH:-$(get_env_parameter "CERTIFICATE_PATH")}
	CERTIFICATE_KEY_PATH=${CERTIFICATE_KEY_PATH:-$(get_env_parameter "CERTIFICATE_KEY_PATH")}
	DHPARAM_PATH=${DHPARAM_PATH:-$(get_env_parameter "DHPARAM_PATH")}
	EXTRA_HOSTS=${EXTRA_HOSTS:-$(get_env_parameter "EXTRA_HOSTS")}
	CONFIG_OVERRIDE=${CONFIG_OVERRIDE:-$(get_env_parameter "CONFIG_OVERRIDE")}
}

set_installation_type_data () {
	detect_current_deployment_mode
	if [ -n "${CURRENT_DEPLOYMENT_MODE}" ]; then
		UPDATE="${UPDATE:-true}"
	elif [ "${UPDATE}" = "true" ]; then
		# An explicit --update without an installed product is a fresh install: otherwise Docs adoption, port checks and secret generation are skipped.
		warn "no existing ${PRODUCT_NAME} installation found; ignoring --update and performing a fresh install."
		UPDATE="false"
	fi
	if [ -z "${DOCUMENT_SERVER_IMAGE_NAME}" ]; then
		DOCUMENT_SERVER_IMAGE_NAME="${PACKAGE_SYSNAME}/${STATUS}documentserver"
		case "${INSTALLATION_TYPE}" in
			"developer") DOCUMENT_SERVER_IMAGE_NAME+="-de" ;;
			"enterprise") DOCUMENT_SERVER_IMAGE_NAME+="-ee" ;;
		esac
	fi
}

# Puts the files of the chosen mode into STAGING_DIR; the installed ones stay until replace_files
download_files () {
	local DOCKER_TARBALL DOWNLOAD_URL ARCHIVE_FILE DOCS_FILE MAIN_COMPOSE_FILE
	local TAR_ARGS=()
	# replace_files removes installer files: never place retained Apps data in that cleanup area, including through a symlink
	if [ -d "${BASE_DIR}/.docs-restore" ] && [ -n "${VOLUMES_DIR}" ]; then
		local REAL_BASE REAL_VOLUMES
		REAL_BASE=$(readlink -m -- "${BASE_DIR}") || return 1
		REAL_VOLUMES=$(readlink -m -- "${VOLUMES_DIR}") || return 1
		case "${REAL_VOLUMES}/" in
			"${REAL_BASE}/DocumentServer/"*|"${REAL_BASE}/certs/"*) ;;
			"${REAL_BASE}/"*) echo "Apps volumes must be outside the installer configuration directory: ${VOLUMES_DIR}" >&2; return 1 ;;
		esac
	fi

	case "${DEPLOYMENT_MODE}" in
		standalone) DOCKER_TARBALL="docker-standalone.tar.gz" ;;
		stack)      DOCKER_TARBALL="docker-stack.tar.gz" ;;
		*)          DOCKER_TARBALL="docker.tar.gz" ;;
	esac

	[ "${OFFLINE_INSTALLATION}" = "false" ] && echo -n "Downloading configuration files to ${BASE_DIR}..." || echo "Unzip ${DOCKER_TARBALL} to ${BASE_DIR}..."

	rm -rf "${STAGING_DIR}" && mkdir -p "${STAGING_DIR}" && chmod 700 "${STAGING_DIR}" || return 1
	ARCHIVE_FILE="${STAGING_DIR}/${DOCKER_TARBALL}"
	trap 'rm -rf "${STAGING_DIR}"; trap - RETURN' RETURN

	if [ "${OFFLINE_INSTALLATION}" = "false" ]; then
		if [ -z "${GIT_BRANCH}" ]; then
			DOWNLOAD_URL="https://download.${PACKAGE_SYSNAME}.com/${PRODUCT}/${DOCKER_TARBALL}"
		else
			DOWNLOAD_URL="https://codeload.github.com/${PACKAGE_SYSNAME}/${LEGACY_PRODUCT}-buildtools/tar.gz/${GIT_BRANCH}"
			if [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
				TAR_ARGS=(--strip-components=4 --wildcards '*/install/docker/standalone/*')
			else
				TAR_ARGS=(--strip-components=3 --wildcards '*/install/docker/*')
			fi
		fi
		curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL}" -o "${ARCHIVE_FILE}" || { echo "FAIL"; echo "Error: failed to download ${DOWNLOAD_URL}" >&2; return 1; }
		tar -xzf "${ARCHIVE_FILE}" -C "${STAGING_DIR}" "${TAR_ARGS[@]}" || { echo "FAIL"; echo "Error: failed to unpack ${DOCKER_TARBALL}" >&2; return 1; }
	else
		if [ -f "$(dirname "$0")/${DOCKER_TARBALL}" ]; then
			tar -xf "$(dirname "$0")/${DOCKER_TARBALL}" -C "${STAGING_DIR}" || { echo "FAIL"; echo "Error: failed to unpack ${DOCKER_TARBALL}" >&2; return 1; }
		else
			echo "Error: ${DOCKER_TARBALL} not found in the same directory as the script."
			echo "You need to download the ${DOCKER_TARBALL} file from https://download.${PACKAGE_SYSNAME}.com/${PRODUCT}/${DOCKER_TARBALL}"
			return 1
		fi
	fi

	if [ ! -f "${STAGING_DIR}/.env" ]; then
		echo "FAIL"
		echo "Error: ${DOCKER_TARBALL} does not contain .env" >&2
		return 1
	fi

	# The stack archive ships apps-stack.yml and no apps.yml
	case "${DEPLOYMENT_MODE}" in
		standalone) MAIN_COMPOSE_FILE="docker-compose.yml" ;;
		stack)      MAIN_COMPOSE_FILE="apps-stack.yml" ;;
		*)          MAIN_COMPOSE_FILE="apps.yml" ;;
	esac
	[ -f "${STAGING_DIR}/${MAIN_COMPOSE_FILE}" ] || { echo "FAIL"; echo "Error: ${DOCKER_TARBALL} does not contain ${MAIN_COMPOSE_FILE}" >&2; return 1; }

	# replace_files turns a symlinked config into a directory, so the settings of the adopted Docs come along
	if [ -L "${BASE_DIR}/config" ]; then
		mkdir -p "${STAGING_DIR}/config" || return 1
		for DOCS_FILE in ds.env ds-mounts.json; do
			[ ! -f "${BASE_DIR}/config/${DOCS_FILE}" ] || cp -a "${BASE_DIR}/config/${DOCS_FILE}" "${STAGING_DIR}/config/" || return 1
		done
	fi

	rm -f "${ARCHIVE_FILE}"
	chmod 600 "${STAGING_DIR}/.env" || return 1
	trap - RETURN

	echo "OK"
}

# Runs before anything installed is changed: the helpers use the staged files through the local BASE_DIR, but COMPOSE_FILES still name the installed ones
check_staged_files () {
	local BASE_DIR="${STAGING_DIR}"

	save_meet_chat_params

	check_docker_image

	services_check_connection

	save_common_params
}

# Shared by all deployment modes; a repeated run after an interrupted one reads them from .env, as the containers may be gone by then
save_common_params () {
	reconfigure ENV_EXTENSION "${ENV_EXTENSION}"
	reconfigure APP_CORE_BASE_DOMAIN "${APP_CORE_BASE_DOMAIN}"
	reconfigure APP_CORE_MACHINEKEY "${APP_CORE_MACHINEKEY}"
	reconfigure IDENTITY_ENCRYPTION_SECRET "${IDENTITY_ENCRYPTION_SECRET}"
	reconfigure EXTERNAL_PORT "${EXTERNAL_PORT}"
	reconfigure EXTERNAL_PORT_HTTPS "${EXTERNAL_PORT_HTTPS}"
	reconfigure DATABASE_MIGRATION "${DATABASE_MIGRATION}"
	reconfigure MYSQL_DATABASE "${MYSQL_DATABASE}"
	reconfigure MYSQL_USER "${MYSQL_USER}"
	reconfigure MYSQL_PASSWORD "${MYSQL_PASSWORD}"
	reconfigure MYSQL_ROOT_PASSWORD "${MYSQL_ROOT_PASSWORD}"
	reconfigure DOCUMENT_SERVER_JWT_HEADER "${DOCUMENT_SERVER_JWT_HEADER}"
	reconfigure DOCUMENT_SERVER_JWT_SECRET "${DOCUMENT_SERVER_JWT_SECRET}"
	reconfigure DASHBOARDS_USERNAME "${DASHBOARDS_USERNAME}"
	reconfigure DASHBOARDS_PASSWORD "${DASHBOARDS_PASSWORD}"
}

replace_files () {
	# .env goes first and by a rename: an interruption never leaves the installation without its passwords
	# Inherited certs, the original Docs return point and the settings of the adopted Docs never leave their place
	mv -f "${STAGING_DIR}/.env" "${BASE_DIR}/.env" \
		&& { [ ! -L "${BASE_DIR}/config" ] || { rm -f "${BASE_DIR}/config" && cp -a "${STAGING_DIR}/config" "${BASE_DIR}/"; }; } \
		&& find "${BASE_DIR:?}" -mindepth 1 -maxdepth 1 -not -name "DocumentServer" -not -name "certs" -not -name ".docs-restore" -not -name ".env" -not -name "config" -not -name "${STAGING_DIR##*/}" -exec rm -rf {} + \
		&& mkdir -p "${BASE_DIR}/config" \
		&& find "${BASE_DIR:?}/config" -mindepth 1 -maxdepth 1 -not -name "ds.env" -not -name "ds-mounts.json" -exec rm -rf {} + \
		&& cp -a "${STAGING_DIR}/." "${BASE_DIR}/" \
		|| { echo "Error: failed to replace the files in ${BASE_DIR}; the settings are kept, fix the cause and run the installer again" >&2; return 1; }
	rm -rf "${STAGING_DIR}"
}

# An existing Let's Encrypt renewal job keeps the Certbot image it was written with until apps-ssl-setup runs again, so an update points it at the pinned one
pin_certbot_in_renewal_job () {
	local CERTBOT_IMAGE RENEW_FILE
	CERTBOT_IMAGE=$(sed -n 's/^CERTBOT_IMAGE="\([^"]*\)"$/\1/p' "${BASE_DIR}/config/${PRODUCT}-ssl-setup" 2>/dev/null)
	[ -n "${CERTBOT_IMAGE}" ] || return 0
	# Linux keeps the job in cron.weekly, macOS next to the certificates; neither exists without Let's Encrypt
	for RENEW_FILE in "/etc/cron.weekly/${PRODUCT}-renew-letsencrypt" "/etc/cron.weekly/${LEGACY_PRODUCT}-renew-letsencrypt" "${BASE_DIR}/certs/${PRODUCT}-renew-letsencrypt"; do
		[ -f "${RENEW_FILE}" ] && [ ! -L "${RENEW_FILE}" ] || continue
		grep -qE '(^|[[:space:]])certbot/certbot(:[^[:space:]]*)?[[:space:]]+renew' "${RENEW_FILE}" || continue
		sed -i -E "s#(^|[[:space:]])certbot/certbot(:[^[:space:]]*)?([[:space:]]+renew)#\1${CERTBOT_IMAGE}\3#" "${RENEW_FILE}" \
			&& echo "Pointed ${RENEW_FILE} at ${CERTBOT_IMAGE}" \
			|| warn "could not update the Certbot image in ${RENEW_FILE}"
	done
}

reconfigure () {
	local VARIABLE_NAME="$1"
	local VARIABLE_VALUE="$2"
	local ENV_FILE="${BASE_DIR}/.env"
	local ENV_TMP

	if [[ -n ${VARIABLE_VALUE} ]]; then
		[[ "${VARIABLE_NAME}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Invalid .env variable name: ${VARIABLE_NAME}" >&2; exit 1; }
		[[ "${VARIABLE_VALUE}" != *$'\n'* && "${VARIABLE_VALUE}" != *$'\r'* ]] || { echo "Invalid multiline value for ${VARIABLE_NAME}" >&2; exit 1; }
		[ -f "${ENV_FILE}" ] || { echo "Missing ${ENV_FILE}" >&2; exit 1; }

		# The value reaches awk through the environment: it stays off the command line and its backslashes are kept as they are
		ENV_TMP="$(mktemp "${BASE_DIR}/.env.XXXXXX")" && ENV_VALUE="${VARIABLE_VALUE}" awk -v key="${VARIABLE_NAME}" \
			'BEGIN { value=ENVIRON["ENV_VALUE"] } { eq=index($0,"="); name=substr($0,1,eq-1); indent=name; sub(/[^ \t].*$/,"",indent); gsub(/^[ \t]+|[ \t]+$/,"",name); if (!updated && eq && name == key) { print indent key "=" value; updated=1; next } print } END { if (!updated) print key "=" value }' \
			"${ENV_FILE}" > "${ENV_TMP}" && mv -f "${ENV_TMP}" "${ENV_FILE}" \
			|| { rm -f "${ENV_TMP}"; die "failed to write ${VARIABLE_NAME} to ${ENV_FILE}"; }
	fi
}

opensearch_set_heap_size () {
	local TARGET_FILE="$1"
	local SAFE_MEMORY HEAP

	SAFE_MEMORY=$(( ( $(total_memory) - 1024 ) / 2 ))
	HEAP=$(( SAFE_MEMORY < 2048 ? 1 : SAFE_MEMORY < 4096 ? 2 : 4 ))
	sed -i "s/Xms[0-9]g/Xms${HEAP}g/g; s/Xmx[0-9]g/Xmx${HEAP}g/g" "${TARGET_FILE}"
}

wait_mysql_healthy () {
	echo -n "Waiting for MySQL container to become healthy..."
	if timeout 180 bash -c "while ! docker inspect --format '{{json .State.Health.Status }}' ${PACKAGE_SYSNAME}-mysql-server | grep -q '\"healthy\"'; do sleep 2; done"; then
		echo "OK"
	else
		echo "FAILED"
		warn "${PACKAGE_SYSNAME}-mysql-server is not healthy after 180 seconds; its last log lines:"
		docker logs --tail 30 "${PACKAGE_SYSNAME}-mysql-server" >&2 2>&1 || true
	fi
}

# (DS v4.0.0) Docs UID varies; keep WOPI keys readable.
chown_excluding_wopi_keys () {
	find "$2" \( -name wopi_private.key -o -name wopi_public.key \) -prune -o -exec chown "$1" {} +
}

# The same as chown_excluding_wopi_keys from a container (keep the excluded names in sync): on macOS the host cannot give files to another owner.
# MOUNT is a volume name or a directory, EXTRA_DIRS are created inside it first.
# Running Docs creates and removes temporary files meanwhile, so a pass that met a vanished file is repeated once.
chown_from_container () {
	local MOUNT="$1" OWNER="$2" EXTRA_DIRS="${3:-}"
	docker run --rm --user 0 --entrypoint sh -v "${MOUNT}:/volume" "$(get_helper_image)" -c \
		'pass() { find /volume \( -name wopi_private.key -o -name wopi_public.key \) -prune -o -exec chown "$1" {} +; }; [ -z "$2" ] || mkdir -p $2; pass "$1" || pass "$1"' \
		sh "${OWNER}" "${EXTRA_DIRS}"
}

get_app_image () {
	echo "$(get_env_parameter "REGISTRY")${IMAGE_NAME}:${DOCKER_TAG}"
}

# Prefer the already pulled app image so offline installs need no extra download; with a registry Docker Hub may be out of reach, so it is always the app image
get_helper_image () {
	local APP_IMAGE
	APP_IMAGE="$(get_app_image)"
	if [ -n "$(get_env_parameter "REGISTRY")" ] || docker image inspect "${APP_IMAGE}" >/dev/null 2>&1; then
		echo "${APP_IMAGE}"
	else
		echo "alpine"
	fi
}

chown_app_volumes () {
	# (DS v3.8.0) Ensure app volumes are owned by the app user.
	local VOLUME_OWNER="$(get_env_parameter "UID"):$(get_env_parameter "GID")"
	if [ -n "${VOLUMES_DIR}" ]; then
		mkdir -p "${VOLUMES_DIR}/app_data/Studio" "${VOLUMES_DIR}/app_data/Products" "${VOLUMES_DIR}/log_data"
		if is_macos; then
			local DIR_NAME
			for DIR_NAME in app_data log_data; do
				chown_from_container "${VOLUMES_DIR}/${DIR_NAME}" "${VOLUME_OWNER}" || return 1
			done
		else
			chown_excluding_wopi_keys "${VOLUME_OWNER}" "${VOLUMES_DIR}/app_data"
			chown_excluding_wopi_keys "${VOLUME_OWNER}" "${VOLUMES_DIR}/log_data"
		fi
	else
		local PROJECT_NAME="${COMPOSE_PROJECT_NAME:-$PACKAGE_SYSNAME}"
		local PROJECT_FILTER=(--filter "label=com.docker.compose.project=${PROJECT_NAME}" --filter name=app_data --filter name=log_data)
		local VOLUME_NAMES
		mapfile -t VOLUME_NAMES < <(docker volume ls -q "${PROJECT_FILTER[@]}")

		local NAME DEFAULT_VOLUME_NAME
		for NAME in app_data log_data; do
			DEFAULT_VOLUME_NAME="${PROJECT_NAME}_${NAME}"
			docker volume inspect "${DEFAULT_VOLUME_NAME}" &>/dev/null || docker volume create \
				--label "com.docker.compose.project=${PROJECT_NAME}" \
				--label "com.docker.compose.volume=${NAME}" \
				"${DEFAULT_VOLUME_NAME}" >/dev/null || return 1
			VOLUME_NAMES+=("${DEFAULT_VOLUME_NAME}")
		done

		mapfile -t VOLUME_NAMES < <(printf "%s\n" "${VOLUME_NAMES[@]}" | sort -u)
		for VOLUME_NAME in "${VOLUME_NAMES[@]}"; do
			if is_macos; then
				# Volume mount points live inside the Docker Desktop VM, so adjust them from a container
				local APP_DIRS=""
				[[ "${VOLUME_NAME}" == *app_data ]] && APP_DIRS="/volume/Studio /volume/Products"
				chown_from_container "${VOLUME_NAME}" "${VOLUME_OWNER}" "${APP_DIRS}" || return 1
				continue
			fi
			local MOUNT_POINT="$(docker volume inspect --format '{{.Mountpoint}}' "${VOLUME_NAME}")"
			[[ "${VOLUME_NAME}" == *app_data ]] && mkdir -p "${MOUNT_POINT}/Studio" "${MOUNT_POINT}/Products"
			chown_excluding_wopi_keys "${VOLUME_OWNER}" "${MOUNT_POINT}"
		done
	fi
}

setup_custom_config () {
	[ -n "${CONFIG_OVERRIDE}" ] || return 0
	[ -d "${CONFIG_OVERRIDE}" ] && CONFIG_OVERRIDE="${CONFIG_OVERRIDE%/}/appsettings.${INSTALLATION_TYPE}.json"
	# Persist the resolved file path: Compose mounts whatever .env holds, and a directory cannot be mounted over a file
	reconfigure CONFIG_OVERRIDE "${CONFIG_OVERRIDE}"
	mkdir -p "$(dirname "${CONFIG_OVERRIDE}")" || die "Failed to create the config override directory: $(dirname "${CONFIG_OVERRIDE}")"
	if [ ! -f "${CONFIG_OVERRIDE}" ]; then
		if [ "${INSTALLATION_TYPE}" = "community" ]; then
			echo '{}' > "${CONFIG_OVERRIDE}"
		elif ! docker run --rm --entrypoint cat "$(get_app_image)" "/app/onlyoffice/config/appsettings.${INSTALLATION_TYPE}.json" > "${CONFIG_OVERRIDE}" 2>/dev/null; then
			rm -f "${CONFIG_OVERRIDE}"; die "failed to seed ${CONFIG_OVERRIDE} from the image."
		fi
	fi
	for compose_file in "${APP_COMPOSE_FILES[@]}"; do
		[ "${compose_file}" = "-f" ] || sed -i 's|^\(\s*\)#\(-\s*${CONFIG_OVERRIDE}:\)|\1\2|' "${compose_file}"
	done
}

# Creates a data directory with the owner and the mode of the one in the image, as Docker does for a named volume: create_data_dir <directory> <compose file> <directory in the image>
create_data_dir () {
	local DATA_DIR="$1" IMAGE_DIR="$3" IMAGE OWNER MODE
	IMAGE=$(${DOCKER_COMPOSE} -f "$2" config | awk '/image:/ {print $2; exit}')
	mkdir -p "${DATA_DIR}" || return 1
	if is_macos; then
		docker run --rm --user 0 --entrypoint sh -v "${DATA_DIR}:/target" "${IMAGE}" -c \
			'chown "$(stat -c %u:%g "$1")" /target && chmod "$(stat -c %a "$1")" /target' sh "${IMAGE_DIR}"
		return
	fi
	read -r OWNER MODE < <(docker run --rm "${IMAGE}" stat -c '%u:%g %a' "${IMAGE_DIR}")
	# Not fatal: NFS refuses this to root, the administrator prepares the directory there
	chown "${OWNER}" "${DATA_DIR}" && chmod "${MODE}" "${DATA_DIR}" || warn "failed to set the owner and the mode of ${DATA_DIR}"
}

install_mysql_server () {
	if [[ -z ${MYSQL_HOST} ]] && [ "$INSTALL_MYSQL_SERVER" == "true" ]; then
		if [ -n "${VOLUMES_DIR}" ]; then
			create_data_dir "${VOLUMES_DIR}/mysql_data" "${BASE_DIR}/db.yml" /var/lib/mysql || return 1
		fi
		${DOCKER_COMPOSE} -f ${BASE_DIR}/db.yml up -d --force-recreate
	elif [ "$INSTALL_MYSQL_SERVER" == "pull" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/db.yml pull
	fi
}

install_rabbitmq () {
	if [[ -z ${RABBIT_HOST} ]] && [ "$INSTALL_RABBITMQ" == "true" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/rabbitmq.yml up -d
	elif [ "$INSTALL_RABBITMQ" == "pull" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/rabbitmq.yml pull
	fi
}

install_redis () {
	if [[ -z ${REDIS_HOST} ]] && [ "$INSTALL_REDIS" == "true" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/redis.yml up -d
	elif [ "$INSTALL_REDIS" == "pull" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/redis.yml pull
	fi
}

install_elasticsearch () {
	if [[ -z ${ELK_HOST} ]] && [ "$INSTALL_ELASTICSEARCH" == "true" ]; then
		if [ -n "${VOLUMES_DIR}" ]; then
			create_data_dir "${VOLUMES_DIR}/os_data" "${BASE_DIR}/opensearch.yml" /usr/share/opensearch/data || return 1
		fi

		opensearch_set_heap_size "${BASE_DIR}/opensearch.yml"

		${DOCKER_COMPOSE} -f ${BASE_DIR}/opensearch.yml up -d
	elif [ "$INSTALL_ELASTICSEARCH" == "pull" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/opensearch.yml pull
	fi
}

install_fluent_bit () {
	if [ "$INSTALL_FLUENT_BIT" == "true" ]; then
		[ ! -z "$ELK_HOST" ] && sed -i "s/ELK_CONTAINER_NAME/ELK_HOST/g" $BASE_DIR/fluent.yml ${BASE_DIR}/dashboards.yml

		OPENSEARCH_INDEX="${OPENSEARCH_INDEX:-"${PACKAGE_SYSNAME}-fluent-bit"}"
		if crontab -l | grep -q "${OPENSEARCH_INDEX}"; then
			crontab -l | grep -v "${OPENSEARCH_INDEX}" | crontab -
		fi
		(crontab -l 2>/dev/null; echo "0 0 */1 * * curl -s -X POST $(get_env_parameter 'ELK_SCHEME')://${ELK_HOST:-127.0.0.1}:$(get_env_parameter 'ELK_PORT')/${OPENSEARCH_INDEX}/_delete_by_query -H 'Content-Type: application/json' -d '{\"query\": {\"range\": {\"@timestamp\": {\"lt\": \"now-30d\"}}}}'") | crontab -

		sed -i "s/OPENSEARCH_HOST/${ELK_HOST:-"${PACKAGE_SYSNAME}-opensearch"}/g" "${BASE_DIR}/config/fluent-bit.conf"
		sed -i "s/OPENSEARCH_PORT/$(get_env_parameter "ELK_PORT")/g" ${BASE_DIR}/config/fluent-bit.conf
		sed -i "s/OPENSEARCH_INDEX/${OPENSEARCH_INDEX}/g" ${BASE_DIR}/config/fluent-bit.conf

		reconfigure DASHBOARDS_USERNAME "${DASHBOARDS_USERNAME:-"${PACKAGE_SYSNAME}"}"
		reconfigure DASHBOARDS_PASSWORD "${DASHBOARDS_PASSWORD:-$(random_string 20)}"
		
		${DOCKER_COMPOSE} -f ${BASE_DIR}/fluent.yml -f ${BASE_DIR}/dashboards.yml up -d
	elif [ "$INSTALL_FLUENT_BIT" == "pull" ]; then
		${DOCKER_COMPOSE} -f ${BASE_DIR}/fluent.yml -f ${BASE_DIR}/dashboards.yml pull
	fi
}

# Creates the index pattern of the Fluent Bit logs on @timestamp, so Discover shows them without Dashboards Management; an existing one is kept
setup_dashboards_index_pattern () {
	local CONTAINER INDEX="${OPENSEARCH_INDEX:-"${PACKAGE_SYSNAME}-fluent-bit"}" URL="http://localhost:5601/dashboards" STATUS DEADLINE=$((SECONDS + 300))
	CONTAINER=$(get_env_parameter "DASHBOARDS_CONTAINER_NAME" | sed "s/\${CONTAINER_PREFIX}/${PACKAGE_SYSNAME}-/g")
	echo -n "Creating the ${INDEX} index pattern in Dashboards... "

	# The Dashboards image ships curl for its health check
	until docker exec "${CONTAINER}" curl -sf -o /dev/null --max-time 10 "${URL}/api/status" >/dev/null 2>&1; do
		[ "${SECONDS}" -lt "${DEADLINE}" ] || { echo "skipped, Dashboards does not answer; create it in Dashboards Management"; return 0; }
		sleep 10
	done

	# A pattern made by hand in Dashboards Management has a random id, so it is found by its title
	if docker exec "${CONTAINER}" curl -sf --max-time 30 "${URL}/api/saved_objects/_find?type=index-pattern&fields=title&per_page=10000" 2>/dev/null \
		| tr -d ' \n' | grep -qF "\"title\":\"${INDEX}\""; then
		echo "already exists"
		return 0
	fi

	STATUS=$(docker exec "${CONTAINER}" curl -s -o /dev/null -w '%{http_code}' --max-time 30 -X POST "${URL}/api/saved_objects/index-pattern/${INDEX}" \
		-H 'osd-xsrf: true' -H 'Content-Type: application/json' \
		-d "{\"attributes\":{\"title\":\"${INDEX}\",\"timeFieldName\":\"@timestamp\"}}")
	case "${STATUS}" in
		200) echo "OK" ;;
		409) echo "already exists" ;;
		*) echo "skipped, HTTP ${STATUS:-none}; create it in Dashboards Management" ;;
	esac
}

# Meetings (meet.yml) and the team chat (chat.yml): optional services under /meet/ and /chat/ of every portal host.
# Without --installmeet / --installchat an update keeps the choice; a new installation has both in standalone and neither in the other modes.
uuid_lower () {
	if [ -r /proc/sys/kernel/random/uuid ]; then
		cat /proc/sys/kernel/random/uuid
	else
		uuidgen | tr '[:upper:]' '[:lower:]'
	fi
}

# Kept between runs: the databases took the passwords when first created, and the deployment id ties the portals to their data
MEET_CHAT_PARAMS=(DOCSPACE_DEPLOYMENT_ID POSTGRES_HOST POSTGRES_PORT POSTGRES_USER POSTGRES_PASSWORD
	MEET_GATE_DATABASE MEET_GATE_ROLE_PREFIX CHAT_DATABASE CHAT_ROLE_PREFIX MEET_PUBLIC_URL MEET_PORTAL_SCHEME MEET_PORT MEET_PUBLIC_IP
	MEET_RECORDING MEET_RECORDER_PASSWORD
	MEET_TRANSCRIPTS MEET_TRANSCRIBER_TOKEN MEET_TRANSCRIBER_REMOTE MEET_TRANSCRIPTS_CONCURRENT MEET_TRANSCRIPTS_PORTAL_QUEUE
	MEET_TRANSCRIPTS_MAX_MB MEET_TRANSCRIPTS_DISK_MB MEET_TRANSCRIBER_MAX_MINUTES MEET_TRANSCRIBER_LANGUAGE MEET_TRANSCRIBER_CPUS MEET_TRANSCRIBER_MEMORY MEET_TRANSCRIBER_MODELS_URL
	MEET_GATE_APP_PASSWORD MEET_GATE_ADMIN_PASSWORD CHAT_APP_DATABASE_PASSWORD CHAT_ADMIN_DATABASE_PASSWORD CHAT_ADMIN_TOKEN)

# <meet|chat>: a container of its own, or MEET_ENABLED/CHAT_ENABLED of the standalone container.
# .env keeps the two in every mode and answers when the containers are missing: a repeated run after a failed update or switch must not turn them off.
is_meet_chat_installed () {
	[ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-$1$" 2>/dev/null)" ] || \
		[ "$(get_env_parameter "${1^^}_ENABLED" "${PACKAGE_SYSNAME}-${PRODUCT}")" = "true" ]
}

# <MEET|CHAT>: INSTALL_* where no flag sets it, and *_ENABLED for .env: true, "" for off, nothing while it is not decided.
# Standalone has both inside its container and turns them on unless they are off; the other modes only keep what is installed.
set_meet_chat_choice () {
	local INSTALL="INSTALL_$1" ENABLED="$1_ENABLED" SAVED=""
	if grep -qs "^[[:space:]]*${ENABLED}=" "${BASE_DIR}/.env"; then
		[ "$(get_env_parameter "${ENABLED}")" = "true" ] && SAVED="true" || SAVED='""'
	fi
	[ "${!INSTALL}" != "false" ] || SAVED='""'
	if [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
		# No image of their own to pull there
		[ "${!INSTALL}" != "pull" ] || printf -v "${INSTALL}" '%s' ""
		# Not decided until the image is there, see decide_standalone_meet_chat
		if [ -z "${!INSTALL}${SAVED}" ] && ! is_meet_chat_installed "${1,,}"; then
			printf -v "${INSTALL}" "true"
			printf -v "${ENABLED}" '%s' ""
			return 0
		fi
	fi
	[ -n "${!INSTALL}" ] || printf -v "${INSTALL}" "$(is_meet_chat_installed "${1,,}" && echo true || echo false)"
	[ "${!INSTALL}" != "true" ] || SAVED="true"
	printf -v "${ENABLED}" '%s' "${SAVED}"
}

set_meet_chat_params () {
	local NAME
	INSTALL_MEET_GIVEN="${INSTALL_MEET}" INSTALL_CHAT_GIVEN="${INSTALL_CHAT}"
	set_meet_chat_choice MEET
	set_meet_chat_choice CHAT

	# An address given for this run wins over the portal's domain, the saved one is only a fallback
	MEET_PUBLIC_URL_GIVEN="${MEET_PUBLIC_URL}"
	# The container's password is the one its data took; a server of your own has its password in .env
	POSTGRES_HOST=${POSTGRES_HOST:-$(get_env_parameter "POSTGRES_HOST")}
	[ -n "${POSTGRES_HOST}" ] || POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-$(get_env_parameter "POSTGRES_PASSWORD" "${PACKAGE_SYSNAME}-postgres")}
	for NAME in "${MEET_CHAT_PARAMS[@]}"; do
		[ -n "${!NAME}" ] || printf -v "${NAME}" '%s' "$(get_env_parameter "${NAME}")"
	done

	# Transcripts are on unless they were switched off: then there is a token and MEET_TRANSCRIPTS is empty
	[ -n "${MEET_TRANSCRIPTS}" ] || [ -n "${MEET_TRANSCRIBER_TOKEN}" ] || MEET_TRANSCRIPTS="true"
	[ "${MEET_TRANSCRIPTS}" = "true" ] || MEET_TRANSCRIPTS=""

	if [ "${INSTALL_MEET}" = "true" ] || [ "${INSTALL_CHAT}" = "true" ]; then
		DOCSPACE_DEPLOYMENT_ID=${DOCSPACE_DEPLOYMENT_ID:-$(uuid_lower)}
		# The password of a server of your own is not ours to make up
		[ -n "${POSTGRES_HOST}" ] || POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-$(get_random_str 20)}
	fi
	if [ "${INSTALL_MEET}" = "true" ]; then
		MEET_PORT=${MEET_PORT:-10000}
		MEET_GATE_APP_PASSWORD=${MEET_GATE_APP_PASSWORD:-$(get_random_str 20)}
		MEET_GATE_ADMIN_PASSWORD=${MEET_GATE_ADMIN_PASSWORD:-$(get_random_str 20)}
		# Empty for none in .env
		[ "${MEET_RECORDING}" = "true" ] || MEET_RECORDING=""
		[ -z "${MEET_RECORDING}" ] || MEET_RECORDER_PASSWORD=${MEET_RECORDER_PASSWORD:-$(get_random_str 20)}
		MEET_TRANSCRIBER_TOKEN=${MEET_TRANSCRIBER_TOKEN:-$(get_random_str 40)}
	fi
	if [ "${INSTALL_CHAT}" = "true" ]; then
		CHAT_APP_DATABASE_PASSWORD=${CHAT_APP_DATABASE_PASSWORD:-$(get_random_str 20)}
		CHAT_ADMIN_DATABASE_PASSWORD=${CHAT_ADMIN_DATABASE_PASSWORD:-$(get_random_str 20)}
		CHAT_ADMIN_TOKEN=${CHAT_ADMIN_TOKEN:-$(get_random_str 40)}
	fi
}

# Turns meetings and chat on inside the standalone container; the other modes only read it back, see set_meet_chat_choice
save_enabled_meet_chat () {
	local NAME
	for NAME in MEET_ENABLED CHAT_ENABLED; do
		# An empty value means off, so what is not decided is commented out. The line keeps its place, MEET_HOST_PORT below reads it
		if [ -n "${!NAME}" ]; then
			sed -i "s/^\(\s*\)#${NAME}=/\1${NAME}=/" "${BASE_DIR}/.env"
			reconfigure "${NAME}" "${!NAME}"
		else
			sed -i "s/^\(\s*\)${NAME}=/\1#${NAME}=/" "${BASE_DIR}/.env"
		fi
	done
}

# Writes the kept settings to the staged .env in every mode, also when this run does not touch meetings and chat
save_meet_chat_params () {
	local NAME PORT_SUFFIX=""
	save_enabled_meet_chat
	# Empty until meetings or chat are installed for the first time
	[ -n "${DOCSPACE_DEPLOYMENT_ID}" ] || return 0
	if [ "${INSTALL_MEET}" = "true" ]; then
		[ "${EXTERNAL_PORT_HTTPS:-443}" = "443" ] || PORT_SUFFIX=":${EXTERNAL_PORT_HTTPS}"
		# The meeting server's own address is the portal's: its meetings are served under /meet/ of the portal's host.
		# The first domain of a wildcard certificate can be the wildcard itself.
		[ -n "${MEET_PUBLIC_URL_GIVEN}" ] || [ -z "${APP_DOMAIN_PORTAL}" ] || MEET_PUBLIC_URL="https://${APP_DOMAIN_PORTAL#\*.}${PORT_SUFFIX}"
		MEET_PUBLIC_URL="${MEET_PUBLIC_URL:-https://localhost}"
	fi
	for NAME in "${MEET_CHAT_PARAMS[@]}"; do
		reconfigure "${NAME}" "${!NAME}"
	done
	# Standalone has these files inside its image
	[ "${DEPLOYMENT_MODE}" = "standalone" ] || reconfigure MEET_CONFIG_SUM "$(cat "${BASE_DIR}"/config/meet/*.* | cksum | tr -d '[:space:]')"
	# reconfigure leaves the default of .env (true) where there is no value
	[ -n "${MEET_TRANSCRIPTS}" ] || sed -i "s~^\(\s*MEET_TRANSCRIPTS=\).*~\1~" "${BASE_DIR}/.env"
}

# The routes of the services the router includes (config/nginx/services/, mounted by apps.yml and apps-stack.yml):
# those of an installed service, also one this run leaves as it is
prepare_meet_chat_routes () {
	local SERVICE ROUTES_DIR="${BASE_DIR}/config/nginx/services"
	mkdir -p "${ROUTES_DIR}" || return 1
	rm -f "${ROUTES_DIR}"/*-meet.* "${ROUTES_DIR}"/*-chat.*
	for SERVICE in meet chat; do
		if [ "$([ "${SERVICE}" = meet ] && echo "${INSTALL_MEET}" || echo "${INSTALL_CHAT}")" = "true" ] || \
			[ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-${SERVICE}$" 2>/dev/null)" ]; then
			cp -f "${BASE_DIR}/config/${SERVICE}/router/"* "${ROUTES_DIR}/" || return 1
		fi
	done
	chmod 644 "${ROUTES_DIR}"/* 2>/dev/null || true
}

# The chat runs as nonroot (65532) and cannot write to a directory that Docker creates for root
prepare_chat_files_dir () {
	[ -n "${VOLUMES_DIR}" ] || return 0
	mkdir -p "${VOLUMES_DIR}/chat_files" || return 1
	if is_macos; then
		chown_from_container "${VOLUMES_DIR}/chat_files" "65532:65532"
	else
		chown -R 65532:65532 "${VOLUMES_DIR}/chat_files"
	fi
}

# Recordings get each participant's own sound, for transcripts with names, whichever machine makes these
tracks_are_kept () {
	[ "${MEET_RECORDING}" = "true" ] && [ "${MEET_TRANSCRIPTS}" = "true" ]
}

install_meet_chat () {
	if [ -z "${POSTGRES_HOST}" ] && { [ "${INSTALL_MEET}" = "pull" ] || [ "${INSTALL_CHAT}" = "pull" ]; }; then
		${DOCKER_COMPOSE} -f "${BASE_DIR}/postgres.yml" pull
	fi
	if [ "${INSTALL_MEET}" = "pull" ]; then
		${DOCKER_COMPOSE} -f "${BASE_DIR}/meet.yml" pull
		[ "${MEET_RECORDING}" != "true" ] || ${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-recorder.yml" pull
		! tracks_are_kept || ${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-tracks.yml" pull
	fi
	if [ "${INSTALL_CHAT}" = "pull" ]; then
		${DOCKER_COMPOSE} -f "${BASE_DIR}/chat.yml" pull
	fi
	[ "${INSTALL_MEET}" = "true" ] || [ "${INSTALL_CHAT}" = "true" ] || return 0

	# --wait: both services migrate their databases as soon as they start
	if [ -z "${POSTGRES_HOST}" ]; then
		${DOCKER_COMPOSE} -f "${BASE_DIR}/postgres.yml" up -d --wait || return 1
	fi

	if [ "${INSTALL_CHAT}" = "true" ]; then
		prepare_chat_files_dir || return 1
		${DOCKER_COMPOSE} -f "${BASE_DIR}/chat.yml" up -d || return 1
	fi

	if [ "${INSTALL_MEET}" = "true" ]; then
		# The invitations to a room's meeting go through the chat's bot, when there is a chat
		if [ "${INSTALL_CHAT}" = "true" ] || [ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-chat$")" ]; then
			reconfigure MEET_GATE_CHAT_ADMIN_URL "http://chat-server:8081"
		fi
		# The keys service runs once per start: a new chat token reaches the gate's volume
		${DOCKER_COMPOSE} -f "${BASE_DIR}/meet.yml" up -d --force-recreate onlyoffice-meet-keys || return 1
		${DOCKER_COMPOSE} -f "${BASE_DIR}/meet.yml" up -d || return 1
		if [ "${MEET_RECORDING}" = "true" ]; then
			${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-recorder.yml" up -d || return 1
		elif [ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-meet-recorder$")" ]; then
			# The volume stays: the gate still saves the recordings made before
			${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-recorder.yml" down
		fi
		if tracks_are_kept; then
			${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-tracks.yml" up -d || return 1
		elif [ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-meet-tracks$")" ]; then
			${DOCKER_COMPOSE} -f "${BASE_DIR}/meet-tracks.yml" down
		fi
	fi

	print_meet_chat_notes
}

# An image older than this installer (--appsversion) has neither meetings nor chat: .env keeps what was chosen, and the default stays undecided
decide_standalone_meet_chat () {
	local FOUND
	[[ "${INSTALL_PRODUCT} ${INSTALL_MEET} ${INSTALL_CHAT}" = true*true* ]] || return 0
	FOUND="$(docker run --rm --user 0 --entrypoint sh "$(get_app_image)" -c '[ ! -d /app/onlyoffice/template/meet ] || echo both')" || exit 1
	if [ "${FOUND}" != "both" ]; then
		echo "Note: this version of ${PRODUCT_NAME} has no meetings and chat."
		INSTALL_MEET="false" INSTALL_CHAT="false"
		# Nothing listens on the media port; the next run takes the line from the new .env again
		sed -i 's~^\(\s*MEET_HOST_PORT=\).*~\1~' "${BASE_DIR}/.env"
		return 0
	fi
	[ "${INSTALL_MEET}" != "true" ] || MEET_ENABLED="true"
	[ "${INSTALL_CHAT}" != "true" ] || CHAT_ENABLED="true"
	save_enabled_meet_chat
}

# The portal starts without a meetings or chat program that fails, so the installer asks each of them itself
check_standalone_meet_chat () {
	local CHECK CHECKS=() DEADLINE=$((SECONDS + 90)) ASK="curl -fs -o /dev/null --max-time 5 http://127.0.0.1"
	[ "${INSTALL_CHAT}" != "true" ] || CHECKS+=("${ASK}:5180/readyz")
	# meet-focus has no address to ask, so supervisor tells whether it runs
	[ "${INSTALL_MEET}" != "true" ] || CHECKS+=("${ASK}:5184/healthz" "${ASK}:5280/health" "${ASK}:5185/about/health" "supervisorctl status meet-focus | grep -q ' RUNNING '")
	for CHECK in "${CHECKS[@]}"; do
		until docker exec "${CONTAINER_NAME}" sh -c "${CHECK}"; do
			if [ "${SECONDS}" -ge "${DEADLINE}" ]; then
				echo "Error: meetings or chat did not start; check 'docker exec ${CONTAINER_NAME} supervisorctl status' and the logs in /var/log/supervisor of the container." >&2
				START_FAILED="true"
				return 0
			fi
			sleep 3
		done
	done
}

print_meet_chat_notes () {
	if [ "${INSTALL_MEET}" = "true" ]; then
		if [[ ! "${MEET_PUBLIC_URL}" =~ ^https:// ]] || [[ "${MEET_PUBLIC_URL}" = "https://localhost" ]]; then
			echo "Note: meetings need the portal on HTTPS (camera and microphone); set it up with ${BASE_DIR}/config/${PRODUCT}-ssl-setup and run the update."
		fi
		echo "Note: open UDP port ${MEET_PORT} in the firewall for the meetings' media."
		[ "${DEPLOYMENT_MODE}" != "standalone" ] || [ "${MEET_RECORDING}" != "true" ] || echo "Note: recording on the server and transcripts are not available in --deployment-mode standalone."
	fi
	if [ "${INSTALL_MEET}" = "true" ] || [ "${INSTALL_CHAT}" = "true" ]; then
		echo "Turn on the plugins \"Meet\" and \"Chat\" in the portal: Developer Tools > Plugin SDK."
	fi
}

# replace_files makes config/ anew, and a router this run did not recreate (the same version) still has the deleted
# folder of the routes mounted: a reload would drop /meet/ and /chat/, only a restart mounts the new folder.
refresh_router_routes () {
	local ROUTER="${PACKAGE_SYSNAME}-router" ROUTES_DIR="${BASE_DIR}/config/nginx/services" MOUNTED WANTED
	[ -n "$(docker ps -q -f "name=^${ROUTER}$")" ] || return 0
	if ! ls "${ROUTES_DIR}"/server-*.conf >/dev/null 2>&1; then
		# Neither is installed: only the routes of a service removed since the last run are to be dropped
		docker exec "${ROUTER}" nginx -s reload >/dev/null 2>&1
		return 0
	fi
	WANTED=$(cat "${ROUTES_DIR}"/server-*.conf | cksum)
	MOUNTED=$(docker exec "${ROUTER}" sh -c 'cat /etc/nginx/includes/services/server-*.conf 2>/dev/null' | cksum)
	if [ "${MOUNTED}" != "${WANTED}" ]; then
		docker restart "${ROUTER}" >/dev/null
	else
		docker exec "${ROUTER}" sh -c 'nginx -t -q && nginx -s reload' >/dev/null 2>&1
	fi || warn "the router did not take the routes of meetings and chat; restart ${ROUTER}."
}

# Waits for the container that runs ASC.Migration.Runner (healthy for standalone/stack, exit code 0 for migration-runner): a restart mid-migration breaks the schema for good.
wait_for_migration () {
	local CONTAINER="$1" STATE RESULT RUNNER_SEEN="" DEADLINE=$((SECONDS + 1800))
	echo -n "Waiting for database migration to complete..."
	while [ "${SECONDS}" -lt "${DEADLINE}" ]; do
		STATE=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "${CONTAINER}" 2>/dev/null) || break
		if [ "${STATE%% *}" = "running" ] && docker top "${CONTAINER}" 2>/dev/null | grep -qF "ASC.Migration.Runner"; then
			RUNNER_SEEN=${SECONDS}
		# The services start only after the migration, so a health check that turned unhealthy during a long one gets five minutes to recover
		elif [ "${STATE}" != "running starting" ] && { [ "${STATE}" != "running unhealthy" ] || [ -z "${RUNNER_SEEN}" ] || [ $((SECONDS - RUNNER_SEEN)) -ge 300 ]; }; then
			break
		fi
		sleep 5
	done
	RESULT=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}} {{.State.ExitCode}}{{end}}' "${CONTAINER}" 2>/dev/null)
	case "${RESULT}" in
		"healthy" | "exited 0") echo "OK" ;;
		*) echo "FAILED"; warn "${CONTAINER} is ${RESULT:-missing}; check 'docker logs ${CONTAINER}'." ;;
	esac
}

# Deletes the given event bus queues of the bundled RabbitMQ and names the messages they still held; an external RabbitMQ is left to its administrator.
# The event bus declares its queues durable and never removes them, so a queue no service reads keeps every event routed to it.
delete_event_bus_queues () {
	local RABBIT_CONTAINER="${PACKAGE_SYSNAME}-rabbitmq" VHOST QUEUES QUEUE MESSAGES
	[ -z "${RABBIT_HOST}" ] && [ -n "$(docker ps -q -f "name=^${RABBIT_CONTAINER}$")" ] || return 0
	VHOST=$(get_env_parameter "RABBIT_VIRTUAL_HOST")
	VHOST="${VHOST:-/}"
	QUEUES=$(docker exec "${RABBIT_CONTAINER}" rabbitmqctl list_queues -p "${VHOST}" --quiet --no-table-headers name messages 2>/dev/null) || {
		warn "could not list the RabbitMQ queues; delete $* by hand if they exist."
		return 0
	}
	for QUEUE in "$@"; do
		MESSAGES=$(awk -v queue="${QUEUE}" '$1 == queue { print $2 }' <<< "${QUEUES}")
		[ -n "${MESSAGES}" ] || continue
		if [ "${MESSAGES}" != "0" ]; then
			warn "deleting the RabbitMQ queue ${QUEUE} with ${MESSAGES} unprocessed message(s)."
		fi
		docker exec "${RABBIT_CONTAINER}" rabbitmqctl delete_queue -p "${VHOST}" "${QUEUE}" >/dev/null 2>&1 || \
			warn "could not delete the RabbitMQ queue ${QUEUE}."
	done
}

# The services that had containers of their own before 4.1 and now run in the hosts of apps.yml; no compose file names these containers any more
remove_retired_containers () {
	local SERVICE CONTAINERS=()
	for SERVICE in studio people-server notify studio-notify telegram clear-events backup ai ai-worker healthchecks; do
		CONTAINERS+=($(docker ps -aq --filter "name=^${PACKAGE_SYSNAME}-${SERVICE}$"))
	done
	[ "${#CONTAINERS[@]}" -gt 0 ] || return 0
	docker stop "${CONTAINERS[@]}"
	docker rm -f "${CONTAINERS[@]}"
}

# Ends the services of microservices before 4.1. Before MySQL and RabbitMQ are touched: a changed rabbitmq.yml recreates its container, which
# may come up without the queues. By the containers and not by the tag, which stays the same in an update of "latest".
retire_previous_services () {
	[ "${UPDATE}" = "true" ] && [ "${INSTALL_PRODUCT}" = "true" ] || return 0
	[ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-notify$")" ] || return 0
	drain_event_bus_queues
	remove_retired_containers
	# These names stay in apps.yml, so "up" replaces the containers; until then they must not publish events nobody handles
	docker ps -q -f "name=^${PACKAGE_SYSNAME}-(api|files|files-worker|backup-worker)$" | xargs -r docker stop
}

# Lets the running services handle the events they already have, because their queues are deleted once the new hosts are up.
# The outer proxy stops first, so that the users add no new ones; the services and Docs still reach each other through the router. What is left after two minutes is named by delete_event_bus_queues.
drain_event_bus_queues () {
	local RABBIT_CONTAINER="${PACKAGE_SYSNAME}-rabbitmq" VHOST QUEUES PENDING="" EMPTY=0 DEADLINE=$((SECONDS + 120))
	[ -z "${RABBIT_HOST}" ] && [ -n "$(docker ps -q -f "name=^${RABBIT_CONTAINER}$")" ] || return 0
	VHOST=$(get_env_parameter "RABBIT_VIRTUAL_HOST")
	docker ps -q --filter "name=^${PACKAGE_SYSNAME}-proxy$" | xargs -r docker stop >/dev/null
	echo -n "Waiting for the services to handle their events..."
	while [ "${SECONDS}" -lt "${DEADLINE}" ]; do
		if QUEUES=$(docker exec "${RABBIT_CONTAINER}" rabbitmqctl list_queues -p "${VHOST:-/}" --quiet --no-table-headers name messages consumers 2>/dev/null); then
			# A queue without a consumer never gets empty; the messages include the ones being handled
			PENDING=$(awk '$1 ~ /^asc_event_bus_.*_queue$/ && $3 > 0 { sum += $2 } END { print sum + 0 }' <<< "${QUEUES}")
			# Twice in a row: handling an event may publish another one
			if [ "${PENDING}" = "0" ]; then EMPTY=$((EMPTY + 1)); else EMPTY=0; fi
			[ "${EMPTY}" -lt 2 ] || { echo "OK"; return 0; }
		fi
		sleep 2
	done
	echo "FAILED"
	warn "the services did not handle all their events in time (${PENDING:-unknown} left), the update continues."
}

# The stack runs every .NET service in one ASC.Monolith process, which reads all events from asc_event_bus_default_queue; the queues of
# the hosts of microservices (one per role) and of the per-service workers before 4.1 would stay bound to the exchange with no consumer.
# Only once ASC.Monolith runs: deleting a queue cancels the consumers of an older image that still reads it.
remove_per_service_event_bus_queues () {
	local SERVICE QUEUES=()
	docker top "${CONTAINER_NAME}" 2>/dev/null | grep -qF "ASC.Monolith.dll" || return 0
	for SERVICE in api files socket identity worker files_worker backup_worker ai_service backup files_service notify studio_notify telegram webstudio; do
		QUEUES+=("asc_event_bus_${SERVICE}_queue" "asc_event_bus_${SERVICE}_queue_dlx")
	done
	delete_event_bus_queues "${QUEUES[@]}"
}

# The queues of the services before 4.1, which the hosts of microservices do not read: each has a queue named after its role.
# Not while an old container is left, as after a run that updated nothing: deleting a queue cancels its consumer.
remove_retired_event_bus_queues () {
	local SERVICE QUEUES=()
	[ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-worker$")" ] && [ -z "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-notify$")" ] || return 0
	for SERVICE in ai_service backup files_service notify studio_notify telegram webstudio; do
		QUEUES+=("asc_event_bus_${SERVICE}_queue" "asc_event_bus_${SERVICE}_queue_dlx")
	done
	if [ -n "${RABBIT_HOST}" ]; then
		[ "${UPDATE}" != "true" ] || echo "Note: after an update from a version before 4.1 delete these queues of the external RabbitMQ, nothing reads them: ${QUEUES[*]}"
		return 0
	fi
	delete_event_bus_queues "${QUEUES[@]}"
}

# The image tag of a container (after the last colon, as a registry may have a port), empty without a container or a tag
get_container_tag () {
	docker inspect --type container --format '{{.Config.Image}}' "$1" 2>/dev/null | sed -n 's/.*:\([^:/]*\)$/\1/p'
}

# The image ID of the MCP container, empty without a container
get_mcp_image_id () {
	docker inspect --type container --format '{{.Image}}' "${PACKAGE_SYSNAME}-mcp" 2>/dev/null
}

# The MCP image keeps the tag "latest", so the clean-up by the old Apps tag misses it: it goes by its ID once the container runs a newer one
remove_previous_mcp_image () {
	local CURRENT_MCP_IMAGE
	CURRENT_MCP_IMAGE=$(get_mcp_image_id)
	[ -n "${PREVIOUS_MCP_IMAGE}" ] && [ -n "${CURRENT_MCP_IMAGE}" ] && [ "${PREVIOUS_MCP_IMAGE}" != "${CURRENT_MCP_IMAGE}" ] || return 0
	# Without -f Docker keeps an image that another container uses
	docker rmi "${PREVIOUS_MCP_IMAGE}" >/dev/null 2>&1 || true
}

install_product () {
	if [ "$INSTALL_PRODUCT" == "true" ]; then
		if [ "${UPDATE}" = "true" ]; then
			ACTUAL_CONTAINER="${CONTAINER_NAME}"
			if [ "${DEPLOYMENT_MODE}" = "stack" ] && \
				[ -z "$(docker ps -a -q -f "name=^${CONTAINER_NAME}$")" ] && \
				[ -n "$(docker ps -a -q -f "name=^${PACKAGE_SYSNAME}-api$")" ]; then
				ACTUAL_CONTAINER="${PACKAGE_SYSNAME}-api"
			fi
			LOCAL_CONTAINER_TAG="$(get_container_tag "${ACTUAL_CONTAINER}")"
			echo "Updating images from tag ${LOCAL_CONTAINER_TAG} to ${DOCKER_TAG}..."

			if [ "$LOCAL_CONTAINER_TAG" != "$DOCKER_TAG" ]; then
				# (DS v3.7.0) Remove legacy service containers after renaming
				# (DS v4.1.0) socket: Socket.IO moved into ASC.Web.Studio; java-services: Identity of the stack moved into ASC.Monolith;
				# identity-authorization: identity-api serves its endpoints too, and the old container would keep port 8080
				remove_retired_containers
				for _svc in "files-services" "backup-background-tasks" "ai-service" "socket" "java-services" "identity-authorization"; do
					docker ps -aq --filter "name=^${PACKAGE_SYSNAME}-${_svc}$" | xargs -r docker rm -f
				done

				if [ "${DEPLOYMENT_MODE}" = "stack" ]; then
					${DOCKER_COMPOSE} -f ${BASE_DIR}/apps-stack.yml -f ${BASE_DIR}/proxy.yml down
					if [ "${ACTUAL_CONTAINER}" = "${PACKAGE_SYSNAME}-api" ]; then
						docker ps -a --no-trunc --format '{{.ID}} {{.Image}}' | grep -E "[ /]${PACKAGE_SYSNAME}/[^/]+:${LOCAL_CONTAINER_TAG}$" | awk -v original="${DS_ORIGINAL_ID}" '$1 != original {print $1}' | xargs -r docker rm -f
					fi
				else
					compose_with_document_server_mounts "${COMPOSE_FILES[@]}" down
				fi
				docker images --format "{{.Repository}}:{{.Tag}}" | grep -E "(^|/)${PACKAGE_SYSNAME}/[^/]+:${LOCAL_CONTAINER_TAG}$" | xargs -r docker rmi
			fi
		fi

		reconfigure APP_URL_PORTAL "${APP_URL_PORTAL:-"http://${PACKAGE_SYSNAME}-router:8092"}"

		if [[ -z ${MYSQL_HOST} ]] && [ "$INSTALL_MYSQL_SERVER" == "true" ] && [[ -n $(docker ps -q --filter "name=${PACKAGE_SYSNAME}-mysql-server") ]]; then
			wait_mysql_healthy
		fi

		chown_app_volumes || exit 1

		# The MCP image always has the tag "latest", and "up" does not download a tag that is already on the host
		[ "${OFFLINE_INSTALLATION}" != "false" ] || compose_with_document_server_mounts "${COMPOSE_FILES[@]}" pull "${PACKAGE_SYSNAME}-mcp" || \
			warn "could not download the current MCP image, an older one is used if this host has it."

		if [ "${DEPLOYMENT_MODE}" = "stack" ]; then
			${DOCKER_COMPOSE} -f "${BASE_DIR}/apps-stack.yml" up -d || START_FAILED="true"
			${DOCKER_COMPOSE} -f "${BASE_DIR}/proxy.yml" up -d || START_FAILED="true"
			wait_for_migration "${CONTAINER_NAME}"
			remove_per_service_event_bus_queues
		else
			# A failure is reported by the start of COMPOSE_FILES below, which hold the same file
			${DOCKER_COMPOSE} -f "${BASE_DIR}/migration-runner.yml" up -d

			if [[ -n $(docker ps -aq --filter "name=^${PACKAGE_SYSNAME}-migration-runner$") ]]; then
				wait_for_migration "${PACKAGE_SYSNAME}-migration-runner"
			fi

			compose_with_document_server_mounts "${COMPOSE_FILES[@]}" up -d || START_FAILED="true"
			remove_retired_event_bus_queues
		fi
		remove_previous_mcp_image

		chown_app_volumes || exit 1

		if [[ -n "${PREVIOUS_ELK_VERSION}" && "$(get_env_parameter "ELK_VERSION")" != "${PREVIOUS_ELK_VERSION}" ]]; then
			docker ps -q -f name=${PACKAGE_SYSNAME}-elasticsearch | xargs -r docker stop
			MYSQL_CLIENT_IMAGE="$(get_env_parameter "REGISTRY")$(get_env_parameter "MYSQL_IMAGE" | sed "s/\${MYSQL_VERSION}/$(get_env_parameter "MYSQL_VERSION")/")"
			MYSQL_CONTAINER_NAME=$(get_env_parameter "MYSQL_CONTAINER_NAME" | sed "s/\${CONTAINER_PREFIX}/${PACKAGE_SYSNAME}-/g")
			# The docker client copies MYSQL_PWD from its own environment, so the password stays off the command line
			MYSQL_PWD="${MYSQL_PASSWORD}" docker run --rm --network="$(get_env_parameter "NETWORK_NAME")" -e MYSQL_PWD "${MYSQL_CLIENT_IMAGE}" mysql -h "${MYSQL_HOST:-${MYSQL_CONTAINER_NAME}}" -P "${MYSQL_PORT:-3306}" -u "${MYSQL_USER}" "${MYSQL_DATABASE}" -e "TRUNCATE webstudio_index;"
		fi

		if [ ! -z "${CERTIFICATE_PATH}" ] && [[ ! -z "${APP_DOMAIN_PORTAL}" ]]; then
		    env ${DHPARAM_PATH:+DHPARAM_PATH="$DHPARAM_PATH"} \
			bash $BASE_DIR/config/${PRODUCT}-ssl-setup -f "${APP_DOMAIN_PORTAL}" "${CERTIFICATE_PATH}" "${CERTIFICATE_KEY_PATH}"
		    finish_https_takeover $?
		elif [ ! -z "${LETS_ENCRYPT_DOMAIN}" ] && [ ! -z "${LETS_ENCRYPT_MAIL}" ]; then
		    env ${DHPARAM_PATH:+DHPARAM_PATH="$DHPARAM_PATH"} \
			bash $BASE_DIR/config/${PRODUCT}-ssl-setup "${LETS_ENCRYPT_MAIL}" "${LETS_ENCRYPT_DOMAIN}"
		    finish_https_takeover $?
		elif [[ -n "${CERTIFICATE_KEY_PATH}${CERTIFICATE_PATH}${LETS_ENCRYPT_DOMAIN}${LETS_ENCRYPT_MAIL}" ]]; then
			echo -e "\e[31mERROR:\e[0m Missing required parameters for SSL setup"
			echo "Run 'bash $BASE_DIR/config/${PRODUCT}-ssl-setup --help' for usage information."
		fi

		# Fix for bug 70537 to ensure proper migration to version 3.0.0
		if [ "${UPDATE}" = "true" ] && [ -f "/etc/cron.weekly/${PRODUCT}-letsencrypt" ]; then
			bash $BASE_DIR/config/${PRODUCT}-ssl-setup -r
		fi
	elif [ "$INSTALL_PRODUCT" == "pull" ]; then
		compose_with_document_server_mounts "${COMPOSE_FILES[@]}" pull
	fi
}

backup_before_update () {
	[ "${UPDATE}" = "true" ] && [ -f "${BASE_DIR}/.env" ] || return 0

	local BACKUP_ROOT="${BASE_DIR%/}.backup"
	local BACKUP_DIR="${BACKUP_ROOT}/$(date +%Y%m%d-%H%M%S)"
	local MYSQL_CONTAINER
	MYSQL_CONTAINER=$(get_env_parameter "MYSQL_CONTAINER_NAME" | sed "s/\${CONTAINER_PREFIX}/${PACKAGE_SYSNAME}-/g")
	MYSQL_CONTAINER="${MYSQL_CONTAINER:-${PACKAGE_SYSNAME}-mysql-server}"

	# The refresh in replace_files removes the old .env and compose files, so keep a private copy outside of the installer directory
	echo -n "Saving the current configuration to ${BACKUP_DIR}..."
	if ( umask 077; mkdir -p "${BACKUP_DIR}" \
		&& find "${BASE_DIR}" -maxdepth 1 -type f -exec cp -p {} "${BACKUP_DIR}/" \; \
		&& { [ ! -d "${BASE_DIR}/config" ] || cp -a "${BASE_DIR}/config" "${BACKUP_DIR}/"; } ); then
		echo "OK"
		# Keep the three newest copies
		ls -1dt "${BACKUP_ROOT}"/*/ 2>/dev/null | tail -n +4 | xargs -r rm -rf
	else
		echo "FAILED"
		# A partial copy is removed so it never counts as one of the kept backups
		rm -rf "${BACKUP_DIR}"
		warn "the backup was not created, the update continues."
		return 0
	fi

	[ "${BACKUP_BEFORE_UPDATE}" = "true" ] || return 0

	if [ -n "$(docker ps -q --filter "name=${MYSQL_CONTAINER}")" ]; then
		# shellcheck disable=SC2016 # the variables expand inside the container
		dump_databases "${PRODUCT_NAME} database" "${MYSQL_CONTAINER}" "${BACKUP_DIR}/mysql.sql.gz" \
			'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot --single-transaction --routines --triggers --no-tablespaces --databases "$MYSQL_DATABASE"'
	else
		warn "the bundled MySQL container is not running, the database backup is skipped."
	fi

	# Only there when meetings or chat are installed
	if [ -n "$(docker ps -q --filter "name=^${PACKAGE_SYSNAME}-postgres$")" ]; then
		dump_databases "meetings and chat databases" "${PACKAGE_SYSNAME}-postgres" "${BACKUP_DIR}/postgres.sql.gz" \
			"pg_dumpall -U postgres --clean --if-exists"
	elif [ -n "$(docker ps -aq --filter "name=^${PACKAGE_SYSNAME}-postgres$")" ]; then
		warn "the bundled Postgres container is not running, the backup of meetings and chat is skipped."
	fi
}

# Dumps the databases of a bundled container to a file; a failure only warns, because the update continues without it
dump_databases () {
	local TITLE="$1" CONTAINER="$2" DUMP_FILE="$3" DUMP_COMMAND="$4"
	echo -n "Dumping the ${TITLE} to ${DUMP_FILE}..."
	if ( umask 077; docker exec "${CONTAINER}" sh -c "${DUMP_COMMAND}" | gzip > "${DUMP_FILE}"; [ "${PIPESTATUS[*]}" = "0 0" ] ); then
		echo "OK"
	else
		echo "FAILED"
		rm -f "${DUMP_FILE}"
		warn "the backup of the ${TITLE} was not created, the update continues."
	fi
}

# Remove the previous app layer while keeping shared dependencies.
teardown_previous_deployment_mode () {
	echo "Switching deployment mode from ${CURRENT_DEPLOYMENT_MODE} to ${DEPLOYMENT_MODE}; removing the previous app layer (MySQL/OpenSearch/Document Server are kept)..."

	# An interrupted switch leaves neither the containers nor the new .env
	[ ! -f "${BASE_DIR}/.env" ] || save_enabled_meet_chat

	local TARGET_DEPLOYMENT_MODE="${DEPLOYMENT_MODE}"
	DEPLOYMENT_MODE="${CURRENT_DEPLOYMENT_MODE}"
	select_deployment_mode

	# (DS v4.0.0) take over an installation made before the rename to ONLYOFFICE Apps
	local INDEX LEGACY_FILE
	for INDEX in "${!COMPOSE_FILES[@]}"; do
		[ "${COMPOSE_FILES[$INDEX]}" = "-f" ] || [ -f "${COMPOSE_FILES[$INDEX]}" ] && continue
		LEGACY_FILE="${BASE_DIR}/$(basename "${COMPOSE_FILES[$INDEX]}" | sed "s/^${PRODUCT}/${LEGACY_PRODUCT}/")"
		[ -f "${LEGACY_FILE}" ] && COMPOSE_FILES[INDEX]="${LEGACY_FILE}"
	done

	if [ "${CURRENT_DEPLOYMENT_MODE}" = "standalone" ]; then
		compose_with_document_server_mounts "${COMPOSE_FILES[@]}" rm -sf "${PACKAGE_SYSNAME}-${PRODUCT}"
	else
		[ "${CURRENT_DEPLOYMENT_MODE}" != "microservices" ] || drain_event_bus_queues
		compose_with_document_server_mounts "${COMPOSE_FILES[@]}" down
		remove_retired_containers
	fi

	# standalone bundles Redis/RabbitMQ/Fluent Bit/Dashboards into the single
	# container; the other modes run them as separate containers via their own
	# compose files, which COMPOSE_FILES above never references, so they'd
	# otherwise keep running as unmanaged leftovers under the project.
	if [ "${TARGET_DEPLOYMENT_MODE}" = "standalone" ] && [ "${CURRENT_DEPLOYMENT_MODE}" != "standalone" ]; then
		[ -f "${BASE_DIR}/redis.yml" ] && ${DOCKER_COMPOSE} -f "${BASE_DIR}/redis.yml" down
		[ -f "${BASE_DIR}/rabbitmq.yml" ] && ${DOCKER_COMPOSE} -f "${BASE_DIR}/rabbitmq.yml" down
		[ -f "${BASE_DIR}/fluent.yml" ] && [ -f "${BASE_DIR}/dashboards.yml" ] && \
			${DOCKER_COMPOSE} -f "${BASE_DIR}/fluent.yml" -f "${BASE_DIR}/dashboards.yml" down
		# The same for meetings and chat; postgres is started again by docker-compose.yml with the same volume
		local OPTIONAL_SERVICE
		for OPTIONAL_SERVICE in meet-recorder meet-tracks meet chat postgres; do
			[ -f "${BASE_DIR}/${OPTIONAL_SERVICE}.yml" ] && ${DOCKER_COMPOSE} -f "${BASE_DIR}/${OPTIONAL_SERVICE}.yml" down
		done
	fi

	# ASC.Monolith bound every event to asc_event_bus_default_queue, which no host of microservices reads. ASC.ApiSystem declares it again
	# without bindings.
	if [ "${CURRENT_DEPLOYMENT_MODE}" = "stack" ] && [ "${TARGET_DEPLOYMENT_MODE}" = "microservices" ]; then
		delete_event_bus_queues asc_event_bus_default_queue asc_event_bus_default_queue_dlx
	fi

	# The target mode writes its own renewal job if needed.
	remove_apps_renewal_job

	DEPLOYMENT_MODE="${TARGET_DEPLOYMENT_MODE}"
	select_deployment_mode
}

# Profiles for bundled services in standalone mode.
standalone_compose_profiles () {
	local PROFILES=()
	[[ -z ${MYSQL_HOST} ]] && [ "$INSTALL_MYSQL_SERVER" != "false" ] && PROFILES+=(mysql)
	[[ -z ${ELK_HOST} ]] && [ "$INSTALL_ELASTICSEARCH" != "false" ] && PROFILES+=(opensearch)
	{ [ "${DOCUMENT_SERVER_ATTACHED}" = "true" ] || { [[ -z ${DOCUMENT_SERVER_HOST} ]] && [ "$INSTALL_DOCUMENT_SERVER" != "false" ]; }; } && PROFILES+=(docs)
	# "pull" by a flag downloads the image also while both are off
	[[ -z ${POSTGRES_HOST} ]] && { [[ "${INSTALL_MEET} ${INSTALL_CHAT}" = *true* ]] || [[ "${INSTALL_PRODUCT} ${INSTALL_MEET_GIVEN} ${INSTALL_CHAT_GIVEN}" = pull*pull* ]]; } && PROFILES+=(postgres)
	(IFS=,; echo "${PROFILES[*]}")
}

install_standalone () {
	local PROFILES
	if [ "$INSTALL_PRODUCT" == "true" ] && [ "${UPDATE}" = "true" ]; then
		LOCAL_CONTAINER_TAG="$(get_container_tag "${CONTAINER_NAME}")"
		echo "Updating images from tag ${LOCAL_CONTAINER_TAG} to ${DOCKER_TAG}..."

		if [ "$LOCAL_CONTAINER_TAG" != "$DOCKER_TAG" ]; then
			compose_with_document_server_mounts "${COMPOSE_FILES[@]}" rm -sf "${PACKAGE_SYSNAME}-${PRODUCT}"
			docker images --format "{{.Repository}}:{{.Tag}}" | grep -E "(^|/)${PACKAGE_SYSNAME}/[^/]+:${LOCAL_CONTAINER_TAG}$" | xargs -r docker rmi
		fi
	fi

	# Downloads the new image, so only after the old one is removed; the profiles depend on it
	decide_standalone_meet_chat
	PROFILES=$(standalone_compose_profiles)
	sed -i "s~^\(\s*COMPOSE_PROFILES=\).*~\1${PROFILES}~" "${BASE_DIR}/.env"

	if [ "$INSTALL_PRODUCT" == "true" ]; then
		# Compose leaves a container alone when its profile is not used any more: meetings and chat were turned off
		[[ "${PROFILES}" = *postgres* ]] || COMPOSE_PROFILES="postgres" compose_with_document_server_mounts "${COMPOSE_FILES[@]}" rm -sf "${PACKAGE_SYSNAME}-postgres"

		reconfigure GIT_BRANCH "${GIT_BRANCH}"
		# A bundled or attached Docs calls back through the internal router; an external one needs a reachable URL.
		[[ -n ${DOCUMENT_SERVER_HOST} && "${DOCUMENT_SERVER_ATTACHED}" != "true" ]] && reconfigure APP_URL_PORTAL "${APP_URL_PORTAL}"

		enable_document_server_env_file "${BASE_DIR}/docker-compose.yml"

		if [ "${DOCUMENT_SERVER_ATTACHED}" = "true" ]; then
			migrate_document_server_data || { echo "Aborting: failed to migrate the existing Document Server's data." >&2; exit 1; }
		fi

		opensearch_set_heap_size "${BASE_DIR}/docker-compose.yml"

		chown_app_volumes || exit 1

		# config/apps-ssl-setup only writes the SSL configuration (--no-start); Compose applies it here so Docs adoption tracking stays intact.
		local SSL_SETUP="${BASE_DIR}/config/${PRODUCT}-ssl-setup" SSL_REQUESTED="false" SSL_STATUS=0 UP_STATUS
		if [ -n "${CERTIFICATE_PATH}" ] && [ -n "${APP_DOMAIN_PORTAL}" ]; then
			SSL_REQUESTED="true"
			bash "${SSL_SETUP}" --no-start -f "${APP_DOMAIN_PORTAL}" "${CERTIFICATE_PATH}" "${CERTIFICATE_KEY_PATH}" || SSL_STATUS=$?
		elif [ -n "${LETS_ENCRYPT_DOMAIN}" ] && [ -n "${LETS_ENCRYPT_MAIL}" ]; then
			SSL_REQUESTED="true"
			# Webroot challenges need openresty up on :80 first.
			compose_with_document_server_mounts "${COMPOSE_FILES[@]}" up -d || exit 1
			bash "${SSL_SETUP}" --no-start "${LETS_ENCRYPT_MAIL}" "${LETS_ENCRYPT_DOMAIN}" || SSL_STATUS=$?
		elif [[ -n "${CERTIFICATE_KEY_PATH}${CERTIFICATE_PATH}${LETS_ENCRYPT_DOMAIN}${LETS_ENCRYPT_MAIL}" ]]; then
			echo -e "\e[31mERROR:\e[0m Missing required parameters for SSL setup"
			exit 1
		fi
		[ "${SSL_STATUS}" -eq 0 ] || warn "failed to set up HTTPS for ${APP_DOMAIN_PORTAL:-${LETS_ENCRYPT_DOMAIN}}; ${PRODUCT_NAME} starts on http://."

		compose_with_document_server_mounts "${COMPOSE_FILES[@]}" up -d
		UP_STATUS=$?
		# The inherited Docs HTTPS is stripped only once the outcome of the Apps start is known.
		[ "${SSL_REQUESTED}" = "false" ] || finish_https_takeover "$(( SSL_STATUS != 0 ? SSL_STATUS : UP_STATUS ))"
		[ "${UP_STATUS}" -eq 0 ] || exit "${UP_STATUS}"

		wait_for_migration "${CONTAINER_NAME}"

		chown_app_volumes || exit 1
		finish_document_server_migration || exit 1
		check_standalone_meet_chat
		print_meet_chat_notes
	elif [ "$INSTALL_PRODUCT" == "pull" ]; then
		compose_with_document_server_mounts "${COMPOSE_FILES[@]}" pull
	fi
}

offline_check_docker_image() {
	[ ! -f "$1" ] && { echo "Error: File '$1' does not exist."; exit 1; }
	${DOCKER_COMPOSE} -f "$1" config | grep -oP 'image:\s*\K\S+' | while IFS= read -r IMAGE_TAG; do
		# inspect takes a name with a digest (name@sha256:...) as well
		docker image inspect "${IMAGE_TAG}" >/dev/null 2>&1 || { echo "Error: The image '${IMAGE_TAG}' is not found in the local Docker registry."; kill -s TERM $$; }
	done
}

# Without --registry an update stays on the registry of the installation; the offline archive has the images under their Docker Hub names
restore_registry_url () {
	local REGISTRY REGISTRY_SCHEME
	REGISTRY="$(get_env_parameter "REGISTRY")"
	[ -z "${REGISTRY_URL}" ] && [ -n "${REGISTRY}" ] && [ "${OFFLINE_INSTALLATION}" = "false" ] || return 0
	REGISTRY_SCHEME="$(get_env_parameter "REGISTRY_SCHEME")"
	REGISTRY_URL="${REGISTRY_SCHEME:-https}://${REGISTRY%/}"
	echo "Using the registry of the installation: ${REGISTRY_URL} (to return to Docker Hub, clear REGISTRY in ${BASE_DIR}/.env)"
}

check_registry_connection() {
	get_tag_from_registry ${IMAGE_NAME}
	[ -z "${TAGS_RESP[*]}" ] && { echo -e "Unable to download tags from ${REGISTRY_URL:-https://hub.docker.com}.\nTry specifying another docker registry URL using -reg"; exit 1; }
}

check_docker_compose() {
	local VERSION
	for DOCKER_COMPOSE in "docker compose" docker-compose; do
		VERSION=$(${DOCKER_COMPOSE} version --short 2>/dev/null) && version_at_least "${VERSION}" 2.18.0 && return 0
	done
	return 1
}

dependency_installation() {
	if is_macos; then
		# tar, curl, crontab ship with macOS; jq and GNU tools come from the Homebrew block at the top
		check_docker_compose || { echo "Docker Compose 2.18.0 or newer is required, please update Docker Desktop"; exit 1; }
		return 0
	fi

	[ "$NON_INTERACTIVE" = "true" ] && export NEEDRESTART_MODE=a

	install_command tar
	install_command curl
	[ "$INSTALL_FLUENT_BIT" = "true" ] && install_command crontab cron cronie
	# Offline the package comes only from the repositories that the host already has
	if [ "${OFFLINE_INSTALLATION}" = "false" ]; then install_jq; else install_command jq; fi

	# The images ship zstd-compressed layers, which Docker pulls since 23; the Readme asks for 24
	if ! is_command_exists docker || [ "$(docker --version | awk -F'[ ,.]' '{print $3}')" -lt 24 ]; then
		is_command_exists docker && echo "Docker $(docker --version | awk -F'[ ,]' '{print $3}') is older than 24, which the zstd-compressed images need"
		[ "${OFFLINE_INSTALLATION}" = "false" ] && install_docker || { echo "docker not installed or older than 24"; exit 1; }
	else
		systemctl start docker
	fi

	check_docker_compose || { [ "${OFFLINE_INSTALLATION}" = "false" ] && install_docker_compose || { echo "docker compose not installed or outdated version"; exit 1; }; }
}

check_docker_image () {
	reconfigure REGISTRY "${REGISTRY_URL:+$(sed -E 's~^https?://~~; s~/*$~~' <<< "$REGISTRY_URL")/}"
	# The next update needs it to ask the registry for tags; curl takes a URL without a scheme as http
	reconfigure REGISTRY_SCHEME "${REGISTRY_URL:+$([[ ${REGISTRY_URL} == https://* ]] && echo https || echo http)}"
	reconfigure STATUS "${STATUS}"
	reconfigure INSTALLATION_TYPE "${INSTALLATION_TYPE}"
	reconfigure CONFIG_OVERRIDE "${CONFIG_OVERRIDE}"
	reconfigure NETWORK_NAME "${NETWORK_NAME}"
	reconfigure VOLUMES_DIR "${VOLUMES_DIR}"
	reconfigure EXTRA_HOSTS "${EXTRA_HOSTS}"
	
	reconfigure MYSQL_VERSION "${MYSQL_VERSION}"
	reconfigure ELK_VERSION "${ELK_VERSION}"
	reconfigure DOCUMENT_SERVER_IMAGE_NAME "${DOCUMENT_SERVER_IMAGE_NAME}:\${DOCUMENT_SERVER_VERSION}"
	reconfigure DOCUMENT_SERVER_VERSION "${DOCUMENT_SERVER_VERSION:-$(get_available_version "$DOCUMENT_SERVER_IMAGE_NAME")}"

	DOCKER_TAG="${DOCKER_TAG:-$(get_available_version ${IMAGE_NAME})}"
	# An image before 4.1 ignores the role of its container, so each of the seven hosts of microservices would run every service
	if [ "${INSTALL_PRODUCT}" != "false" ] && [[ ! "${DEPLOYMENT_MODE}" =~ ^(standalone|stack)$ ]] && \
		[[ "${DOCKER_TAG}" =~ ^[0-9]+\.[0-9]+ ]] && ! version_at_least "${DOCKER_TAG}" 4.1; then
		die "this installer runs microservices of version 4.1 or newer, not ${DOCKER_TAG}; run the apps-install.sh of that version"
	fi
	reconfigure DOCKER_TAG "${DOCKER_TAG}"
	if [ "${OFFLINE_INSTALLATION}" != "false" ]; then
		if [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
			[ "$INSTALL_PRODUCT" == "true" ] && COMPOSE_PROFILES="$(standalone_compose_profiles)" offline_check_docker_image "${BASE_DIR}/docker-compose.yml"
		else
			[ "$INSTALL_MYSQL_SERVER" == "true" ]       && offline_check_docker_image ${BASE_DIR}/db.yml
			[ "$INSTALL_RABBITMQ" == "true" ]           && offline_check_docker_image ${BASE_DIR}/rabbitmq.yml
			[ "$INSTALL_REDIS" == "true" ]              && offline_check_docker_image ${BASE_DIR}/redis.yml
			[ "$INSTALL_FLUENT_BIT" == "true" ]         && offline_check_docker_image ${BASE_DIR}/fluent.yml
			[ "$INSTALL_FLUENT_BIT" == "true" ]         && offline_check_docker_image ${BASE_DIR}/dashboards.yml
			[ "$INSTALL_ELASTICSEARCH" == "true" ]      && offline_check_docker_image ${BASE_DIR}/opensearch.yml
			[ "$INSTALL_DOCUMENT_SERVER" == "true" ]    && offline_check_docker_image ${BASE_DIR}/ds.yml
			[ -z "$POSTGRES_HOST" ] && { [ "$INSTALL_MEET" == "true" ] || [ "$INSTALL_CHAT" == "true" ]; } && offline_check_docker_image "${BASE_DIR}/postgres.yml"
			[ "$INSTALL_MEET" == "true" ]              && offline_check_docker_image ${BASE_DIR}/meet.yml
			[ "$INSTALL_MEET" == "true" ] && [ "$MEET_RECORDING" == "true" ] && offline_check_docker_image "${BASE_DIR}/meet-recorder.yml"
			[ "$INSTALL_MEET" == "true" ] && tracks_are_kept && offline_check_docker_image "${BASE_DIR}/meet-tracks.yml"
			[ "$INSTALL_CHAT" == "true" ]              && offline_check_docker_image ${BASE_DIR}/chat.yml

			if [ "$INSTALL_PRODUCT" == "true" ]; then
				for SVC in "${SERVICES[@]}"; do offline_check_docker_image "${BASE_DIR}/${SVC}.yml"; done
			fi
		fi
	fi
}

services_check_connection () {
	# Fixes issues with variables when upgrading to v1.1.3
	HOSTS=("ELK_HOST" "REDIS_HOST" "RABBIT_HOST" "MYSQL_HOST")
	for HOST in "${HOSTS[@]}"; do [[ "${!HOST}" == *CONTAINER_PREFIX* || "${!HOST}" == *$PACKAGE_SYSNAME* ]] && export "$HOST="; done
	[[ "${APP_URL_PORTAL}" == *${PACKAGE_SYSNAME}-proxy* ]] && APP_URL_PORTAL=""

	if [[ ! -z "$MYSQL_HOST" ]]; then
		establish_conn ${MYSQL_HOST} "${MYSQL_PORT:-3306}" "MySQL"
		reconfigure MYSQL_HOST "${MYSQL_HOST}"
		reconfigure MYSQL_PORT "${MYSQL_PORT:-3306}"
	fi
	if [[ ! -z "$DOCUMENT_SERVER_HOST" ]]; then
		if [ "${DOCUMENT_SERVER_ATTACHED}" = "true" ]; then
			# Without a detected address the portal URL stays unset, so the default router address is used instead of http://:PORT
			[[ -n ${APP_URL_PORTAL} ]] || { PUBLIC_IP="$(get_public_ipv4)"; APP_URL_PORTAL=${PUBLIC_IP:+http://${PUBLIC_IP}:${EXTERNAL_PORT}}; }
		else
			set_apps_url_for_external_docs
		fi
		[ "${DOCUMENT_SERVER_ATTACHED}" = "true" ] || establish_conn ${DOCUMENT_SERVER_HOST} ${DOCUMENT_SERVER_PORT} "${PACKAGE_SYSNAME^^} Docs"
		reconfigure DOCUMENT_SERVER_URL_EXTERNAL "${DOCUMENT_SERVER_URL_EXTERNAL}"
		reconfigure DOCUMENT_SERVER_URL_PUBLIC "${DOCUMENT_SERVER_URL_EXTERNAL}"
	fi
	if [[ ! -z "$RABBIT_HOST" ]]; then
		establish_conn ${RABBIT_HOST} "${RABBIT_PORT:-5672}" "RabbitMQ"
		reconfigure RABBIT_PROTOCOL "${RABBIT_PROTOCOL:-amqp}"
		reconfigure RABBIT_HOST "${RABBIT_HOST}"
		reconfigure RABBIT_PORT "${RABBIT_PORT:-5672}"
		reconfigure RABBIT_USER_NAME "${RABBIT_USER_NAME}"
		reconfigure RABBIT_PASSWORD "${RABBIT_PASSWORD}"
		reconfigure RABBIT_VIRTUAL_HOST "${RABBIT_VIRTUAL_HOST:-/}"
	else
		# The bundled RabbitMQ: pass its password on to the services (reconfigure skips an empty value)
		reconfigure RABBIT_PASSWORD "${RABBIT_PASSWORD}"
	fi
	if [[ ! -z "$REDIS_HOST" ]]; then
		establish_conn ${REDIS_HOST} "${REDIS_PORT:-6379}" "Redis"
		reconfigure REDIS_HOST "${REDIS_HOST}"
		reconfigure REDIS_PORT "${REDIS_PORT:-6379}"
		reconfigure REDIS_USER_NAME "${REDIS_USER_NAME}"
		reconfigure REDIS_PASSWORD "${REDIS_PASSWORD}"
	fi
	if [[ ! -z "$ELK_HOST" ]]; then
		establish_conn ${ELK_HOST} "${ELK_PORT:-9200}" "search engine"
		reconfigure ELK_SCHEME "${ELK_SCHEME:-http}"
		reconfigure ELK_HOST "${ELK_HOST}"
		reconfigure ELK_PORT "${ELK_PORT:-9200}"
	fi
}

start_installation () {
	root_checking
	get_os_info x86_64 aarch64 arm64
	# The hardware check reads the limits of the Docker Desktop VM, so Docker must be running first
	is_macos && prepare_docker_desktop
	check_hardware 40960 8000 4

	select_deployment_mode
	# Avoid printing this again during mode-switch teardown.
	if [ "${DEPLOYMENT_MODE}" = "standalone" ] && { [ "${INSTALL_RABBITMQ_SET}" = "true" ] || [ "${INSTALL_REDIS_SET}" = "true" ]; }; then
		echo "Note: --installrabbitmq/--installredis are ignored in --deployment-mode standalone (no separate Redis/RabbitMQ containers)."
	fi

	dependency_installation

	# It looks for the containers of the installed product, so Docker must be running
	set_installation_type_data

	# Swap of the Docker Desktop VM is configured in its settings
	if [ "$MAKESWAP" == "true" ] && ! is_macos; then
		make_swap "${SWAPFILE}"
	fi

	restore_registry_url
	docker_login "${REGISTRY_URL}"

	[ "${OFFLINE_INSTALLATION}" = "false" ] && check_registry_connection

	create_network "${NETWORK_NAME}"

	# A retained .env is also needed after uninstall, when no Apps container
	# remains to trigger UPDATE. Restore storage paths and ports before checks.
	if [ "$UPDATE" = "true" ] || [ -f "${BASE_DIR}/.env" ]; then
		set_apps_params
	fi
	detect_existing_document_server || { echo "Cannot safely adopt the existing Document Server." >&2; exit 1; }
	set_meet_chat_params

	if [ "$UPDATE" != "true" ]; then
		check_ports
	fi
	check_meet_port

	domain_check

	set_docs_url_external
	set_external_docs_callback_url
	set_jwt_secret
	set_jwt_header

	set_secrets

	set_rabbitmq_password

	set_mysql_params

	backup_before_update

	download_files || exit 1

	check_staged_files

	if [ -n "${CURRENT_DEPLOYMENT_MODE}" ] && [ "${CURRENT_DEPLOYMENT_MODE}" != "${DEPLOYMENT_MODE}" ]; then
		teardown_previous_deployment_mode
	fi

	replace_files || exit 1
	[ "${UPDATE}" != "true" ] || pin_certbot_in_renewal_job

	setup_custom_config

	if [ "${DEPLOYMENT_MODE}" = "standalone" ]; then
		install_standalone
	else
		retire_previous_services

		install_elasticsearch || START_FAILED="true"

		install_fluent_bit || { INSTALL_FLUENT_BIT="false"; warn "failed to download or start Fluent Bit and OpenSearch Dashboards, the logs are not collected"; }

		install_mysql_server || START_FAILED="true"

		install_rabbitmq || START_FAILED="true"

		install_redis || START_FAILED="true"

		install_document_server || START_FAILED="true"

		prepare_meet_chat_routes || exit 1

		install_product

		if [ "$INSTALL_FLUENT_BIT" == "true" ]; then
			setup_dashboards_index_pattern
		fi

		install_meet_chat || START_FAILED="true"
		refresh_router_routes
	fi

	# Also clear this when a resumed installation is detected as an update.
	if [ "${INSTALL_PRODUCT}" = true ] && [ -d "${BASE_DIR}/.docs-restore" ]; then
		rm -f "${BASE_DIR}/.docs-restore/apps-stopped" || exit 1
	fi

	if [ "${START_FAILED}" = "true" ]; then
		die "some services of ${PRODUCT_NAME} failed to download or start, see the messages above"
	fi

	[ "${INSTALL_PRODUCT}" != "true" ] || wait_for_ready "${FILES_PORT}" docker exec "${FILES_CONTAINER}"

	echo ""
	echo "Thank you for installing ${PRODUCT_NAME}."
	echo "In case you have any questions contact us via http://support.${PACKAGE_SYSNAME}.com or visit our forum at http://community.${PACKAGE_SYSNAME}.com"
	echo ""

	exit 0
}

if [ "${UNINSTALL}" = "true" ]; then
	uninstall
else
	start_installation
fi
