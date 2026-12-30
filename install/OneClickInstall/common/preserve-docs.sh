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


# Marks a Docs that the installer of Apps installed itself, until Apps is installed too; on RPM hosts it holds the installation time of the package
OWN_DOCS_FILE="/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.own"
# Marks an Apps RPM whose configuration is not finished, as RPM keeps no such state; an installation writes db_connection_checksum into it, an update leaves it empty
UNCONFIGURED_FILE="/etc/${package_sysname}/${product}/.unconfigured"

# Marks the given Docs package as installed by the installer of Apps
mark_own_docs() {
	{ ! is_rpm_host || rpm -q --qf '%{INSTALLTIME}' "$1"; } > "${OWN_DOCS_FILE}"
}

# Checks that the installed Docs is the one that a failed run of this installer installed. A removed RPM leaves the mark behind, so there a Docs that was installed or updated later is the user's
own_docs_installed() {
	[ -f "${OWN_DOCS_FILE}" ] || return 1
	! is_rpm_host || [ "$(rpm -q --qf '%{INSTALLTIME}' "${DS_INSTALLED_PKG_NAME}")" = "$(cat "${OWN_DOCS_FILE}")" ]
}

# Prints the database connections saved in the settings of Apps, which a change of the edition copies, or nothing. They hold a password, so they go only through pipes: bash -x prints variables
saved_db_connections() {
	{ grep -hsE '"connectionString"[[:space:]]*:[[:space:]]*"[^"]' "/etc/${package_sysname}/${product}"/appsettings.{community,developer,enterprise}.json || true; } | sort -u
}

# Prints the checksum of the saved database connections, by which a later run sees whether a failed installation changed them
db_connection_checksum() {
	saved_db_connections | sha256sum
}

# Goes on with an Apps package that a failed run left unconfigured. The next apt-get install of any package configures such a DEB, an RPM is configured only by the installer. Both need the database connection that the failed run saved; without one install_product runs again
resume_product_install() {
	local PACKAGE_STATUS PACKAGE_VERSION CONFIGURED_VERSION="" DOCS_NAME CONNECTION_SAVED="false"
	RESUME_PRODUCT_INSTALL="false" FIRST_INSTALL="false"
	! saved_db_connections | grep . >/dev/null || CONNECTION_SAVED="true"
	if is_rpm_host; then
		PACKAGE_VERSION=$(rpm -q --qf '%{VERSION}.%{RELEASE}' "${package}" 2>/dev/null) || return 0
		if [ ! -f "${UNCONFIGURED_FILE}" ]; then
			# The installers of earlier releases leave no mark
			[ "${CONNECTION_SAVED}" = "false" ] || return 0
		elif [ "$(db_connection_checksum)" = "$(cat "${UNCONFIGURED_FILE}")" ]; then
			# The settings outlive a removed RPM, so a connection that the failed installation did not change may be out of date
			CONNECTION_SAVED="false"
		fi
	else
		read -r PACKAGE_STATUS PACKAGE_VERSION CONFIGURED_VERSION < <(dpkg-query -W -f='${db:Status-Status} ${Version} ${Config-Version}\n' "${package}" 2>/dev/null) || return 0
		[[ "${PACKAGE_STATUS}" =~ ^(unpacked|half-configured|config-files)$ ]] || return 0
		# config-files: a complete installation was removed
		[ "${PACKAGE_STATUS}:${CONNECTION_SAVED}" != "config-files:true" ] || return 0
	fi
	# With a saved connection this may be a failed update: then dpkg knows the version configured before, or the removed package of the former name
	if [ "${CONNECTION_SAVED}" = "false" ] || ! { is_rpm_host || [ -n "${CONFIGURED_VERSION}" ] \
		|| dpkg-query -W -f='${db:Status-Status}\n' "${legacy_product}" 2>/dev/null | grep -qx config-files; }; then
		FIRST_INSTALL="true"
		# An own Docs has this address, in debconf too, and no backup of a user's configuration. Earlier releases leave no mark, an update of Docs makes it stale
		if [ ! -f "${DS_CONF_FILE}.apps.bak" ] && [ ! -f "${DS_CONF_FILE}.ssl.bak" ] && DOCS_NAME=$(installed_docs_package) \
			&& [ "$(docs_listen_address "${DS_CONF_FILE}")" = "127.0.0.1:${DS_PORT:-8083}" ] \
			&& { is_rpm_host || [ "$(docs_debconf_address)" = "127.0.0.1:${DS_PORT:-8083}" ]; }; then
			mark_own_docs "${DOCS_NAME}"
		fi
	fi
	if [ "${CONNECTION_SAVED}" = "true" ]; then
		PRODUCT_INSTALLED="true"
		! is_rpm_host || RECONFIGURE_PRODUCT="true"
		# apps-install.sh adds --update true to a repeated command, but an update goes past the requested version. An empty mark is left by an update, which takes no version
		if [ -n "${PRODUCT_VERSION}" ] && { [ ! -e "${UNCONFIGURED_FILE}" ] || [ -s "${UNCONFIGURED_FILE}" ]; }; then
			UPDATE="false"
			[[ "${PACKAGE_VERSION//-/.}." == "${PRODUCT_VERSION//-/.}."* ]] \
				|| warn "this run finishes the installation of ${package} ${PACKAGE_VERSION}, version ${PRODUCT_VERSION} is not installed. Another run with --update true updates to the latest version."
		fi
	else
		# config-files: a run that removed the DEB here failed before install_product. The RPM stays, as its removal deletes the files of the other packages
		is_rpm_host || apt_get remove -yq "${package}"
		# They hold ports that check_ports needs free
		systemctl stop openresty "${product}-*.service" >/dev/null 2>&1 || true
	fi
	RESUME_PRODUCT_INSTALL="true"
	echo "The previous run did not finish the configuration of ${package}, this one goes on with it."
}

