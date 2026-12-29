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


set -e

# The entry scripts of earlier releases do not load all the shared helpers
declare -F limit_rabbitmq_to_loopback >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

print_title "CHECK PORTS"

get_required_ports() {
	install_ss

	# Use the same port sets when relocating Docs and checking for conflicts.
	PRODUCT_PORTS=(
		"${APP_PORT:-80}" 5000 5001 5003 5004 5005 5006 5007 5009 5010 5011 5012 5013 5014 5015
		5027 5032 5033 5034 5075 5099 5100 5124 5157 5158
		8080 8081 8092 8888 9090 9834 9837 9999
	)
	DEPENDENCY_PORTS=()
	add_dependency_port() {
		local PORT="$1" PACKAGE_NAME INSTALLED_NAME
		shift
		for PACKAGE_NAME in "$@"; do
			if INSTALLED_NAME=$(dependency_installed "${PACKAGE_NAME}"); then
				echo "${INSTALLED_NAME} $RES_APP_INSTALLED"
				return 0
			fi
		done
		DEPENDENCY_PORTS+=("${PORT}")
	}

	add_dependency_port "${MYSQL_SERVER_PORT:-3306}" mysql-server mysql-community-server percona-server-server
	add_dependency_port "${ELK_PORT:-9200}" opensearch

	if [ "$DOCUMENT_SERVER_INSTALLED" != "true" ]; then
		DEPENDENCY_PORTS+=("${DS_PORT:-8083}" 8000)
		# Debian and RPM distros use different PostgreSQL server package names.
		if is_rpm_host; then
			add_dependency_port 5432 postgresql-server
		else
			add_dependency_port 5432 postgresql 'postgresql-[0-9]*'
		fi
		add_dependency_port "${RABBITMQ_PORT:-5672}" rabbitmq-server
		add_dependency_port "${REDIS_PORT:-6379}" redis-server "${REDIS_PACKAGE:-redis}"
	fi

	if [ "${INSTALL_FLUENT_BIT}" = "true" ]; then
		add_dependency_port 5601 opensearch-dashboards
	fi
}

check_ports() {
	local REQUIRED_PORTS USED_PORTS
	# Claim 443 only when taking over an inherited certificate.
	[ -n "$INHERIT_SSL_DOMAIN" ] && PRODUCT_PORTS+=(443)

	mapfile -t REQUIRED_PORTS < <(printf "%s\n" "${PRODUCT_PORTS[@]}" "${DEPENDENCY_PORTS[@]}" | grep -xE '[0-9]+' | sort -n -u)
	USED_PORTS=$(get_used_ports "${REQUIRED_PORTS[@]}")
	if [ -n "$USED_PORTS" ]; then
		echo "The following TCP ports are already in use: $USED_PORTS"
		echo "$RES_CHECK_PORTS"
		exit 1
	fi
}

# Moves Docs off the ports that Apps needs and checks that they are free; an update of an installed Apps skips it, as Apps itself listens on them
claim_required_ports() {
	[ "${UPDATE}" != "true" ] || [ "${PRODUCT_INSTALLED}" = "false" ] || [ "${RESUME_DOCS_INSTALL}" = "true" ] || return 0
	get_required_ports
	prepare_docs_nginx
	check_ports
	# Product configuration may adjust the Docs binding after these checks.
	DOCS_RECONFIGURED=true
}
