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

# Sourced by install-Docker.sh, also by a saved one of 4.0, which has no is_macos and nothing of common/: only an adoption may call them.
# Contains Docs adoption, mount preservation, rollback and HTTPS handoff.

# Docs saves its open documents on a stop, which takes longer than Docker's default 10 s (as stop_grace_period in ds.yml).
DS_STOP_TIMEOUT=60

# Stop timeout for the original Docs container: its own one when that is longer.
document_server_stop_timeout () {
	local OWN_TIMEOUT
	OWN_TIMEOUT=$(jq -r '.[0].Config.StopTimeout // 0' <<<"${DS_CONTAINER_INSPECT}" 2>/dev/null)
	[[ "${OWN_TIMEOUT}" =~ ^[0-9]+$ ]] && (( OWN_TIMEOUT > DS_STOP_TIMEOUT )) || OWN_TIMEOUT=${DS_STOP_TIMEOUT}
	echo "${OWN_TIMEOUT}"
}

# Keep this outside config: configuration refreshes must not replace the return
# point. The original container holds settings and certificates in its writable
# layer as well as references to its anonymous volumes.
load_document_server_restore () {
	local SNAPSHOT="${BASE_DIR}/.docs-restore/container.json"
	DS_CONTAINER_INSPECT=$(cat "${SNAPSHOT}") || return 1
	jq -e 'length == 1 and (.[0] | (.Id | type == "string") and
		(.Name | type == "string") and (.HostConfig.AutoRemove != true))' <<<"${DS_CONTAINER_INSPECT}" >/dev/null || return 1
	DS_ORIGINAL_ID=$(jq -r '.[0].Id' <<<"${DS_CONTAINER_INSPECT}")
	DS_ORIGINAL_NAME=$(jq -r '.[0].Name | ltrimstr("/")' <<<"${DS_CONTAINER_INSPECT}")
	DS_ORIGINAL_RUNNING=$(jq -r '.[0].State.Running' <<<"${DS_CONTAINER_INSPECT}")
	DS_ORIGINAL_RESTART_POLICY=$(jq -r '.[0].HostConfig.RestartPolicy |
		(.Name // "no") + (if .Name == "on-failure" and .MaximumRetryCount > 0
		then ":" + (.MaximumRetryCount | tostring) else "" end)' <<<"${DS_CONTAINER_INSPECT}")
	docker inspect --type container "${DS_ORIGINAL_ID}" >/dev/null 2>&1 || {
		echo "The saved Docs container ${DS_ORIGINAL_ID} is missing. No data has been removed; recover the original container before continuing." >&2
		return 1
	}
}

save_document_server_restore () {
	local RESTORE_DIR="${BASE_DIR}/.docs-restore" SNAPSHOT_TMP
	jq -e '.[0].HostConfig.AutoRemove != true' <<<"${DS_CONTAINER_INSPECT}" >/dev/null || {
		echo "Docs uses --rm and cannot be retained for restoration; recreate it without --rm before installing Apps." >&2
		return 1
	}
	mkdir -p "${RESTORE_DIR}" && chmod 700 "${RESTORE_DIR}" || return 1
	SNAPSHOT_TMP=$(mktemp "${RESTORE_DIR}/.container.XXXXXX") || return 1
	printf '%s\n' "${DS_CONTAINER_INSPECT}" > "${SNAPSHOT_TMP}" &&
		mv -f "${SNAPSHOT_TMP}" "${RESTORE_DIR}/container.json" || return 1
	load_document_server_restore
}

restore_document_server_container () {
	local CURRENT_NAME
	CURRENT_NAME=$(docker inspect --format '{{.Name}}' "${DS_ORIGINAL_ID}") || return 1
	if [ "${CURRENT_NAME#/}" != "${DS_ORIGINAL_NAME}" ]; then
		docker rename "${DS_ORIGINAL_ID}" "${DS_ORIGINAL_NAME}" || return 1
	fi
	docker update --restart="${DS_ORIGINAL_RESTART_POLICY}" "${DS_ORIGINAL_ID}" >/dev/null || return 1
	[ "${DS_ORIGINAL_RUNNING}" = true ] || return 0
	docker start "${DS_ORIGINAL_ID}" >/dev/null || return 1
	local DEADLINE=$((SECONDS + 600))
	# Follow the original HTTP-to-HTTPS redirect, including self-signed certificates.
	until [ "$(docker exec "${DS_ORIGINAL_ID}" curl -fkLsS --max-time 10 http://localhost/healthcheck 2>/dev/null)" = true ]; do
		[ "${SECONDS}" -lt "${DEADLINE}" ] || {
			echo "Docs did not become ready. Data and configuration are retained; fix its startup error and retry." >&2
			return 1
		}
		sleep 5
	done
}

# The weekly Let's Encrypt renewal is a cron.weekly script on Linux and a launchd agent on macOS.
remove_apps_renewal_job () {
	if is_macos; then
		local LABEL="com.${PACKAGE_SYSNAME}.${PRODUCT}-renew-letsencrypt"
		launchctl bootout "gui/$(id -u)/${LABEL}" >/dev/null 2>&1 || launchctl unload "${HOME}/Library/LaunchAgents/${LABEL}.plist" >/dev/null 2>&1 || true
		rm -f "${HOME}/Library/LaunchAgents/${LABEL}.plist" "${BASE_DIR}/certs/${PRODUCT}-renew-letsencrypt" "${BASE_DIR}/certs/${PRODUCT}-renew-letsencrypt.log" || return 1
	else
		rm -f "/etc/cron.weekly/${PRODUCT}-renew-letsencrypt" || return 1
	fi
}

stop_apps_certificate_renewal () {
	local PROJECT="$1" CONTAINER
	# An already running renewal script must not bring the Apps proxy back up.
	if [ -d "${BASE_DIR}/.docs-restore" ]; then
		touch "${BASE_DIR}/.docs-restore/apps-stopped" || return 1
	fi
	remove_apps_renewal_job || return 1
	# The SSL helper also runs a background renewal test outside Compose.
	local CONTAINERS
	# Matched by repository, not by ancestor: apps-ssl-setup pins the Certbot tag and digest, and older scripts ran certbot/certbot:latest
	CONTAINERS=$(docker ps -a --filter "volume=${PROJECT}_webroot_path" --format '{{.ID}} {{.Image}}') || return 1
	for CONTAINER in $(awk '$2 ~ /^(docker\.io\/)?certbot\/certbot([:@]|$)/ {print $1}' <<< "${CONTAINERS}"); do
		docker rm -f "${CONTAINER}" >/dev/null || return 1
	done
}