prepare_docs_install() {
	PRODUCT_INSTALLED="false"
	DOCUMENT_SERVER_INSTALLED="false"
	DS_CONF_FILE="/etc/${package_sysname}/documentserver/nginx/ds.conf"
	resume_product_install

	for PACKAGE_NAME in "${package}" "${legacy_product}"; do
		package_installed "${PACKAGE_NAME}" || continue
		echo "${PACKAGE_NAME} $RES_APP_INSTALLED"
		# An RPM is installed without its configuration too, resume_product_install decided about it
		{ [ "${RESUME_PRODUCT_INSTALL}" = true ] && [ "${PACKAGE_NAME}" = "${package}" ]; } || PRODUCT_INSTALLED="true" FIRST_INSTALL="false"
	done
	# resume_product_install sets it too, for a failed first installation that counts as installed
	[ "${PRODUCT_INSTALLED}" = true ] || FIRST_INSTALL="true"

	if DS_INSTALLED_PKG_NAME=$(installed_docs_package); then
		echo "${DS_INSTALLED_PKG_NAME} $RES_APP_INSTALLED"
		DOCUMENT_SERVER_INSTALLED="true"
	fi

	RESUME_DOCS_INSTALL=false OLD_RELEASE_CHANGED_DOCS=false
	if [ "${DOCUMENT_SERVER_INSTALLED}" = true ] && [ -f "${DS_CONF_FILE}.apps.install-pending" ]; then
		RESUME_DOCS_INSTALL=true
		# A resumed Apps is configured in this run anyway
		[ "${RESUME_PRODUCT_INSTALL}" = true ] || UPDATE=true
		RECONFIGURE_PRODUCT=true
	fi

	if [ "$PRODUCT_INSTALLED" = "true" ] && [ "$UPDATE" != "true" ] && [ "$RESUME_PRODUCT_INSTALL" != "true" ]; then
		echo "${product_name} is already installed. Use --update true to update."
		exit 0
	fi

	# Save the state before the first Apps installation, including --update on a host with Docs only. The installer marks a Docs that it installed itself.
	if [ "${DOCUMENT_SERVER_INSTALLED}" = true ] \
		&& { { [ "${FIRST_INSTALL}" = true ] && ! own_docs_installed; } || [ "${RESUME_DOCS_INSTALL}" = true ]; }; then
		DS_BACKUP_FILE="${DS_CONF_FILE}.apps.bak"
		# Package installation can succeed before Apps configuration fails.
		touch "${DS_CONF_FILE}.apps.install-pending"
		if [ ! -f "${DS_BACKUP_FILE}" ]; then
			# The uninstaller of version 4.0.2 does not return this folder of Docs
			create_docs_data_dir
			stat -Lc '%u %g %a' "/var/www/${package_sysname}/Data" > "${DS_CONF_FILE}.apps.data-access.bak.tmp"
			mv -f -- "${DS_CONF_FILE}.apps.data-access.bak.tmp" "${DS_CONF_FILE}.apps.data-access.bak"
			# A failed run has installed servers for Apps too, so after it only those that Docs runs on are listed, or all when that cannot be told
			DOCS_SERVERS=""
			[ "${RESUME_PRODUCT_INSTALL}" = false ] || DOCS_SERVERS=$(docs_runtime_packages 2>/dev/null) || DOCS_SERVERS=""
			for PACKAGE_NAME in mysql-server mysql-community-server percona-server-server redis-server redis valkey rabbitmq-server; do
				if package_installed "${PACKAGE_NAME}" && { [ -z "${DOCS_SERVERS}" ] || grep -qxF "${PACKAGE_NAME}" <<< "${DOCS_SERVERS}"; }; then
					printf '%s\n' "${PACKAGE_NAME}"
				fi
			done > "${DS_CONF_FILE}.apps.dependencies.bak.tmp"
			mv -f -- "${DS_CONF_FILE}.apps.dependencies.bak.tmp" "${DS_CONF_FILE}.apps.dependencies.bak"
			cp -pL -- "${DS_CONF_FILE}" "${DS_BACKUP_FILE}.tmp"
			# Version 4.0.2 changes a user's Docs without this snapshot. Docs gets its configuration back below, so that Apps takes its certificate over
			if [ -f "${DS_CONF_FILE}.ssl.bak" ] && [[ "$(docs_listen_address "${DS_CONF_FILE}")" == 127.0.0.1:* ]]; then
				cp -pL -- "${DS_CONF_FILE}.ssl.bak" "${DS_BACKUP_FILE}.tmp"
				# A removed Apps may leave its proxy configuration, and since then the user may have put another proxy before Docs
				if [ "${RESUME_PRODUCT_INSTALL}" = true ] || [ ! -e "/etc/openresty/conf.d/${package_sysname}-proxy.conf" ]; then
					OLD_RELEASE_CHANGED_DOCS=true
					# It may be the user's work too, when the uninstaller of version 4.0.2 removed the proxy configuration. The uninstallers keep this copy
					cp -pL -- "${DS_CONF_FILE}" "${DS_CONF_FILE}.unused"
					echo "Restoring the original configuration of ${DS_INSTALLED_PKG_NAME}, the current one is kept in ${DS_CONF_FILE}.unused"
				fi
			elif [ "${RESUME_PRODUCT_INSTALL}" = true ] && docs_moved_to_loopback; then
				expose_docs "${DS_BACKUP_FILE}.tmp"
				OLD_RELEASE_CHANGED_DOCS=true
			fi
			mv -f -- "${DS_BACKUP_FILE}.tmp" "${DS_BACKUP_FILE}"
			# A failed configuration of Apps in earlier releases stops a user's Docs too, and this run does not configure it
			systemctl list-unit-files 'ds-*.service' --state=enabled --no-legend | awk '{print $1}' | xargs -r systemctl start \
				|| warn "failed to start the services of ${DS_INSTALLED_PKG_NAME}; check their status manually."
		fi
		DOCS_RECONFIGURED=false
		trap finish_docs_install EXIT
		if [ "${RESUME_DOCS_INSTALL}" = true ] || [ "${OLD_RELEASE_CHANGED_DOCS}" = true ]; then
			systemctl stop "${product}-*.service" "${legacy_product}-*.service" >/dev/null 2>&1 || true
			RESUME_DOCS_INSTALL=true
			if ! restore_docs_configuration "${DS_CONF_FILE}" "${DS_INSTALLED_PKG_NAME}"; then
				# With a certificate that can be used the failure has another cause, so the backup stays for the next run
				{ [ "${OLD_RELEASE_CHANGED_DOCS}" = true ] && ! docs_certificate_valid "${DS_BACKUP_FILE}"; } || exit 1
				# An old backup may name a certificate that is gone, then the configuration that works now is the one to return to
				cp -pL -- "${DS_BACKUP_FILE}" "${DS_CONF_FILE}.unused"
				cp -pL -- "${DS_CONF_FILE}" "${DS_BACKUP_FILE}.tmp"
				expose_docs "${DS_BACKUP_FILE}.tmp"
				mv -f -- "${DS_BACKUP_FILE}.tmp" "${DS_BACKUP_FILE}"
				RESUME_DOCS_INSTALL=false
				warn "the original configuration of ${DS_INSTALLED_PKG_NAME} cannot be used, so it stays on plain HTTP as the previous run left it. The original one is kept in ${DS_CONF_FILE}.unused"
			fi
			restore_docs_data_access "${DS_CONF_FILE}" || exit 1
		fi
	fi
}

finish_docs_install() {
	local RESULT=$? RESTORE_FAILED=false
	if [ "${RESULT}" -ne 0 ] && [ "${DOCS_RECONFIGURED}" = true ]; then
		systemctl stop "${product}-*.service" "${legacy_product}-*.service" >/dev/null 2>&1 || true
		restore_docs_configuration "${DS_CONF_FILE}" "${DS_INSTALLED_PKG_NAME}" || RESTORE_FAILED=true
		restore_docs_data_access "${DS_CONF_FILE}" || RESTORE_FAILED=true
		if [ "${RESTORE_FAILED}" = true ]; then
			echo "Could not restore Docs after the failed Apps installation; original backups have been retained." >&2
		fi
	elif [ "${RESULT}" -eq 0 ]; then
		rm -f -- "${DS_CONF_FILE}.apps.install-pending" || RESULT=$?
	fi
	if declare -F finish_debian_install >/dev/null; then
		finish_debian_install
	fi
	exit "${RESULT}"
}

allow_docs_selinux_port() {
	command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled || return 0
	if ! command -v semanage >/dev/null 2>&1; then
		if ! is_rpm_host || ! ${package_manager} -y install policycoreutils-python-utils; then
			echo "Error: cannot install semanage to allow Docs port $1 in SELinux." >&2
			return 1
		fi
	fi
	if ! semanage port -a -t http_port_t -p tcp "$1" >/dev/null 2>&1 && \
		! semanage port -m -t http_port_t -p tcp "$1"; then
		echo "Error: cannot allow Docs port $1 in SELinux; Docs configuration has not been changed." >&2
		return 1
	fi
}

# Exits when the port that Docs has to move to is taken
require_free_docs_port() {
	local USED_PORT
	USED_PORT=$(get_used_ports "$1") || exit 1
	[ -n "${USED_PORT}" ] || return 0
	echo "Cannot move ${DS_INSTALLED_PKG_NAME} to port $1: already in use."
	echo "$RES_CHECK_PORTS"
	exit 1
}

# Waits up to 5 seconds until no process listens on the ports, as old nginx workers release them late: wait_for_free_ports <port>...
wait_for_free_ports() {
	local DEADLINE=$((SECONDS + 5))
	while [ -n "$(get_used_ports "$@")" ] && [ "${SECONDS}" -lt "${DEADLINE}" ]; do
		sleep 0.2
	done
}

# Prints the host name that a certificate is for, or the wildcard when the name behind it cannot be told: certificate_domain <certificate>
certificate_domain() {
	local NAMES WILDCARD HOST
	# The subject CN goes first, then SAN: certificates from modern CAs have no CN.
	NAMES="$({ openssl x509 -noout -subject -in "$1" 2>/dev/null | grep -oP 'CN\s*=\s*\K[^,/]+' || true
		openssl x509 -noout -ext subjectAltName -in "$1" 2>/dev/null | grep -oP 'DNS:\K[^, ]+' || true; } | awk '!seen[$0]++')"
	WILDCARD="$(grep -m1 '^\*\.' <<< "$NAMES" || true)"
	if [ -z "$WILDCARD" ]; then
		head -1 <<< "$NAMES"
		return 0
	fi
	# A wildcard does not tell which host serves Docs and its apex may be absent from DNS: take a covered name that resolves.
	for HOST in "$(hostname -f 2>/dev/null || true)" $(grep -v '^\*\.' <<< "$NAMES"); do
		[ -n "$HOST" ] || continue
		{ grep -qxF "$HOST" <<< "$NAMES" || grep -qxF "*.${HOST#*.}" <<< "$NAMES"; } || continue
		timeout 5 getent hosts "$HOST" >/dev/null 2>&1 || continue
		echo "$HOST"
		return 0
	done
	echo "$WILDCARD"
}

# Checks that a certificate and a key belong together; public keys are compared, so ECDSA certificates work too: certificate_matches_key <certificate> <key>
certificate_matches_key() {
	local PUBLIC_KEY
	[ -n "$1" ] && [ -n "$2" ] || return 1
	PUBLIC_KEY="$(openssl x509 -noout -pubkey -in "$1" 2>/dev/null)" || return 1
	[ -n "$PUBLIC_KEY" ] && [ "$PUBLIC_KEY" = "$(openssl pkey -pubout -passin pass: -in "$2" 2>/dev/null)" ]
}

# Checks that the certificate and the key in a Docs configuration can be used: docs_certificate_valid <config>
docs_certificate_valid() {
	certificate_matches_key "$(grep -oP '^\s*ssl_certificate\s+\K[^;]+' "$1" | head -1)" "$(grep -oP '^\s*ssl_certificate_key\s+\K[^;]+' "$1" | head -1)"
}