# Classify every actual mount, including anonymous volumes created by the image.
# Fonts stay mounted at their original paths: an image VOLUME below /usr/share/fonts
# would otherwise hide files copied into the parent ds_fonts volume.
# Mounts nested below a managed path (OneClickInstall-Docs "forgotten") migrate into its volume.
plan_document_server_mounts () {
	local INSPECT SOURCE REAL_SOURCE REAL_BASE
	INSPECT=$(cat) || return 1
	REAL_BASE=$(readlink -m -- "${BASE_DIR}") || return 1
	# Docker may retain a symlink in Mounts.Source. Check its actual location
	# before replace_files removes old installer files.
	while IFS= read -r -d '' SOURCE; do
		REAL_SOURCE=$(readlink -m -- "${SOURCE}") || return 1
		case "${REAL_BASE%/}/" in
			"${REAL_SOURCE%/}/"*)
				echo "Docs bind mount overlaps the installer directory: ${SOURCE}" >&2
				return 1 ;;
		esac
		case "${REAL_SOURCE%/}/" in
			"${REAL_BASE%/}/DocumentServer/"*|"${REAL_BASE%/}/certs/"*) ;;
			"${REAL_BASE%/}/"*)
				echo "Docs bind mount resolves inside the installer directory: ${SOURCE}" >&2
				return 1 ;;
		esac
	done < <(jq -j '.[0].Mounts[] | select(.Type == "bind") | .Source, "\u0000"' <<<"${INSPECT}")
	jq -ce --arg base "${BASE_DIR%/}" '
		def managed: {
			"/var/www/onlyoffice/Data": "app_data",
			"/var/log/onlyoffice": "log_data",
			"/var/lib/onlyoffice": "ds_state",
			"/var/lib/postgresql": "ds_postgresql"
		};
		def beneath($a; $b): $a == $b or ($a | startswith($b + "/"));
		def owner($dest): [managed | to_entries[] | select(beneath($dest; .key))] | sort_by(.key | length) | last // null;
		.[0] as $c |
		if (($c.HostConfig.Tmpfs // {}) | length) > 0 then
			error("Docs has tmpfs mounts; migrate them explicitly before adoption")
		else . end |
		[$c.Mounts[] |
			. as $m |
			([$c.HostConfig.Mounts[]? | select(.Target == $m.Destination)][0] // {}) as $spec |
			(.Mode // "" | split(",") | map(select(length > 0))) as $modes |
			owner(.Destination) as $owner |
			($owner.value // null) as $managed |
			(if $owner != null then .Destination[($owner.key | length):] | ltrimstr("/") else "" end) as $subdir |
			if (.Type != "bind" and .Type != "volume") then
				error("Unsupported Docs mount type at " + .Destination)
			elif ([.Source, .Destination, (.Name // "")] | any(test("[\r\n\t]"))) then
				error("Unsupported control character in Docs mount")
			elif .Type == "bind" and
				(beneath($base; .Source) or (beneath(.Source; $base) and
				 (beneath(.Source; $base + "/DocumentServer") or beneath(.Source; $base + "/certs") | not))) then
				error("Docs bind mount overlaps the installer directory: " + .Source)
			elif $managed != null and .RW != true then
				error("Cannot migrate a read-only managed Docs mount: " + .Destination)
			elif $managed == null and (managed | keys | any(beneath(.; $m.Destination))) then
				error("Docs mount hides a managed data path: " + .Destination)
			elif (($spec.BindOptions // {} | del(.Propagation, .CreateMountpoint)) | length) > 0 then
				error("Unsupported bind options at " + .Destination)
			elif ($modes - ["rw", "ro", "z", "Z", "private", "rprivate", "shared", "rshared", "slave", "rslave", "cached", "delegated", "consistent", "nocopy"] | length) > 0 then
				error("Unsupported mount mode at " + .Destination)
			elif (.Type == "volume" and (.Name // "") == "") then
				error("Missing Docker volume name at " + .Destination)
			else . end |
			{
				type: .Type, source: (if .Type == "volume" then .Name else .Source end),
				target: .Destination, read_only: (.RW | not), managed: $managed, subdir: $subdir,
				propagation: ([$spec.BindOptions.Propagation, .Propagation] | map(select(. != null and . != "")) | first // "rprivate"),
				selinux: ($modes | map(select(. == "z" or . == "Z")) | first // null),
				consistency: ($modes | map(select(. == "cached" or . == "delegated" or . == "consistent")) | first // null),
				nocopy: ($spec.VolumeOptions.NoCopy // ($modes | index("nocopy") != null)),
				subpath: ($spec.VolumeOptions.Subpath // null)
			} |
			if .subpath != null and (.subpath | startswith("/") or (split("/") | index("..") != null)) then
				error("Invalid volume subpath at " + .target)
			else . end
		]
	' <<<"${INSPECT}"
}

# Explicit -f options disable Compose automatic override loading. Route installer
# operations involving Docs through this function, including updates and teardown.
compose_with_document_server_mounts () {
	local ARGS=() HAS_DOCS=false RESULT INFO
	while [ "$#" -gt 0 ] && { [ "$1" = "-f" ] || [ "$1" = "--file" ]; }; do
		case "${2##*/}" in ds.yml|docker-compose.yml) HAS_DOCS=true ;; esac
		ARGS+=("$1" "$2")
		shift 2
	done
	if [ "${HAS_DOCS}" = true ] && [ -f "${BASE_DIR}/config/ds-mounts.json" ]; then
		ARGS+=(-f "${BASE_DIR}/config/ds-mounts.json")
	fi
	# The uninstall of a saved 4.0 installer checks nothing before this and ignores a failed return
	if [ "$1" = down ] && [ -d "${BASE_DIR}/.docs-restore" ]; then
		check_installer_keeps_return_point || exit 1
	fi
	${DOCKER_COMPOSE} "${ARGS[@]}" "$@"
	RESULT=$?
	# Record only a new Compose Docs container, so rollback cannot remove the source.
	if [ "${DS_ADOPTION_ACTIVE}" = true ] && [ "$1" = up ] && [ -n "${DS_NEW_CONTAINER_NAME}" ]; then
		INFO=$(docker inspect --type container "${DS_NEW_CONTAINER_NAME}" 2>/dev/null) || INFO='[]'
		DS_NEW_CONTAINER_ID=$(jq -r --arg old "${DS_ORIGINAL_ID}" \
			'.[0] | select(.Id != $old and .Config.Labels["com.docker.compose.service"] == "onlyoffice-document-server") | .Id // empty' <<<"${INFO}")
		if [ "${DEPLOYMENT_MODE}" = standalone ]; then
			INFO=$(docker inspect --type container "${CONTAINER_NAME}" 2>/dev/null) || INFO='[]'
			DS_NEW_FRONTEND_ID=$(jq -r --arg old "${DS_EXISTING_FRONTEND_ID}" --arg service "${PACKAGE_SYSNAME}-${PRODUCT}" \
				'.[0] | select(.Id != $old and .Config.Labels["com.docker.compose.service"] == $service) | .Id // empty' <<<"${INFO}")
		fi
	fi
	return "${RESULT}"
}

rollback_document_server_migration () {
	[ "${DS_ADOPTION_ACTIVE}" = true ] || return 0
	echo "Restoring the original Docs container ${DS_ORIGINAL_NAME}..." >&2
	# Remove the newly created front end to release the original Docs ports
	# and prevent the next installer run from treating this failed adoption
	# as an existing Apps installation.
	if [ -n "${DS_NEW_FRONTEND_ID}" ]; then
		docker rm -f "${DS_NEW_FRONTEND_ID}" >/dev/null || return 1
	fi
	if [ -n "${DS_NEW_CONTAINER_ID}" ]; then
		docker rm -f "${DS_NEW_CONTAINER_ID}" >/dev/null || {
			echo "Cannot remove the replacement Docs container; the original remains stopped to avoid concurrent writes." >&2
			return 1
		}
	fi
	stop_apps_certificate_renewal "${COMPOSE_PROJECT_NAME:-${PACKAGE_SYSNAME}}" || return 1
	restore_document_server_container || return 1
	DS_ADOPTION_ACTIVE=false
}

# Prints the name and the image of the first Docs container started with docker run; those of Compose are not adopted.
find_document_server_container () {
	local CONTAINER IMAGE
	# The status prefix is optional, so release images are adopted under any --status.
	while read -r CONTAINER IMAGE; do
		[ -z "$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "${CONTAINER}" 2>/dev/null)" ] || continue
		echo "${CONTAINER} ${IMAGE}"
		return 0
	done < <(docker ps -a --format '{{.Names}} {{.Image}}' 2>/dev/null | awk -v pkg="${PACKAGE_SYSNAME}" -v status="${STATUS}" 'BEGIN {prefix = (status == "") ? "" : "(" status ")?"} $2 ~ ("(^|/)"pkg"/"prefix"documentserver(-de|-ee)?(:|$)") {print}')
}

# A saved install-Docker.sh of 4.0 has no load_part, and it would delete the return point with the old configuration.
check_installer_keeps_return_point () {
	declare -F load_part >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; return 1; }
}

# Plans the mounts, saves the return point and restores the original Docs on every exit until the adoption is finished.
begin_document_server_adoption () {
	check_installer_keeps_return_point || return 1
	DS_MOUNT_PLAN=$(plan_document_server_mounts <<<"${DS_CONTAINER_INSPECT}") || return 1
	[ -f "${BASE_DIR}/.docs-restore/container.json" ] || save_document_server_restore || return 1
	DS_EXISTING_FRONTEND_ID=$(docker inspect --format '{{.Id}}' "${CONTAINER_NAME}" 2>/dev/null) || DS_EXISTING_FRONTEND_ID=""
	DS_ADOPTION_ACTIVE=true
	# An exit inside check_staged_files leaves its local BASE_DIR in effect
	DS_BASE_DIR="${BASE_DIR}"
	trap 'DS_EXIT_STATUS=$?; BASE_DIR="${DS_BASE_DIR}"; rollback_document_server_migration; exit "${DS_EXIT_STATUS}"' EXIT
	# A stopped container with restart=always otherwise comes back after a
	# Docker daemon restart and competes with Apps for the original ports.
	docker update --restart=no "${DS_ORIGINAL_ID}" >/dev/null || return 1
	jq -r '.[] | "Docs mount: " + .source + " -> " + .target + " (" +
		(if .managed then "copy to " + .managed else "keep original mount" end) + ")"' <<<"${DS_MOUNT_PLAN}"
}

# Keeps the edition and the version of the adopted Docs: set_adopted_document_server_image <image>
set_adopted_document_server_image () {
	DOCUMENT_SERVER_IMAGE_NAME="$1"
	if [[ "$1" == *:* ]] && [[ "${1##*:}" != */* ]]; then
		# Avoid treating registry:port as an image tag.
		DOCUMENT_SERVER_IMAGE_NAME="${1%:*}"
		DOCUMENT_SERVER_VERSION="${1##*:}"
	fi
	[ -f "${BASE_DIR}/.docs-restore/storage.json" ] || return 0
	[ -s "${BASE_DIR}/.env" ] && [ -f "${BASE_DIR}/config/ds.env" ] &&
		[ -s "${BASE_DIR}/config/ds-mounts.json" ] || {
		echo "Saved Apps configuration is missing; restore it before reusing the Apps data." >&2
		return 1
	}
	# Apps may have updated Docs or its JWT since the initial adoption.
	DOCUMENT_SERVER_IMAGE_NAME=$(get_env_parameter DOCUMENT_SERVER_IMAGE_NAME)
	DOCUMENT_SERVER_IMAGE_NAME="${DOCUMENT_SERVER_IMAGE_NAME%:*}"
	DOCUMENT_SERVER_VERSION=$(get_env_parameter DOCUMENT_SERVER_VERSION)
	DOCUMENT_SERVER_JWT_SECRET="${DOCUMENT_SERVER_JWT_SECRET:-$(get_env_parameter DOCUMENT_SERVER_JWT_SECRET)}"
	DOCUMENT_SERVER_JWT_HEADER="${DOCUMENT_SERVER_JWT_HEADER:-$(get_env_parameter DOCUMENT_SERVER_JWT_HEADER)}"
}

# Takes the domain and the certificate of the adopted Docs over before it moves behind port 80 of ds.yml: inherit_document_server_https <container>
inherit_document_server_https () {
	local CONTAINER="$1" NGINX_CONFIG CERTIFICATE KEY DOMAIN RENEWAL_MAIL
	DS_HTTPS_INHERITED="false"
	[ "${INSTALL_PRODUCT}" = "true" ] && [ -z "${CERTIFICATE_PATH}" ] && [ -z "${LETS_ENCRYPT_DOMAIN}" ] || return 0
	NGINX_CONFIG="$(docker exec "${CONTAINER}" sh -c '[ -f /etc/onlyoffice/documentserver/nginx/ds.conf ] && [ ! -L /etc/onlyoffice/documentserver/nginx/ds.conf ] && cat /etc/onlyoffice/documentserver/nginx/ds.conf' 2>/dev/null)"
	[ -n "${NGINX_CONFIG}" ] || return 0

	CERTIFICATE="$(grep -oP '^\s*ssl_certificate\s+\K[^;]+' <<< "${NGINX_CONFIG}" | head -1)"
	KEY="$(grep -oP '^\s*ssl_certificate_key\s+\K[^;]+' <<< "${NGINX_CONFIG}" | head -1)"
	[ -n "${CERTIFICATE}" ] && [ -n "${KEY}" ] || return 0
	DOMAIN="$(grep -oP '^\s*server_name\s+\K\S+' <<< "${NGINX_CONFIG}" | grep -vE '^(_|localhost);?$' | head -1 | sed 's/^\*\.//')"
	DOMAIN="${DOMAIN%;}"
	# Static cert configs may need SAN/CN fallback.
	DOMAIN="${DOMAIN:-$(docker exec "${CONTAINER}" openssl x509 -noout -ext subjectAltName -subject -in "${CERTIFICATE}" 2>/dev/null | grep -oP 'DNS:\K[^, ]+|CN\s*=\s*\K[^,/]+' | head -1 | sed 's/^\*\.//')}"
	[ -n "${DOMAIN}" ] || return 0

	# LE certs would be lost on recreate; request a new managed cert instead.
	if [[ "${CERTIFICATE}" == /etc/letsencrypt/live/*/fullchain.pem ]]; then
		RENEWAL_MAIL="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "${CONTAINER}" 2>/dev/null | sed -n 's/^LETS_ENCRYPT_MAIL=//p' | head -1)"
	fi
	if [ -n "${RENEWAL_MAIL}" ]; then
		echo "${CONTAINER} is serving HTTPS for ${DOMAIN} via Let's Encrypt; ${PRODUCT_NAME} will request and manage its own certificate for the same domain."
		LETS_ENCRYPT_DOMAIN="${DOMAIN}"
		LETS_ENCRYPT_MAIL="${LETS_ENCRYPT_MAIL:-${RENEWAL_MAIL}}"
	else
		mkdir -p "${BASE_DIR}/certs"
		# Copy the resolved Let's Encrypt certificate, not the symlink.
		if ! docker cp -L "${CONTAINER}:${CERTIFICATE}" "${BASE_DIR}/certs/ds-inherited.crt" >/dev/null 2>&1 ||
			! docker cp -L "${CONTAINER}:${KEY}" "${BASE_DIR}/certs/ds-inherited.key" >/dev/null 2>&1; then
			echo "Warning: ${CONTAINER} looks HTTPS-configured but its certificate could not be extracted; installing ${PRODUCT_NAME} on http://${EXTERNAL_PORT}." >&2
			return 0
		fi
		echo "${CONTAINER} is serving HTTPS for ${DOMAIN}; ${PRODUCT_NAME} will take over as the HTTPS front end with the same certificate."
		CERTIFICATE_PATH="${BASE_DIR}/certs/ds-inherited.crt"
		CERTIFICATE_KEY_PATH="${BASE_DIR}/certs/ds-inherited.key"
	fi
	APP_DOMAIN_PORTAL="${APP_DOMAIN_PORTAL:-${DOMAIN}}"
	DS_HTTPS_INHERITED="true"
}

# Stops the adopted Docs when it publishes a port that Apps needs: release_document_server_ports <container>
release_document_server_ports () {
	local CONTAINER="$1"
	[ "${INSTALL_PRODUCT}" = "true" ] || return 0
	docker port "${CONTAINER}" 2>/dev/null | grep -qE ":($(apps_ports | paste -sd '|' -))$" || return 0
	echo "Stopping ${CONTAINER} to release its published ports; keeping it for rollback."
	docker stop -t "$(document_server_stop_timeout)" "${DS_ORIGINAL_ID}" >/dev/null
}

detect_existing_document_server () {
	local CONTAINER FOUND_IMAGE
	if [ -d "${BASE_DIR}/.docs-restore" ]; then
		check_installer_keeps_return_point || return 1
		load_document_server_restore || return 1
	fi
	[ "${UPDATE}" = "true" ] && return 0
	[ "${INSTALL_DOCUMENT_SERVER}" = "true" ] || return 0

	if [ -d "${BASE_DIR}/.docs-restore" ]; then
		CONTAINER="${DS_ORIGINAL_ID}"
		FOUND_IMAGE=$(jq -r '.[0].Config.Image' <<<"${DS_CONTAINER_INSPECT}")
	else
		read -r CONTAINER FOUND_IMAGE < <(find_document_server_container)
		[ -n "${CONTAINER}" ] || return 0
		# Inspect before stopping or recreating anything; mount options must survive too.
		DS_CONTAINER_INSPECT=$(docker inspect --type container "${CONTAINER}") || return 1
	fi

	begin_document_server_adoption || return 1
	echo "Found an existing Document Server container (${CONTAINER}); attaching it instead of deploying a new one."
	set_adopted_document_server_image "${FOUND_IMAGE}" || return 1
	inherit_document_server_https "${CONTAINER}"
	release_document_server_ports "${CONTAINER}" || return 1

	DOCUMENT_SERVER_HOST="${DS_ORIGINAL_NAME}"
	DOCUMENT_SERVER_PORT="80"
	INSTALL_DOCUMENT_SERVER="false"
	DOCUMENT_SERVER_ATTACHED="true"
}

set_docs_url_external () {
	DOCUMENT_SERVER_URL_EXTERNAL=${DOCUMENT_SERVER_URL_EXTERNAL:-$(get_env_parameter "DOCUMENT_SERVER_URL_EXTERNAL" "${CONTAINER_NAME}")}

	if [[ ! -z ${DOCUMENT_SERVER_URL_EXTERNAL} ]] && [[ $DOCUMENT_SERVER_URL_EXTERNAL =~ ^(https?://)?([^:/]+)(:([0-9]+))?(/.*)?$ ]]; then
		[[ -z ${BASH_REMATCH[1]} ]] && DOCUMENT_SERVER_URL_EXTERNAL="http://$DOCUMENT_SERVER_URL_EXTERNAL"
		DOCUMENT_SERVER_PROTOCOL="${BASH_REMATCH[1]}"
		DOCUMENT_SERVER_HOST="${BASH_REMATCH[2]}"
		DOCUMENT_SERVER_PORT="${BASH_REMATCH[4]:-"80"}"
		if [[ ${BASH_REMATCH[1]} == "https://" && -z ${BASH_REMATCH[4]} ]]; then
			DOCUMENT_SERVER_PORT="443"
		fi
	fi
}

# The probe only reads the JWT mode: follow an http->https redirect as POST and do not let an IP-mismatched certificate hide the answer
DOCS_PROBE_CURL_OPTS=(-s -k -m 10 -L --post301 --post302 --post303 -H "Content-Type: application/json" -d '{"c":"version"}')

# Prints the binary HMAC-SHA256 of $2 keyed with $1 (RFC 2104) built from plain digests, since openssl -hmac would put the key in a command line
hmac_sha256 () {
	local KEY_HEX BYTE_OFFSET KEY_BYTE PAD_BYTE INNER_PAD="" OUTER_PAD=""
	KEY_HEX="$(printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n')"
	# A key longer than the 64-byte block is replaced by its digest
	[ "${#KEY_HEX}" -le 128 ] || KEY_HEX="$(printf '%s' "$1" | openssl dgst -sha256 -binary | od -An -v -tx1 | tr -d ' \n')"
	while [ "${#KEY_HEX}" -lt 128 ]; do KEY_HEX="${KEY_HEX}00"; done
	for ((BYTE_OFFSET = 0; BYTE_OFFSET < 128; BYTE_OFFSET += 2)); do
		KEY_BYTE=$((16#${KEY_HEX:BYTE_OFFSET:2}))
		printf -v PAD_BYTE '\\x%02x' $((KEY_BYTE ^ 0x36)); INNER_PAD="${INNER_PAD}${PAD_BYTE}"
		printf -v PAD_BYTE '\\x%02x' $((KEY_BYTE ^ 0x5c)); OUTER_PAD="${OUTER_PAD}${PAD_BYTE}"
	done
	{ printf '%b' "${OUTER_PAD}"; { printf '%b' "${INNER_PAD}"; printf '%s' "$2"; } | openssl dgst -sha256 -binary; } | openssl dgst -sha256 -binary
}

# Succeeds only when CommandService answers a token signed with the secret with error 6 (token error) in the header Apps uses.
is_docs_jwt_secret_rejected () {
	local SECRET="$1" TOKEN_HEADER TOKEN_PAYLOAD TOKEN_SIGNATURE RESPONSE
	is_command_exists openssl || return 1

	TOKEN_HEADER="$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
	TOKEN_PAYLOAD="$(printf '%s' '{"payload":{"c":"version"}}' | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
	TOKEN_SIGNATURE="$(hmac_sha256 "${SECRET}" "${TOKEN_HEADER}.${TOKEN_PAYLOAD}" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"

	# A token signed with the real secret goes out only over a verified connection, without redirects
	RESPONSE="$(curl -s -m 10 -H "Content-Type: application/json" -d '{"c":"version"}' -H "${DOCUMENT_SERVER_JWT_HEADER:-AuthorizationJwt}: Bearer ${TOKEN_HEADER}.${TOKEN_PAYLOAD}.${TOKEN_SIGNATURE}" "${DOCS_PROBE_URL:-${DOCUMENT_SERVER_URL_EXTERNAL%/}/coauthoring/CommandService.ashx}" 2>/dev/null)"
	# An accepted token or no answer proves nothing against the secret
	[[ "${RESPONSE}" =~ \"error\":\ *6([^0-9]|$) ]]
}

# Apps signs every request to Docs and refuses unsigned ones, so Docs needs JWT with the header AuthorizationJwt (CommandService answers error 6 without a token when JWT is on).
check_external_docs_jwt () {
	local RESPONSE CURL_STATUS HTTP_CODE REDIRECTS FINAL_URL PROBE_URL="${DOCUMENT_SERVER_URL_EXTERNAL%/}/coauthoring/CommandService.ashx" DEADLINE=$((SECONDS + 120)) WAIT_NOTED=""
	# A freshly started Docs answers 502 until its services are up, so keep asking while the failure is transient
	while :; do
		RESPONSE="$(curl "${DOCS_PROBE_CURL_OPTS[@]}" -w '\n%{http_code} %{num_redirects} %{url_effective}' "${PROBE_URL}" 2>/dev/null)"
		CURL_STATUS=$?
		read -r HTTP_CODE REDIRECTS FINAL_URL <<<"${RESPONSE##*$'\n'}"
		RESPONSE="${RESPONSE%$'\n'*}"
		# A malformed URL (3) or an unresolvable host (6) does not recover by waiting
		[[ "${RESPONSE}" =~ \"error\": || ! "${HTTP_CODE}" =~ ^(000|502|503|504)$ || ${CURL_STATUS} -eq 3 || ${CURL_STATUS} -eq 6 || ${SECONDS} -ge ${DEADLINE} ]] && break
		[[ -n ${WAIT_NOTED} ]] || { echo "Waiting up to 2 minutes for the external Document Server at ${DOCUMENT_SERVER_URL_EXTERNAL} to answer..."; WAIT_NOTED="true"; }
		sleep 5
	done

	# The secret check posts only to the given address or its adopted same-host redirect, so the signed token never reaches another host
	DOCS_PROBE_URL="${PROBE_URL}"
	if [[ ${REDIRECTS:-0} =~ ^[1-9] ]]; then
		local FINAL_BASE="${FINAL_URL%/coauthoring/CommandService.ashx}"
		# Only a scheme or port change on the same host is taken over; another host stays the user's decision
		if [[ "${HTTP_CODE}" != "000" && "${FINAL_BASE}" != "${FINAL_URL}" && "${FINAL_BASE}" =~ ^https?://([^:/]+) && "${BASH_REMATCH[1],,}" == "${DOCUMENT_SERVER_HOST,,}" ]]; then
			echo "${DOCUMENT_SERVER_URL_EXTERNAL} redirects to ${FINAL_BASE}; using ${FINAL_BASE} instead."
			DOCUMENT_SERVER_URL_EXTERNAL="${FINAL_BASE}"
			DOCS_PROBE_URL="${FINAL_URL}"
			set_docs_url_external
		else
			echo "Warning: ${DOCUMENT_SERVER_URL_EXTERNAL} redirects to ${FINAL_BASE}; consider passing that address in --docsurl." >&2
		fi
	fi
	# The probe skips certificate checks, but Apps does not: 60 and 51 are curl's certificate verification failures
	if [[ "${DOCS_PROBE_URL}" == https://* && "${HTTP_CODE}" != "000" ]]; then
		curl -s -o /dev/null -m 10 "${DOCS_PROBE_URL}" 2>/dev/null
		case $? in
			51|60) echo "Warning: the certificate of ${DOCS_PROBE_URL%/coauthoring/CommandService.ashx} is not valid for this address, so ${PRODUCT_NAME} is likely to fail to connect to it; use a domain name with a trusted certificate in --docsurl." >&2 ;;
		esac
	fi

	if [[ "${RESPONSE}" =~ \"error\":\ *0([^0-9]|$) ]]; then
		echo "Error: the external Document Server at ${DOCUMENT_SERVER_URL_EXTERNAL} has JWT disabled, which ${PRODUCT_NAME} does not support. Set JWT_ENABLED=true, JWT_SECRET and JWT_HEADER=AuthorizationJwt on it and pass --jwtsecret." >&2
		exit 1
	fi

	# A known secret needs nothing more here
	[[ -z ${DOCUMENT_SERVER_JWT_SECRET} ]] || return 0

	if [[ "${RESPONSE}" =~ \"error\":\ *6([^0-9]|$) ]]; then
		read_external_docs_jwt_secret "The external Document Server at ${DOCUMENT_SERVER_URL_EXTERNAL} requires JWT. Enter its secret: "
		[[ -n ${DOCUMENT_SERVER_JWT_SECRET} ]] && return 0
		echo "Error: the external Document Server at ${DOCUMENT_SERVER_URL_EXTERNAL} requires JWT, but its secret is unknown. Pass --jwtsecret; the Document Server must use JWT_HEADER=${DOCUMENT_SERVER_JWT_HEADER:-AuthorizationJwt}." >&2
		exit 1
	fi

	echo "Warning: could not check whether the external Document Server at ${DOCUMENT_SERVER_URL_EXTERNAL} requires JWT (HTTP ${HTTP_CODE}). It must use JWT_ENABLED=true, JWT_HEADER=${DOCUMENT_SERVER_JWT_HEADER:-AuthorizationJwt} and the same secret as ${PRODUCT_NAME}, else the license and the editors fail." >&2
	read_external_docs_jwt_secret "Enter the JWT secret of the external Document Server (leave empty to generate a new one): "
	[[ -n ${DOCUMENT_SERVER_JWT_SECRET} ]] || echo "Warning: a new JWT secret is generated; set it as JWT_SECRET on the Document Server or reinstall with --jwtsecret." >&2
}

# Asks for the Docs secret on a terminal; an empty answer leaves DOCUMENT_SERVER_JWT_SECRET empty.
read_external_docs_jwt_secret () {
	local PROMPT="$1" _attempt XTRACE_STATE=""
	# Without a terminal or in non-interactive mode there is nobody to ask
	[ "${NON_INTERACTIVE:-false}" != "true" ] && [ -t 0 ] || return 0
	# Keep the typed secret out of the xtrace log
	[[ $- == *x* ]] && XTRACE_STATE="on"
	set +x
	for _attempt in 1 2 3; do
		read -r -s -p "${PROMPT}" DOCUMENT_SERVER_JWT_SECRET
		echo
		[[ -n ${DOCUMENT_SERVER_JWT_SECRET} ]] || break
		is_docs_jwt_secret_rejected "${DOCUMENT_SERVER_JWT_SECRET}" || break
		echo "The Document Server did not accept this secret; it must also use JWT_HEADER=${DOCUMENT_SERVER_JWT_HEADER:-AuthorizationJwt}." >&2
		DOCUMENT_SERVER_JWT_SECRET=""
	done
	if [ -n "${XTRACE_STATE}" ]; then set -x; fi
	return 0
}

set_jwt_secret () {
	DOCUMENT_SERVER_JWT_SECRET="${DOCUMENT_SERVER_JWT_SECRET:-$(get_env_parameter "JWT_SECRET" "${PACKAGE_SYSNAME}-document-server")}"
	DOCUMENT_SERVER_JWT_SECRET="${DOCUMENT_SERVER_JWT_SECRET:-$(get_env_parameter "DOCUMENT_SERVER_JWT_SECRET" "${CONTAINER_NAME}")}"
	[ "${DOCUMENT_SERVER_ATTACHED}" = "true" ] && \
		DOCUMENT_SERVER_JWT_SECRET="${DOCUMENT_SERVER_JWT_SECRET:-$(get_env_parameter "JWT_SECRET" "${DOCUMENT_SERVER_HOST}")}"
	[[ -n ${DOCUMENT_SERVER_HOST} && "${DOCUMENT_SERVER_ATTACHED}" != "true" && "${INSTALL_PRODUCT}" == "true" ]] && check_external_docs_jwt
	DOCUMENT_SERVER_JWT_SECRET="${DOCUMENT_SERVER_JWT_SECRET:-$(get_random_str 32)}"
}

set_jwt_header () {
	DOCUMENT_SERVER_JWT_HEADER="${DOCUMENT_SERVER_JWT_HEADER:-$(get_env_parameter "JWT_HEADER" "${PACKAGE_SYSNAME}-document-server")}"
	DOCUMENT_SERVER_JWT_HEADER="${DOCUMENT_SERVER_JWT_HEADER:-$(get_env_parameter "DOCUMENT_SERVER_JWT_HEADER" "${CONTAINER_NAME}")}"
	[ "${DOCUMENT_SERVER_ATTACHED}" = "true" ] && \
		DOCUMENT_SERVER_JWT_HEADER="${DOCUMENT_SERVER_JWT_HEADER:-$(get_env_parameter "JWT_HEADER" "${DOCUMENT_SERVER_HOST}")}"
	DOCUMENT_SERVER_JWT_HEADER="${DOCUMENT_SERVER_JWT_HEADER:-"AuthorizationJwt"}"
}

enable_document_server_env_file () {
	local COMPOSE_FILE="$1"
	if [ -s "${BASE_DIR}/config/ds.env" ]; then
		sed -i -e 's/^\( *\)#env_file:[[:space:]]*$/\1env_file:/' -e 's/^ *#  - config\/ds\.env[[:space:]]*$/      - config\/ds.env/' "${COMPOSE_FILE}"
	fi
}

# Resolve a ds.yml volume path, creating the bind/volume if needed.
resolve_ds_volume_path () {
	local NAME="$1"
	if [ -n "${VOLUMES_DIR}" ]; then
		mkdir -p "${VOLUMES_DIR}/${NAME}" || return 1
		echo "${VOLUMES_DIR}/${NAME}"
	else
		local PROJECT_NAME="${COMPOSE_PROJECT_NAME:-${PACKAGE_SYSNAME}}"
		docker volume inspect "${PROJECT_NAME}_${NAME}" >/dev/null 2>&1 || docker volume create \
			--label "com.docker.compose.project=${PROJECT_NAME}" \
			--label "com.docker.compose.volume=${NAME}" \
			"${PROJECT_NAME}_${NAME}" >/dev/null || return 1
		# On macOS the mountpoint is inside the Docker Desktop VM, so the volume is referenced by name instead
		if is_macos; then
			echo "volume:${PROJECT_NAME}_${NAME}"
		else
			docker volume inspect --format '{{.Mountpoint}}' "${PROJECT_NAME}_${NAME}"
		fi
	fi
}

write_document_server_mounts () {
	local MOUNTS_TMP HOST_NAME
	HOST_NAME=$(jq -r '.[0].Config.Hostname // empty' <<<"${DS_CONTAINER_INSPECT:-null}") || return 1
	mkdir -p "${BASE_DIR}/config" || return 1
	MOUNTS_TMP=$(mktemp "${BASE_DIR}/config/.ds-mounts.XXXXXX") || return 1
	# JSON is a Compose input format. Escape dollar signs against interpolation;
	# external volumes also protect anonymous Docker volumes from compose down -v.
	if ! jq --arg hostname "${HOST_NAME}" '
		map(select(.managed == null)) | to_entries as $entries |
		{
			services: {"onlyoffice-document-server": ({
				volumes: [$entries[] | .key as $i | .value |
					{type, target, read_only,
					 source: (if .type == "volume" then "adopted_docs_" + ($i | tostring) else .source end)} +
					(if .type == "bind" then
						{bind: ({create_host_path: false, propagation} +
							(if .selinux then {selinux} else {} end))}
					 else {volume: ({nocopy} + (if .subpath then {subpath} else {} end))} end) +
					(if .consistency then {consistency} else {} end)
				]
			} + (if $hostname != "" then {hostname: $hostname} else {} end))},
			volumes: ([$entries[] | select(.value.type == "volume") |
				{key: ("adopted_docs_" + (.key | tostring)), value: {external: true, name: .value.source}}] | from_entries)
		} |
		(.. | strings) |= gsub("\\$"; "$$")
	' <<<"${DS_MOUNT_PLAN}" > "${MOUNTS_TMP}"; then
		rm -f "${MOUNTS_TMP}"
		return 1
	fi
	mv -f "${MOUNTS_TMP}" "${BASE_DIR}/config/ds-mounts.json"
}

# Prints the compose file that declares Docs in the chosen deployment mode.
document_server_compose_file () {
	if [ "${DEPLOYMENT_MODE}" = standalone ]; then
		echo "${BASE_DIR}/docker-compose.yml"
	else
		echo "${BASE_DIR}/ds.yml"
	fi
}

# Saves to config/ds.env the environment of the adopted Docs that differs from the defaults of its image.
write_document_server_env () {
	local ENV_FILE="${BASE_DIR}/config/ds.env" IMAGE_REF ENV_LINE ENV_KEY ENV_VAL
	local -A IMAGE_DEFAULT_ENV=()
	IMAGE_REF=$(jq -r '.[0].Image' <<<"${DS_CONTAINER_INSPECT}")
	while IFS='=' read -r ENV_KEY ENV_VAL; do
		[ -n "${ENV_KEY}" ] && IMAGE_DEFAULT_ENV["${ENV_KEY}"]="${ENV_VAL}"
	done < <(docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "${IMAGE_REF}" 2>/dev/null)

	mkdir -p "${BASE_DIR}/config" || return 1
	(umask 077; : > "${ENV_FILE}") || return 1
	while IFS= read -r ENV_LINE; do
		ENV_KEY="${ENV_LINE%%=*}"
		ENV_VAL="${ENV_LINE#*=}"
		[ -z "${ENV_KEY}" ] && continue
		case "${ENV_KEY}" in
			JWT_ENABLED|JWT_SECRET|JWT_HEADER|JWT_IN_BODY|AMQP_URI|REDIS_SERVER_HOST|REDIS_SERVER_PORT|REDIS_SERVER_USER|REDIS_SERVER_PASS|REDIS_SERVER_DB|PATH|HOME|HOSTNAME) continue ;;
			# LE state would be lost; the new front end owns renewal.
			LETS_ENCRYPT_DOMAIN|LETS_ENCRYPT_MAIL) continue ;;
		esac
		[ "${IMAGE_DEFAULT_ENV[${ENV_KEY}]-__unset__}" = "${ENV_VAL}" ] && continue
		printf '%s\n' "${ENV_LINE}" >> "${ENV_FILE}" || return 1
	done < <(jq -r '.[0].Config.Env[]' <<<"${DS_CONTAINER_INSPECT}")
	chmod 600 "${ENV_FILE}"
}

# Sets DS_NEW_CONTAINER_NAME and COMPOSE_PROJECT_NAME from the compose file and accepts a container with that name only from an interrupted run: resolve_new_document_server <compose file> <storage file>
resolve_new_document_server () {
	local CONFIG EXISTING_ID
	CONFIG=$(compose_with_document_server_mounts -f "$1" config --format json) || return 1
	DS_NEW_CONTAINER_NAME=$(jq -er '.services["onlyoffice-document-server"].container_name' <<<"${CONFIG}") || return 1
	COMPOSE_PROJECT_NAME=$(jq -er '.name' <<<"${CONFIG}") || return 1
	EXISTING_ID=$(docker inspect --format '{{.Id}}' "${DS_NEW_CONTAINER_NAME}" 2>/dev/null) || EXISTING_ID=""
	[ -n "${EXISTING_ID}" ] && [ "${EXISTING_ID}" != "${DS_ORIGINAL_ID}" ] || return 0
	# Recover a run interrupted after creating the replacement but before Apps.
	[ -f "$2" ] && docker inspect "${EXISTING_ID}" | jq -e --arg project "${COMPOSE_PROJECT_NAME}" \
		'.[0].Config.Labels | .["com.docker.compose.project"] == $project and
		.["com.docker.compose.service"] == "onlyoffice-document-server"' >/dev/null || {
		echo "Target Docs container ${DS_NEW_CONTAINER_NAME} already exists; aborting adoption." >&2
		return 1
	}
	DS_NEW_CONTAINER_ID="${EXISTING_ID}"
}

# Fails unless the data copied by an earlier adoption belongs to this installation and is still there: check_saved_document_server_data <storage file>
check_saved_document_server_data () {
	local SAVED_PATH
	jq -e --arg project "${COMPOSE_PROJECT_NAME}" --arg directory "${VOLUMES_DIR}" \
		'.project == $project and .volumes_dir == $directory' "$1" >/dev/null || {
		echo "Saved Apps data belongs to a different Compose project or volumes directory." >&2
		return 1
	}
	while IFS= read -r SAVED_PATH; do
		case "${SAVED_PATH}" in
			volume:*) docker volume inspect "${SAVED_PATH#volume:}" >/dev/null 2>&1 ;;
			*) [ -d "${SAVED_PATH}" ] ;;
		esac || { echo "Saved Apps data is missing: ${SAVED_PATH}" >&2; return 1; }
	done < <(jq -r '.paths[]' "$1")
}

# Driver-backed volumes may unmount when Docs stops. Do not mistake their
# empty host mountpoint for the data to copy. Additional mounts can reuse
# those volumes directly, but managed data needs an explicit migration.
check_managed_document_server_volumes () {
	local VOLUME_NAME VOLUME_INFO
	while IFS= read -r VOLUME_NAME; do
		VOLUME_INFO=$(docker volume inspect "${VOLUME_NAME}") || return 1
		jq -e '.[0] | .Driver == "local" and ((.Options // {}) | length == 0)' <<<"${VOLUME_INFO}" >/dev/null || {
			echo "Managed Docs volume ${VOLUME_NAME} uses driver options; migrate its data explicitly before adoption." >&2
			return 1
		}
	done < <(jq -r '.[] | select(.managed != null and .type == "volume") | .source' <<<"${DS_MOUNT_PLAN}")
}

# The Docker Desktop VM hides volume mountpoints from the host, so on macOS a helper container copies the data: copy_document_server_mount_from_container <source> <subpath of the source> <target> <subdirectory of the target>
copy_document_server_mount_from_container () {
	[ "$1" != "${3#volume:}" ] || {
		echo "Docs and Apps must use separate data directories: $1" >&2
		return 1
	}
	docker run --rm --user 0 --entrypoint sh -v "$1:/from:ro" -v "${3#volume:}:/to" "$(get_helper_image)" -c \
		'[ -d "/from/$1" ] || exit 2; mkdir -p "/to/$2" && cp -a "/from/$1/." "/to/$2/"' sh "$2" "$4" >&2 || {
		echo "Failed to copy Docs data from $1; keeping the original container." >&2
		return 1
	}
}

# Copies one managed mount of the plan and prints the path or the volume that holds the copy: copy_document_server_mount <mount, JSON>
copy_document_server_mount () {
	local SOURCE_PATH SUBPATH TARGET_PATH DEST_SUBDIR
	SOURCE_PATH=$(jq -r '.source' <<<"$1")
	SUBPATH=$(jq -r '.subpath // empty' <<<"$1")
	DEST_SUBDIR=$(jq -r '.subdir' <<<"$1")
	if is_macos; then
		TARGET_PATH=$(resolve_ds_volume_path "$(jq -r '.managed' <<<"$1")") || return 1
		copy_document_server_mount_from_container "${SOURCE_PATH}" "${SUBPATH}" "${TARGET_PATH}" "${DEST_SUBDIR}" || return 1
		echo "${TARGET_PATH}"
		return 0
	fi

	if [ "$(jq -r '.type' <<<"$1")" = volume ]; then
		SOURCE_PATH="$(docker volume inspect --format '{{.Mountpoint}}' "${SOURCE_PATH}")${SUBPATH:+/${SUBPATH}}" || return 1
	fi
	[ -d "${SOURCE_PATH}" ] || { echo "Docs data directory is inaccessible: ${SOURCE_PATH}" >&2; return 1; }
	TARGET_PATH=$(resolve_ds_volume_path "$(jq -r '.managed' <<<"$1")") || return 1
	if [ -n "${DEST_SUBDIR}" ]; then
		TARGET_PATH+="/${DEST_SUBDIR}"
		mkdir -p -- "${TARGET_PATH}" || return 1
	fi
	[ ! "${SOURCE_PATH}" -ef "${TARGET_PATH}" ] || {
		echo "Docs and Apps must use separate data directories: ${SOURCE_PATH}" >&2
		return 1
	}
	SOURCE_PATH=$(readlink -f "${SOURCE_PATH}") || return 1
	TARGET_PATH=$(readlink -f "${TARGET_PATH}") || return 1
	case "${TARGET_PATH}/" in "${SOURCE_PATH}/"*) echo "Docs migration target is inside its source: ${TARGET_PATH}" >&2; return 1 ;; esac
	case "${SOURCE_PATH}/" in "${TARGET_PATH}/"*) echo "Docs migration source is inside its target: ${SOURCE_PATH}" >&2; return 1 ;; esac
	cp -a -- "${SOURCE_PATH}/." "${TARGET_PATH}/" || {
		echo "Failed to copy Docs data from ${SOURCE_PATH}; keeping the original container." >&2
		return 1
	}
	echo "${TARGET_PATH}"
}

# Copies the managed mounts of the stopped Docs and records the copies, so that a repeated run reuses them: copy_document_server_data <storage file>
copy_document_server_data () {
	local MOUNT COPIED_PATH STORAGE_TMP COPIED_PATHS=()
	while IFS= read -r MOUNT; do
		COPIED_PATH=$(copy_document_server_mount "${MOUNT}") || return 1
		COPIED_PATHS+=("${COPIED_PATH}")
	done < <(jq -c '[.[] | select(.managed != null)] | sort_by(.target | length)[]' <<<"${DS_MOUNT_PLAN}")
	STORAGE_TMP=$(mktemp "${BASE_DIR}/.docs-restore/.storage.XXXXXX") || return 1
	jq -n --arg project "${COMPOSE_PROJECT_NAME}" --arg directory "${VOLUMES_DIR}" --args \
		'{project: $project, volumes_dir: $directory, paths: $ARGS.positional}' "${COPIED_PATHS[@]}" > "${STORAGE_TMP}" &&
		mv -f "${STORAGE_TMP}" "$1"
}

# Move adopted Docs data into the volumes declared by ds.yml.
migrate_document_server_data () {
	local DS_COMPOSE_FILE STORAGE="${BASE_DIR}/.docs-restore/storage.json"
	DS_COMPOSE_FILE=$(document_server_compose_file)
	if [ ! -f "${STORAGE}" ]; then
		write_document_server_mounts || return 1
		write_document_server_env || return 1
	fi
	enable_document_server_env_file "${DS_COMPOSE_FILE}" || return 1
	resolve_new_document_server "${DS_COMPOSE_FILE}" "${STORAGE}" || return 1

	if [ -f "${STORAGE}" ]; then
		check_saved_document_server_data "${STORAGE}" || return 1
		echo "Reusing saved Apps data; the original Docs data will not be copied again."
	else
		check_managed_document_server_volumes || return 1
	fi
	docker stop -t "$(document_server_stop_timeout)" "${DS_ORIGINAL_ID}" >/dev/null || return 1
	[ -f "${STORAGE}" ] || copy_document_server_data "${STORAGE}" || return 1

	if [ "${DS_NEW_CONTAINER_NAME}" = "${DS_ORIGINAL_NAME}" ]; then
		if [ "$(docker inspect --format '{{.Name}}' "${DS_ORIGINAL_ID}")" != "/${DS_ORIGINAL_NAME}-apps-migration-backup" ]; then
			docker rename "${DS_ORIGINAL_ID}" "${DS_ORIGINAL_NAME}-apps-migration-backup" || return 1
		fi
	fi
	if [ "${DEPLOYMENT_MODE}" != standalone ]; then
		echo "Docs RabbitMQ/Redis storage is retained on Docs; it is not imported into the external services."
	fi
	return 0
}

# Validate the replacement, then keep the original stopped for later uninstall.
finish_document_server_migration () {
	[ "${DS_ADOPTION_ACTIVE}" = true ] || return 0
	local INSPECT STATUS DEADLINE=$((SECONDS + 600))
	while [ "${SECONDS}" -lt "${DEADLINE}" ]; do
		INSPECT=$(docker inspect --type container "${DS_NEW_CONTAINER_NAME}") || return 1
		STATUS=$(jq -r '.[0] | if .State.Running then (.State.Health.Status // "missing-healthcheck") else "stopped" end' <<<"${INSPECT}")
		case "${STATUS}" in
			healthy | missing-healthcheck) break ;;
			starting) sleep 5 ;;
			*) echo "Replacement Docs is ${STATUS}; keeping the original container." >&2; return 1 ;;
		esac
	done
	case "${STATUS}" in
		healthy | missing-healthcheck) ;;
		*) echo "Timed out waiting for replacement Docs." >&2; return 1 ;;
	esac
	# Match sources by volume name (including anonymous names), not host mountpoints.
	jq -e --argjson plan "${DS_MOUNT_PLAN}" '
		.[0] as $container | .[0].Mounts as $actual |
		all($plan[] | select(.managed == null);
			. as $expected | any($actual[];
				.Type == $expected.type and .Destination == $expected.target and
				.RW == ($expected.read_only | not) and
				(if .Type == "volume" then .Name else .Source end) == $expected.source and
				(if .Type == "bind" then
					(.Propagation // "rprivate") == $expected.propagation and
					($expected.selinux == null or ((.Mode // "" | split(",")) | index($expected.selinux) != null))
				 else
					([$container.HostConfig.Mounts[]? | select(.Target == $expected.target)][0].VolumeOptions.Subpath // null) == $expected.subpath
				 end)))
	' <<<"${INSPECT}" >/dev/null || { echo "Replacement Docs mount verification failed." >&2; return 1; }
	echo "Original Docs retained for restoration on uninstall: ${DS_ORIGINAL_ID}."
	DS_ADOPTION_ACTIVE=false
	trap - EXIT
}

# Remove inherited Docs HTTPS only after the new front end accepts it.
strip_inherited_https_from_document_server () {
	local APP_DATA_PATH
	APP_DATA_PATH=$(resolve_ds_volume_path app_data) || return 1
	[ -n "${APP_DATA_PATH}" ] || return 1
	if is_macos; then
		docker run --rm --user 0 --entrypoint sh -v "${APP_DATA_PATH#volume:}:/volume" "$(get_helper_image)" -c 'rm -rf /volume/certs' || return 1
	else
		rm -rf -- "${APP_DATA_PATH}/certs" || return 1
	fi

	[ -f "${BASE_DIR}/config/ds.env" ] && sed -i -E '/^(SSL_CERTIFICATE_PATH|SSL_KEY_PATH|SSL_DHPARAM_PATH|CA_CERTIFICATES_PATH|SSL_VERIFY_CLIENT)=/d' "${BASE_DIR}/config/ds.env"
	# Recreate to apply the edited env_file; restart keeps the old SSL env.
	compose_with_document_server_mounts -f "$(document_server_compose_file)" up -d --force-recreate onlyoffice-document-server || {
		echo "Warning: failed to recreate the Document Server after stripping its HTTPS config; the old SSL environment may still be active." >&2
		return 1
	}
}

# Complete inherited HTTPS handoff after cert setup.
finish_https_takeover () {
	if [ "$1" -eq 0 ]; then
		[ "${DS_HTTPS_INHERITED}" = "true" ] && strip_inherited_https_from_document_server
	elif [ "${DS_HTTPS_INHERITED}" = "true" ]; then
		echo "Warning: failed to set up HTTPS for ${PRODUCT_NAME} for ${APP_DOMAIN_PORTAL}, inherited from the migrated Document Server; HTTPS is not reachable until this is resolved manually." >&2
	fi
}

install_document_server () {
	# A saved install-Docker.sh of 4.0 downloads this file too and does not save the two itself
	reconfigure DOCUMENT_SERVER_JWT_HEADER "${DOCUMENT_SERVER_JWT_HEADER}"
	reconfigure DOCUMENT_SERVER_JWT_SECRET "${DOCUMENT_SERVER_JWT_SECRET}"
	enable_document_server_env_file "${BASE_DIR}/ds.yml"
	if [ "$INSTALL_DOCUMENT_SERVER" == "pull" ]; then
		compose_with_document_server_mounts -f "${BASE_DIR}/ds.yml" pull
	elif [ "${DOCUMENT_SERVER_ATTACHED}" = "true" ]; then
		migrate_document_server_data || { echo "Aborting: failed to migrate the existing Document Server's data." >&2; exit 1; }
		compose_with_document_server_mounts -f "${BASE_DIR}/ds.yml" up -d || exit 1
		finish_document_server_migration || exit 1
	elif [[ -z ${DOCUMENT_SERVER_HOST} ]] && [ "$INSTALL_DOCUMENT_SERVER" == "true" ]; then
		compose_with_document_server_mounts -f "${BASE_DIR}/ds.yml" up -d
	fi
}