# Sets INHERIT_SSL_* to the certificate and the domain of a Docs that serves HTTPS, so that Apps takes over as the HTTPS front end
find_docs_certificate() {
	local CERT KEY DOMAIN LEFTOVER INTERNAL_PORTAL="" PROXY_CONF="/etc/openresty/conf.d/${package_sysname}-proxy.conf"
	grep -qE '^\s*listen\s+\S*:?443\b.*\bssl\b' "$DS_CONF_FILE" 2>/dev/null || return 0
	# On DEB /etc/openresty is a link that is removed with the openresty package, the folder behind it stays
	[ -e /etc/openresty ] || PROXY_CONF="/usr/local/openresty/nginx/conf/conf.d/${package_sysname}-proxy.conf"
	# A removed Apps leaves its proxy configuration behind. With HTTPS on port 443, which Docs holds again, OpenResty could not start; without this conflict it goes on as it was.
	if [ "${PRODUCT_INSTALLED}" != true ] && grep -qs ssl_certificate "${PROXY_CONF}"{,.save}; then
		{ grep -qsE '^\s*listen\s+(\S*:)?443\b' "${PROXY_CONF}"{,.save} && grep -qE '^\s*listen\s+(\S*:)?443\b' "$DS_CONF_FILE"; } || return 0
		for LEFTOVER in "${PROXY_CONF}.save" "${PROXY_CONF}"; do
			[ ! -f "${LEFTOVER}" ] || mv -fv -- "${LEFTOVER}" "${PROXY_CONF}.removed"
		done
	fi

	CERT="$(grep -oP '^\s*ssl_certificate\s+\K[^;]+' "$DS_CONF_FILE" | head -1)"
	KEY="$(grep -oP '^\s*ssl_certificate_key\s+\K[^;]+' "$DS_CONF_FILE" | head -1)"
	DOMAIN="$(grep -oP '^\s*server_name\s+\K\S+' "$DS_CONF_FILE" | grep -vE '^(_|localhost);?$|^\*\.' | head -1)"
	DOMAIN="${DOMAIN%;}"
	[ -n "$DOMAIN" ] || [ -z "$CERT" ] || DOMAIN="$(certificate_domain "$CERT")"
	if [[ "$DOMAIN" == \*.* ]]; then
		# No usable name: still inherit the certificate, the portal keeps its internal address.
		DOMAIN="${DOMAIN#\*.}"
		INTERNAL_PORTAL="true"
	fi

	if ! [[ "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]] || ! certificate_matches_key "$CERT" "$KEY"; then
		warn "${DS_INSTALLED_PKG_NAME} looks HTTPS-configured but its certificate could not be verified; leaving it untouched and installing ${product_name} on plain HTTP (port ${APP_PORT:-80})."
		return 0
	fi
	echo "${DS_INSTALLED_PKG_NAME} is serving HTTPS for ${DOMAIN}; ${product_name} will take over as the HTTPS front end with the same certificate."
	INHERIT_SSL_CERT="$CERT" INHERIT_SSL_KEY="$KEY" INHERIT_SSL_DOMAIN="$DOMAIN" INHERIT_SSL_INTERNAL_PORTAL="$INTERNAL_PORTAL"
	[ -z "$INTERNAL_PORTAL" ] || echo "Note: the host name behind the wildcard certificate cannot be determined, so ${product_name} keeps its internal portal address; run 'apps-ssl-setup -f <domain> <certificate> <key>' afterwards to set the portal domain used in e-mails."
}

# Leaves the HTTPS configuration of Docs as it is, so Apps gets no certificate
drop_docs_certificate() {
	INHERIT_SSL_DOMAIN="" INHERIT_SSL_CERT="" INHERIT_SSL_KEY="" INHERIT_SSL_INTERNAL_PORTAL=""
}

# Moves Docs to plain HTTP on a loopback port, because Apps serves HTTPS with its certificate now
switch_docs_to_http() {
	local NEW_PORT="${DS_PORT:-8083}" CONF_TEMPLATE="${DS_CONF_FILE}.tmpl" PORT_443_OWNER SECURE_LINK_SECRET CONFIG_ERROR=""
	# Docs may listen on this port itself: version 4.0.2 moves only its port 80 when it does not take the certificate over
	grep -qE "^\s*listen\s+(\S*:)?${NEW_PORT}\b" "$DS_CONF_FILE" || require_free_docs_port "$NEW_PORT"
	# Older ss may omit process names; active nginx is enough after cert/key validation.
	PORT_443_OWNER="$(ss -H -lntp 2>/dev/null | grep -E ':443\s' | grep -oP 'users:\(\("\K[^"]+' | head -1)"
	if { [ -n "$PORT_443_OWNER" ] && [ "$PORT_443_OWNER" != "nginx" ]; } || { [ -z "$PORT_443_OWNER" ] && ! systemctl is-active --quiet nginx 2>/dev/null; }; then
		warn "cannot confirm port 443 is held by ${DS_INSTALLED_PKG_NAME}'s nginx; leaving its HTTPS configuration untouched."
		drop_docs_certificate
		return 0
	fi
	SECURE_LINK_SECRET="$(grep -oP '(?<=secure_link_secret ).*(?=;)' "$DS_CONF_FILE" | head -1)"
	if [ ! -f "$CONF_TEMPLATE" ] || [ -z "$SECURE_LINK_SECRET" ]; then
		warn "cannot find ${CONF_TEMPLATE} or its secure_link_secret; leaving ${DS_INSTALLED_PKG_NAME}'s HTTPS configuration untouched."
		drop_docs_certificate
		return 0
	fi

	allow_docs_selinux_port "$NEW_PORT" || exit 1
	DOCS_RECONFIGURED=true
	echo "Switching ${DS_INSTALLED_PKG_NAME} to plain HTTP on 127.0.0.1:${NEW_PORT}; ${product_name} inherits its HTTPS certificate for ${INHERIT_SSL_DOMAIN}."
	cp -f -- "$CONF_TEMPLATE" "$DS_CONF_FILE"
	SECURE_LINK_SECRET="$(printf '%s' "$SECURE_LINK_SECRET" | tr -d '\r\n' | sed 's/^"\(.*\)"$/\1/; s/[\\&|]/\\&/g')"
	sed -e "s|^[[:space:]]*set[[:space:]]\+\$secure_link_secret[[:space:]]\+.*;|  set \$secure_link_secret \"${SECURE_LINK_SECRET}\";|" \
		-e "s|listen 0\.0\.0\.0:80;|listen 127.0.0.1:${NEW_PORT};|" \
		-e "s|listen \[::\]:80 default_server;|listen [::1]:${NEW_PORT};|" -i "$DS_CONF_FILE"
	# Avoid IPv6 binds on hosts without ::1.
	{ [ -f /proc/net/if_inet6 ] && ip -6 addr show lo 2>/dev/null | grep -q '::1'; } || sed -i '/listen \[::1\]:/d' "$DS_CONF_FILE"

	# Guard against template format drift that sed would silently miss.
	if grep -qE '^\s*listen\s+(0\.0\.0\.0|\[::\]):80\b' "$DS_CONF_FILE"; then
		CONFIG_ERROR="${CONF_TEMPLATE} didn't match the expected format"
	elif command -v nginx >/dev/null 2>&1 && ! nginx -t >/dev/null 2>&1; then
		CONFIG_ERROR="generated ${DS_CONF_FILE} failed nginx -t"
	fi
	if [ -n "$CONFIG_ERROR" ]; then
		echo "Error: ${CONFIG_ERROR}; restoring ${DS_INSTALLED_PKG_NAME}'s HTTPS configuration." >&2
		cp -f -- "${DS_CONF_FILE}.apps.bak" "$DS_CONF_FILE"
		drop_docs_certificate
		return 0
	fi
	systemctl restart nginx 2>/dev/null || warn "failed to restart nginx after switching ${DS_INSTALLED_PKG_NAME} to HTTP; check its status manually."
	wait_for_free_ports 80 443
}

# Moves Docs to another port when Apps needs the current one
move_docs_off_required_port() {
	local CURRENT_PORT NEW_PORT="${DS_PORT:-8083}"
	CURRENT_PORT="$(grep -oP '^\s*listen\s+(\S*:)?\K\d+' "$DS_CONF_FILE" 2>/dev/null | head -1)"
	# Only the ports that check_ports would report as busy.
	[ -n "$CURRENT_PORT" ] && printf '%s\n' "${PRODUCT_PORTS[@]}" "${DEPENDENCY_PORTS[@]}" | grep -qxF "$CURRENT_PORT" || return 0

	[ "$NEW_PORT" != "$CURRENT_PORT" ] || die "cannot move ${DS_INSTALLED_PKG_NAME} off port ${CURRENT_PORT}: DS_PORT is set to the same port. Set the DS_PORT environment variable to another port."
	require_free_docs_port "$NEW_PORT"
	allow_docs_selinux_port "$NEW_PORT" || exit 1
	echo "${DS_INSTALLED_PKG_NAME} is using port ${CURRENT_PORT}, required by ${product_name}. Switching it to port ${NEW_PORT}."
	DOCS_RECONFIGURED=true
	sed -i -E "s/(^[[:space:]]*listen[[:space:]]+(\S*:)?)${CURRENT_PORT}([[:space:];])/\1${NEW_PORT}\3/" "$DS_CONF_FILE"
	systemctl restart nginx 2>/dev/null || warn "failed to restart nginx after moving ${DS_INSTALLED_PKG_NAME} to port ${NEW_PORT}; check its status manually."
	wait_for_free_ports "$CURRENT_PORT"
}

# Prints the IPv4 address with the port that a Docs configuration listens on: docs_listen_address <config>
docs_listen_address() {
	sed -nE 's/^[[:space:]]*listen[[:space:]]+([0-9.]+:[0-9]+)[[:space:];].*/\1/p' "$1" | head -1
}

# Prints the answer that debconf has to a question, or nothing: get_debconf_answer <question>
get_debconf_answer() {
    debconf-communicate 2>/dev/null <<< "GET $1" | awk '$1 == 0 { sub(/^0 ?/, ""); print }'
}

# Prints the address that the answers of the Docs DEB keep. Apps changes a user's address only in the file when it moves Docs to loopback
docs_debconf_address() {
	get_debconf_answer "${DS_COMMON_NAME:-onlyoffice}/listenaddress"
}

# Checks that a configuration of Apps moved Docs to loopback, which an RPM does not show
docs_moved_to_loopback() {
	local LISTEN_ADDRESS
	LISTEN_ADDRESS=$(docs_listen_address "${DS_CONF_FILE}")
	! is_rpm_host && [[ "${LISTEN_ADDRESS}" == 127.0.0.1:* ]] && [ "$(docs_debconf_address)" = "0.0.0.0:${LISTEN_ADDRESS##*:}" ]
}

# Makes a Docs configuration listen on all the addresses instead of the loopback ones: expose_docs <config>
expose_docs() {
	sed -i -E 's/(^[[:space:]]*listen[[:space:]]+)127\.0\.0\.1:/\10.0.0.0:/; s/(^[[:space:]]*listen[[:space:]]+)\[::1\]:/\1[::]:/' "$1"
}

# Keeps the new address in the answers of the Docs package, which its next update applies
save_docs_listen_address() {
	local LISTEN_ADDRESS
	! is_rpm_host && [ "${DOCS_RECONFIGURED}" = true ] || return 0
	LISTEN_ADDRESS=$(docs_listen_address "${DS_CONF_FILE}")
	[ -z "${LISTEN_ADDRESS}" ] || set_debconf "${DS_INSTALLED_PKG_NAME}" "${DS_COMMON_NAME:-onlyoffice}/listenaddress" string "${LISTEN_ADDRESS}" || exit 1
}

# The default sites of nginx, as <name in the backup file>:<file>
NGINX_DEFAULT_CONFIGS=(main:/etc/nginx/nginx.conf site:/etc/nginx/sites-enabled/default default:/etc/nginx/conf.d/default.conf)

# Saves the default sites of nginx, which restore_docs_configuration puts back
save_nginx_defaults() {
	local NGINX_CONFIG NGINX_FILE BACKUP_FILE
	for NGINX_CONFIG in "${NGINX_DEFAULT_CONFIGS[@]}"; do
		NGINX_FILE="${NGINX_CONFIG#*:}"
		[ -e "${NGINX_FILE}" ] || continue
		[[ "${NGINX_CONFIG}" != main:* ]] || grep -q "server {" "${NGINX_FILE}" || continue
		BACKUP_FILE="${DS_CONF_FILE}.apps.nginx-${NGINX_CONFIG%%:*}.bak"
		if [ ! -e "${BACKUP_FILE}" ] && [ ! -L "${BACKUP_FILE}" ]; then
			cp -a -- "${NGINX_FILE}" "${BACKUP_FILE}.tmp"
			mv -f -- "${BACKUP_FILE}.tmp" "${BACKUP_FILE}"
		fi
	done
}

# Removes the default server block from nginx.conf without dropping the include of conf.d (Bug 81918)
remove_nginx_default_server() {
	awk '/^[[:space:]]*server[[:space:]]*\{/&&!done{done=1;d=1;next}d{d+=gsub(/\{/,"{")-gsub(/\}/,"}");if(d<=0)d=0;next}1' \
		/etc/nginx/nginx.conf > /etc/nginx/nginx.conf.tmp && mv -f /etc/nginx/nginx.conf.tmp /etc/nginx/nginx.conf
}

# Takes a default site away, for a preserved Docs save_nginx_defaults has its copy: disable_nginx_site <file> <new name>
disable_nginx_site() {
	[ -e "$1" ] || return 0
	if [ -n "${DS_INSTALLED_PKG_NAME:-}" ]; then
		rm -f -- "$1"
	else
		mv -f "$1" "$2"
	fi
}

# Frees port 80 from the default sites of nginx, which an interrupted installation leaves too
disable_nginx_defaults() {
	[ -e /etc/nginx/sites-enabled/default ] || [ -e /etc/nginx/conf.d/default.conf ] || grep -qs "server {" /etc/nginx/nginx.conf || return 0
	DOCS_RECONFIGURED=true
	disable_nginx_site /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.disabled
	if grep -qs "server {" /etc/nginx/nginx.conf; then
		[ -n "${DS_INSTALLED_PKG_NAME:-}" ] || [ -f /etc/nginx/nginx.conf.bak ] || cp -f /etc/nginx/nginx.conf /etc/nginx/nginx.conf.bak
		remove_nginx_default_server
	fi
	disable_nginx_site /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled

	echo "Note: nginx default site disabled to free port ${APP_PORT:-80}."
	if systemctl is-active --quiet nginx 2>/dev/null; then
		systemctl reload nginx 2>/dev/null || warn "failed to reload nginx after disabling its default site; check its status manually."
	fi
	wait_for_free_ports "${APP_PORT:-80}"
}

# Moves the installed Docs off the ports that Apps needs before check_ports looks at them; Apps inherits its HTTPS certificate when possible
prepare_docs_nginx() {
	# Exported, so that the package scripts get these settings too.
	export INHERIT_SSL_DOMAIN="" INHERIT_SSL_CERT="" INHERIT_SSL_KEY="" INHERIT_SSL_INTERNAL_PORTAL=""
	if [ -n "${DS_INSTALLED_PKG_NAME:-}" ]; then
		find_docs_certificate
		[ -z "$INHERIT_SSL_DOMAIN" ] || switch_docs_to_http
		[ -n "$INHERIT_SSL_DOMAIN" ] || move_docs_off_required_port
		save_docs_listen_address
		save_nginx_defaults
	fi
	disable_nginx_defaults
}

restore_docs_configuration() (
    # Keep the trap and helpers local. Callers handle failure explicitly,
    # so every fallible step must be checked without relying on errexit.
    local DS_CONF_FILE="${1}"
    local DS_BACKUP_FILE="${DS_CONF_FILE}.apps.bak"
    local WORK DS_CERTIFICATE DS_CERT_NAME DS_RENEWAL_FILE NGINX_CONFIG I APP_UNITS
    local OPENRESTY_ACTIVE=false OPENRESTY_ENABLED=false NGINX_ACTIVE=false
    local SERVICES_CHANGED=false ENABLEMENT_CHANGED=false
    local DEBCONF_PACKAGE="${2:-}" DS_LISTEN_ADDRESS=""
    local -a TARGETS=("${DS_CONF_FILE}") SOURCES=() TOUCHED=()
    local -a ACTIVE_APP_SERVICES=()

    WORK=$(mktemp -d "${DS_CONF_FILE}.apps.restore.XXXXXX") || return 1
    finish_restore() {
        local RESULT=$? INDEX ROLLBACK_FAILED=false
        if [ "${RESULT}" -ne 0 ]; then
            for ((INDEX=${#TOUCHED[@]}-1; INDEX>=0; INDEX--)); do
                I=${TOUCHED[INDEX]}
                if [ -e "${WORK}/before.${I}" ] || [ -L "${WORK}/before.${I}" ]; then
                    mv -f -- "${WORK}/before.${I}" "${TARGETS[I]}" || ROLLBACK_FAILED=true
                else
                    rm -f -- "${TARGETS[I]}" || ROLLBACK_FAILED=true
                fi
            done
            if [ "${SERVICES_CHANGED}" = true ]; then
                if [ "${NGINX_ACTIVE}" = true ]; then
                    systemctl restart nginx || ROLLBACK_FAILED=true
                else
                    systemctl stop nginx || ROLLBACK_FAILED=true
                fi
                if [ "${ENABLEMENT_CHANGED}" = true ]; then
                    systemctl enable openresty || ROLLBACK_FAILED=true
                fi
                if [ "${OPENRESTY_ACTIVE}" = true ]; then
                    systemctl start openresty || ROLLBACK_FAILED=true
                fi
                if [ "${#ACTIVE_APP_SERVICES[@]}" -gt 0 ]; then
                    systemctl start "${ACTIVE_APP_SERVICES[@]}" || ROLLBACK_FAILED=true
                fi
            fi
            echo "Docs restoration failed; original backups have been retained for retry." >&2
        fi
        for I in "${!TARGETS[@]}"; do
            rm -f -- "${TARGETS[I]}.apps.tmp" || true
        done
        if [ "${ROLLBACK_FAILED}" = true ]; then
            echo "Rollback incomplete. Recovery files are in ${WORK}; check nginx and openresty before retrying." >&2
        else
            rm -rf -- "${WORK}"
        fi
        return "${RESULT}"
    }
    trap finish_restore EXIT

    [ -f "${DS_BACKUP_FILE}" ] || DS_BACKUP_FILE="${DS_CONF_FILE}.ssl.bak"
    if [ -f "${DS_BACKUP_FILE}" ]; then
        cp -pL -- "${DS_BACKUP_FILE}" "${WORK}/standalone.conf" || exit 1
    elif [ -f "${DS_CONF_FILE}" ] \
        && [ "$(grep -vE '^[[:space:]]*#' "${DS_CONF_FILE}" | grep -oE '\bserver[[:space:]]*\{' | wc -l)" -eq 1 ] \
        && grep -qE '^[[:space:]]*listen[[:space:]]+(127\.0\.0\.1|0\.0\.0\.0):[0-9]+([[:space:]]+default_server)?[[:space:]]*;' "${DS_CONF_FILE}" \
        && ! grep -qE '^[[:space:]]*(ssl_certificate|listen[[:space:]].*[[:space:]]ssl)' "${DS_CONF_FILE}"; then
        # Fresh installations have no snapshot; expose the existing HTTP listener without changing its port.
        cp -pL -- "${DS_CONF_FILE}" "${WORK}/standalone.conf" || exit 1
        expose_docs "${WORK}/standalone.conf" || exit 1
    else
        echo "Cannot keep Docs automatically: no original configuration was saved and the current configuration is not a standard HTTP setup." >&2
        exit 1
    fi
    DS_LISTEN_ADDRESS=$(docs_listen_address "${WORK}/standalone.conf")
    SOURCES+=("${WORK}/standalone.conf")

    for NGINX_CONFIG in "${NGINX_DEFAULT_CONFIGS[@]}"; do
        DS_BACKUP_FILE="${DS_CONF_FILE}.apps.nginx-${NGINX_CONFIG%%:*}.bak"
        if [ -e "${DS_BACKUP_FILE}" ] || [ -L "${DS_BACKUP_FILE}" ]; then
            TARGETS+=("${NGINX_CONFIG#*:}")
            SOURCES+=("${DS_BACKUP_FILE}")
        fi
    done

    DS_CERTIFICATE="$(grep -oP '^\s*ssl_certificate\s+\K[^;]+' "${WORK}/standalone.conf" | head -1 || true)"
    if [[ "${DS_CERTIFICATE}" == /etc/letsencrypt/live/*/fullchain.pem ]]; then
        DS_CERT_NAME="$(basename "$(dirname "${DS_CERTIFICATE}")")" || exit 1
        DS_RENEWAL_FILE="/etc/letsencrypt/renewal/${DS_CERT_NAME}.conf"
        DS_BACKUP_FILE="${DS_CONF_FILE}.apps.${DS_CERT_NAME}.conf.bak"
        if [ -f "${DS_BACKUP_FILE}" ]; then
            for DS_RENEWAL_FILE in /etc/cron.d/letsencrypt /usr/bin/letsencrypt_cron.sh "${DS_RENEWAL_FILE}"; do
                DS_BACKUP_FILE="${DS_CONF_FILE}.apps.$(basename "${DS_RENEWAL_FILE}").bak" || exit 1
                if [ -f "${DS_BACKUP_FILE}" ]; then
                    TARGETS+=("${DS_RENEWAL_FILE}")
                    SOURCES+=("${DS_BACKUP_FILE}")
                fi
            done
        elif grep -qE '/var/www/onlyoffice/(apps|docspace)' "${DS_RENEWAL_FILE}" 2>/dev/null; then
            echo "No original renewal configuration for ${DS_CERT_NAME}. Restore it manually before removing Apps or if Apps stays uninstalled." >&2
            # Version 4.0.2 saves no copy; an installation goes on, as Apps takes the renewal over again
            [ "${RESUME_DOCS_INSTALL:-false}" = true ] || exit 1
        fi
    fi

    # Remove Apps renewal jobs with the same rollback protection as the configs.
    TARGETS+=("/etc/cron.weekly/${product}-renew-letsencrypt" "/etc/cron.weekly/${legacy_product}-renew-letsencrypt"
        /etc/letsencrypt/renewal-hooks/deploy/onlyoffice-apps-openresty)
    SOURCES+=("" "" "")

    # Prepare the complete rollback set before changing any live file.
    for I in "${!TARGETS[@]}"; do
        if [ -e "${TARGETS[I]}" ] || [ -L "${TARGETS[I]}" ]; then
            cp -a -- "${TARGETS[I]}" "${WORK}/before.${I}" || exit 1
        fi
        [ -n "${SOURCES[I]}" ] || continue
        if [ -L "${SOURCES[I]}" ]; then
            cp -a -- "${SOURCES[I]}" "${TARGETS[I]}.apps.tmp" || exit 1
        else
            cp -pL -- "${SOURCES[I]}" "${TARGETS[I]}.apps.tmp" || exit 1
        fi
    done
    systemctl is-active --quiet nginx && NGINX_ACTIVE=true
    systemctl is-active --quiet openresty && OPENRESTY_ACTIVE=true
    systemctl is-enabled --quiet openresty && OPENRESTY_ENABLED=true
    APP_UNITS=$(systemctl list-units --type=service --state=active,activating,reloading \
        --no-legend --plain --full --no-pager "${product}-*.service" "${legacy_product}-*.service") || exit 1
    mapfile -t ACTIVE_APP_SERVICES < <(awk 'NF {print $1}' <<< "${APP_UNITS}")

    for I in "${!TARGETS[@]}"; do
        TOUCHED+=("${I}")
        if [ -n "${SOURCES[I]}" ]; then
            mv -f -- "${TARGETS[I]}.apps.tmp" "${TARGETS[I]}" || exit 1
        else
            rm -f -- "${TARGETS[I]}" || exit 1
        fi
    done
    nginx -t || exit 1
    SERVICES_CHANGED=true
    # Apps may still own the original Docs port (for example, identity on 8080).
    if [ "${#ACTIVE_APP_SERVICES[@]}" -gt 0 ]; then
        systemctl stop "${ACTIVE_APP_SERVICES[@]}" || exit 1
    fi
    if [ "${OPENRESTY_ACTIVE}" = true ]; then
        systemctl stop openresty || exit 1
    fi
    systemctl restart nginx || exit 1
    if [ "${OPENRESTY_ENABLED}" = true ]; then
        ENABLEMENT_CHANGED=true
        systemctl disable openresty || exit 1
    fi
    if [ -n "${DS_LISTEN_ADDRESS}" ] && ! is_rpm_host; then
        printf 'SET %s/listenaddress %s\n' "${DS_COMMON_NAME:-onlyoffice}" "${DS_LISTEN_ADDRESS}" \
            | debconf-communicate "${DEBCONF_PACKAGE}" >/dev/null || exit 1
    fi
    exit 0
)

# Creates the data folder of Docs if it is missing, as the removal of the Apps packages deletes it when it is empty
create_docs_data_dir() {
    local DATA_DIR="/var/www/${package_sysname}/Data"
    [ -d "${DATA_DIR}" ] || { mkdir -p -- "${DATA_DIR}" && chmod 755 "${DATA_DIR}" && chown ds:ds "${DATA_DIR}"; }
}

restore_docs_data_access() {
    local BACKUP="$1.apps.data-group.bak" DATA_GROUP DATA_UID DATA_GID DATA_MODE
    local DATA_DIR="/var/www/${package_sysname}/Data"
    if [ -f "$1.apps.data-access.bak" ]; then
        read -r DATA_UID DATA_GID DATA_MODE < "$1.apps.data-access.bak" || return 1
        # Package removal may delete the shared directory when it is empty.
        mkdir -p -- "${DATA_DIR}" || return 1
        chown "${DATA_UID}:${DATA_GID}" "${DATA_DIR}" || return 1
        chmod "${DATA_MODE}" "${DATA_DIR}" || return 1
    else
        create_docs_data_dir || return 1
    fi
    if [ -f "${BACKUP}" ]; then
        while IFS= read -r DATA_GROUP; do
            if id "${package_sysname}" >/dev/null 2>&1 && id -nG "${package_sysname}" | tr ' ' '\n' | grep -qxF "${DATA_GROUP}"; then
                gpasswd -d "${package_sysname}" "${DATA_GROUP}" || return 1
            fi
        done < "${BACKUP}"
    fi
}

# Prints the installed packages that own a file; dpkg may list a usr-merged file under the other path, and a replaced program shows as "(deleted)"
docs_file_owner() {
	local FILE_PATH="${1% (deleted)}" CANDIDATE OWNERS
	[ -n "${FILE_PATH}" ] || return 1
	for CANDIDATE in "${FILE_PATH}" "${FILE_PATH#/usr}" "/usr${FILE_PATH}"; do
		if ! is_rpm_host; then
			OWNERS=$(dpkg-query -S "${CANDIDATE}" 2>/dev/null | grep -v '^diversion ' | sed 's/: .*//' | tr ',' '\n' | sed 's/^ *//') || true
		else
			# rpm prints "not owned" to stdout, so only a successful query is used
			OWNERS=$(rpm -qf --qf '%{NAME}\n' "${CANDIDATE}" 2>/dev/null) || OWNERS=""
		fi
		if [ -n "${OWNERS}" ]; then
			printf '%s\n' "${OWNERS}"
			return 0
		fi
	done
	return 1
}

# Prints the installed packages built from the same source as the packages read from stdin, so split packages and modules keep one version
docs_source_siblings() {
	awk -F'\t' 'NR == FNR {wanted[$1] = 1; next} {name = $1; sub(/:.*/, "", name); source[$1] = $2; if (wanted[name] || wanted[$1]) keep[$2] = 1}
		END {for (package in source) if (keep[source[package]]) print package}' - <(printf '%s\n' "${DOCS_PACKAGE_SOURCES}")
}

# Prints a value (dot path) of the Docs configuration as Docs reads it: local.json over production-linux.json over default.json
docs_config_value() {
	local CONFIG_FILE VALUE
	for CONFIG_FILE in local.json production-linux.json default.json; do
		[ -f "${DOCS_CONFIG_DIR}/${CONFIG_FILE}" ] || continue
		VALUE=$("${DOCS_JSON_BIN}" -q -f "${DOCS_CONFIG_DIR}/${CONFIG_FILE}" "$1" 2>/dev/null) || true
		if [ -n "${VALUE}" ]; then
			printf '%s\n' "${VALUE}"
			return 0
		fi
	done
}

# Prints the packages that the preserved Docs runs on, worked out again on every run, so packages Apps installed itself (Node.js, MySQL, ffmpeg) are never frozen:
# the Docs package, its direct dependencies that run a service (nginx) and the local servers its configuration points at, each with its source siblings
docs_runtime_packages() {
	local DS_PACKAGE="${DS_INSTALLED_PKG_NAME:-}" DOCS_CONFIG_DIR="/etc/${package_sysname}/documentserver" DOCS_JSON_BIN="/var/www/${package_sysname}/documentserver/npm/json"
	local DOCS_PACKAGE_SOURCES DEPENDENCIES=() GROUP=() SERVICE_PACKAGES=() ENDPOINTS=() LISTENERS DEPENDENCY PACKAGE_NAME UNIT MAIN_PID
	local ENDPOINT HOST PORT DEFAULT_PORT PID PIDS OWNERS SQL_TYPE QUEUE_URL
	[ -n "${DS_PACKAGE}" ] && [ -x "${DOCS_JSON_BIN}" ] || return 1
	LISTENERS=$(ss -Hltnp 2>/dev/null) || return 1
	# Installed packages with their sources, read once
	if ! is_rpm_host; then
		DOCS_PACKAGE_SOURCES=$(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\t${source:Package}\n' | awk -F'\t' -v OFS='\t' '$1 == "installed" {print $2, $3}')
	else
		DOCS_PACKAGE_SOURCES=$(rpm -qa --qf '%{NAME}\t%{SOURCERPM}\n') || return 1
	fi
	# Without the package database every group would come out empty, so the caller has to fall back instead
	grep -q "^${DS_PACKAGE}"$'\t' <<< "${DOCS_PACKAGE_SOURCES}" || return 1

	# Direct dependencies of Docs as installed; of the alternatives (postgresql-client | mysql-client) only the first installed one counts
	if ! is_rpm_host; then
		mapfile -t DEPENDENCIES < <(dpkg-query -W -f='${Depends},${Pre-Depends}\n' "${DS_PACKAGE}" | tr ',' '\n' | sed -E 's/\([^)]*\)//g; s/:[a-z0-9-]+//g; s/[[:space:]]//g' | grep . \
			| awk -F'\t' 'NR == FNR {name = $2; sub(/:.*/, "", name); installed[name] = $2; n = split($3, provides, /, */); for (i = 1; i <= n; i++) {sub(/ .*/, "", provides[i]); if (!(provides[i] in provider)) provider[provides[i]] = $2}; next}
				{n = split($0, alternatives, "|"); for (i = 1; i <= n; i++) {if (alternatives[i] in installed) {print installed[alternatives[i]]; break} if (alternatives[i] in provider) {print provider[alternatives[i]]; break}}}' \
				<(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\t${Provides}\n' | grep '^installed') - | sort -u)
	else
		mapfile -t DEPENDENCIES < <(rpm -q --requires "${DS_PACKAGE}" | grep -v '^rpmlib(' | awk '{print $1}' | sort -u \
			| xargs -r rpm -q --whatprovides --qf '%{NAME}\n' 2>/dev/null | grep -v ' ' | sort -u)
	fi
	# A dependency counts when a package of its source has an enabled daemon (not a one-shot job) or a service listening on TCP, as nginx has through nginx-common or nginx-core
	for DEPENDENCY in "${DEPENDENCIES[@]}"; do
		mapfile -t GROUP < <(printf '%s\n' "${DEPENDENCY}" | docs_source_siblings)
		for PACKAGE_NAME in "${GROUP[@]}"; do
			while read -r UNIT; do
				MAIN_PID=$(systemctl show -p MainPID --value "${UNIT}" 2>/dev/null) || MAIN_PID=0
				if { [ "$(systemctl is-enabled "${UNIT}" 2>/dev/null)" = enabled ] && [ "$(systemctl show -p Type --value "${UNIT}" 2>/dev/null)" != oneshot ]; } \
					|| { [ "${MAIN_PID:-0}" != 0 ] && grep -q "pid=${MAIN_PID}," <<< "${LISTENERS}"; }; then
					SERVICE_PACKAGES+=("${GROUP[@]}")
					continue 3
				fi
			done < <({ if is_rpm_host; then rpm -ql "${PACKAGE_NAME}"; else dpkg-query -L "${PACKAGE_NAME}"; fi; } 2>/dev/null \
				| sed -n 's|^.*/systemd/system/\([^/@]*\.service\)$|\1|p')
		done
	done

	# Servers from the Docs configuration as host|port|default port: the database, the message queue and Redis when editor data is kept there
	SQL_TYPE=$(docs_config_value services.CoAuthoring.sql.type)
	case "${SQL_TYPE:-postgres}" in mysql|mariadb) DEFAULT_PORT=3306 ;; mssql) DEFAULT_PORT=1433 ;; oracle) DEFAULT_PORT=1521 ;; dameng) DEFAULT_PORT=5236 ;; *) DEFAULT_PORT=5432 ;; esac
	ENDPOINTS+=("$(docs_config_value services.CoAuthoring.sql.dbHost)|$(docs_config_value services.CoAuthoring.sql.dbPort)|${DEFAULT_PORT}")
	if [ "$(docs_config_value queue.type)" = activemq ]; then
		ENDPOINTS+=("$(docs_config_value activemq.connectOptions.host)|$(docs_config_value activemq.connectOptions.port)|5672")
	else
		QUEUE_URL=$(docs_config_value rabbitmq.url)
		DEFAULT_PORT=5672
		[ "${QUEUE_URL%%://*}" != amqps ] || DEFAULT_PORT=5671
		QUEUE_URL=${QUEUE_URL#*://}
		QUEUE_URL=${QUEUE_URL%%[/?#]*}
		QUEUE_URL=${QUEUE_URL##*@}
		PORT=""
		if [[ "${QUEUE_URL}" == \[* ]]; then
			HOST=${QUEUE_URL%%]*}
			HOST=${HOST#[}
			QUEUE_URL=${QUEUE_URL#*]}
		else
			HOST=${QUEUE_URL%%:*}
		fi
		[[ "${QUEUE_URL}" != *:* ]] || PORT=${QUEUE_URL##*:}
		ENDPOINTS+=("${HOST}|${PORT}|${DEFAULT_PORT}")
	fi
	if printf '%s\n' "$(docs_config_value services.CoAuthoring.server.editorDataStorage)" "$(docs_config_value services.CoAuthoring.server.editorStatStorage)" | grep -qx editorDataRedis; then
		ENDPOINTS+=("$(docs_config_value services.CoAuthoring.redis.host)|$(docs_config_value services.CoAuthoring.redis.port)|6379")
	fi

	# A local server is known by its listener: the package of its program and the package of its systemd unit (beam.smp from erlang, rabbitmq-server);
	# a server whose packages cannot be told makes the caller fall back to the full list
	for ENDPOINT in "${ENDPOINTS[@]}"; do
		IFS='|' read -r HOST PORT DEFAULT_PORT <<< "${ENDPOINT}"
		[[ "${PORT}" =~ ^[0-9]+$ ]] || PORT=${DEFAULT_PORT}
		docs_host_is_local "${HOST}" || continue
		PIDS=$(ss -Hltnp "sport = :${PORT}" 2>/dev/null | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u)
		if [ -z "${PIDS}" ]; then
			echo "Docs uses ${HOST:-localhost}:${PORT}, but nothing listens there, so the packages of that server cannot be found." >&2
			return 1
		fi
		for PID in ${PIDS}; do
			UNIT=$(ps -o unit= -p "${PID}" 2>/dev/null | xargs)
			OWNERS=$(docs_file_owner "$(readlink "/proc/${PID}/exe")") || OWNERS=""
			# Both the program and its service unit need a package (beam.smp is erlang, the unit is rabbitmq-server), otherwise the caller falls back
			if [ -n "${OWNERS}" ] && [[ "${UNIT}" == *.service ]]; then
				OWNERS+=$'\n'$(docs_file_owner "$(systemctl show -p FragmentPath --value "${UNIT}" 2>/dev/null)") || OWNERS=""
			fi
			if [ -z "${OWNERS}" ]; then
				echo "Docs uses ${HOST:-localhost}:${PORT}, but the packages of its server (process ${PID}, unit ${UNIT:-none}) cannot be found." >&2
				return 1
			fi
			mapfile -t -O "${#SERVICE_PACKAGES[@]}" SERVICE_PACKAGES <<< "${OWNERS}"
		done
	done

	printf '%s\n' "${DS_PACKAGE}" "${SERVICE_PACKAGES[@]}" | grep . | docs_source_siblings | sort -u
}

# Prints every installed server that Docs can use with its dependencies, for a host where docs_runtime_packages cannot tell the right ones
docs_related_packages() {
	local PACKAGES DEPENDENCIES
	if is_rpm_host; then
		mapfile -t PACKAGES < <(rpm -qa --qf '%{NAME}\n' \
			| grep -E "^${package_sysname}-documentserver(-de|-ee)?$|^(nginx|mysql|postgresql|redis|valkey|rabbitmq|erlang)(-|$)")
	else
		mapfile -t PACKAGES < <(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\n' | awk '$1 == "installed" {print $2}' \
			| grep -E "^${package_sysname}-documentserver(-de|-ee)?(:|$)|^percona-server-(server|client|common)(:|$)|^(nginx|mysql|postgresql|redis|valkey|rabbitmq|erlang)(-|:|$)")
	fi
	[ "${#PACKAGES[@]}" -gt 0 ] || return 1

	if ! is_rpm_host; then
		DEPENDENCIES=$(apt-cache depends --installed --recurse --no-recommends --no-suggests \
			--no-conflicts --no-breaks --no-replaces --no-enhances "${PACKAGES[@]}") || return 1
		DEPENDENCIES=$(awk '/^[^[:space:]<]/ {print $1}' <<< "${DEPENDENCIES}")
	# DNF 4 and 5 use different options for resolving installed dependencies.
	elif dnf repoquery --help | grep -q -- --providers-of; then
		DEPENDENCIES=$(dnf -q --disablerepo='*' repoquery --installed --providers-of=requires --recursive --qf '%{name}' "${PACKAGES[@]}") || return 1
	else
		DEPENDENCIES=$(dnf -q --disablerepo='*' repoquery --installed --requires --resolve --recursive --qf '%{name}' "${PACKAGES[@]}") || return 1
	fi
	printf '%s\n' "${PACKAGES[@]}" "${DEPENDENCIES}" | grep . | sort -u
}

# Sets PRESERVE_DOCS to true on a host that had Docs before Apps, and DOCS_RUNTIME_PACKAGES to the packages that must keep their versions there
detect_preserved_docs() {
	local PACKAGE_LIST
	PRESERVE_DOCS=false
	DOCS_RUNTIME_PACKAGES=()
	[ -f "${DS_CONF_FILE}.apps.bak" ] || [ -f "${DS_CONF_FILE}.ssl.bak" ] || return 0
	PRESERVE_DOCS=true

	# Only what Docs runs on now is kept, so packages Apps installed itself (Node.js, MySQL, ffmpeg) are still upgraded
	PACKAGE_LIST=$(docs_runtime_packages) || PACKAGE_LIST=""
	if [ -z "${PACKAGE_LIST}" ]; then
		warn "the packages Docs runs on could not be determined, so every installed Docs-related server and its dependencies are kept."
		PACKAGE_LIST=$(docs_related_packages) || die "cannot preserve Docs dependencies: no matching installed packages found. Check the saved Docs state before retrying."
	fi
	mapfile -t DOCS_RUNTIME_PACKAGES <<< "${PACKAGE_LIST}"
	echo "Docs packages kept at their installed versions: ${DOCS_RUNTIME_PACKAGES[*]}"
}
