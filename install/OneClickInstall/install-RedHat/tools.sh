#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2026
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

check_hardware () {
	local DISK_REQUIREMENTS=40960
	local MEMORY_REQUIREMENTS=8000
	local CORE_REQUIREMENTS=4

	AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
	TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
	CPU_CORES_NUMBER=$(nproc --all)

	local requirements_not_met=""

	if (( AVAILABLE_DISK_SPACE < DISK_REQUIREMENTS )); then
		requirements_not_met="${requirements_not_met}\n  - at least ${DISK_REQUIREMENTS} MB of free disk space (available: ${AVAILABLE_DISK_SPACE} MB)"
	fi

	if (( TOTAL_MEMORY < MEMORY_REQUIREMENTS )); then
		requirements_not_met="${requirements_not_met}\n  - at least ${MEMORY_REQUIREMENTS} MB of RAM (available: ${TOTAL_MEMORY} MB)"
	fi

	if (( CPU_CORES_NUMBER < CORE_REQUIREMENTS )); then
		requirements_not_met="${requirements_not_met}\n  - a CPU with at least ${CORE_REQUIREMENTS} cores (available: ${CPU_CORES_NUMBER})"
	fi

	if [ -n "${requirements_not_met}" ]; then
		printf "Minimal requirements are not met, your system needs:%b\n\n" "${requirements_not_met}"

		# Without a terminal or in non-interactive mode there is nobody to ask
		if [ "${NON_INTERACTIVE:-false}" = "true" ] || [ ! -t 0 ]; then
			echo "To skip this check, use the --skiphardwarecheck true parameter"
			exit 1
		fi

		read -r -p "Continue installation anyway? (y/N): " CONTINUE_CHOICE
		[[ "${CONTINUE_CHOICE,,}" =~ ^(y|yes)$ ]] || exit 1
	fi
}

if [ "$SKIP_HARDWARE_CHECK" != "true" ]; then
	check_hardware
fi

UPDATE_AVAILABLE_CODE=100
ARCH="$(rpm --eval '%{_arch}')"
if [[ "$ARCH" != "x86_64" && "$ARCH" != "aarch64" ]]; then
    echo "${product_name} doesn't support architecture '$ARCH'"
    exit 1
fi

DIST=$(rpm -qa --queryformat '%{NAME}\n' | grep -E 'centos-release|redhat-release|fedora-release' | awk -F '-' '{print $1}' | head -n 1)
DIST=${DIST:-$(awk -F= '/^ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
[[ "$DIST" =~ ^(centos|redhat|fedora)$ ]] || DIST="centos"
REV=$( . /etc/os-release; echo "${VERSION_ID%%.*}" )
REV=${REV:-"7"}

REMI_DISTR_NAME="enterprise"
RPMFUSION_DISTR_NAME="el"
MYSQL_DISTR_NAME="el"
MYSQL_REPO_REV="$REV"
OPENRESTY_DISTR_NAME=${DIST/redhat/rhel}
REDIS_PACKAGE=$( [[ "$REV" == "8" || "$REV" == "10" ]] && echo "valkey" || echo "redis" )
RABBIT_DIST_NAME=$( [[ "$REV" == "10" ]] && echo "el" || echo "$DIST" )
RABBIT_DIST_VER=$( [[ "$REV" == "10" ]] && echo "9" || echo "$REV" )
ERLANG_DIST_NAME=$( [[ "$REV" == "10" ]] && echo "el" || echo "$DIST" )
ERLANG_DIST_VER=$( [[ "$REV" == "10" ]] && echo "9" || echo "$REV" )

if [ "$REV" = "10" ]; then
  OPENRESTY_REV="9"
  DNF_NOGPG="--nogpgcheck"
fi

if [ "$DIST" == "fedora" ]; then
	REMI_DISTR_NAME="fedora"
	RPMFUSION_DISTR_NAME="fedora"
	MYSQL_DISTR_NAME="fc"
	# MySQL publishes no release RPM past fc43 yet, so newer Fedora uses the fc43 repository
	MYSQL_REPO_REV=$([ "$REV" -ge 44 ] && echo 43 || echo "$REV")
	OPENRESTY_REV=$([ "$REV" -ge 37 ] && echo 36 || echo "$REV")
fi

# Disable Cockpit to free 9090 for identity-api.
systemctl list-sockets | awk '$1 ~ /:9090$/ && $2 ~ /cockpit/ {print $2; exit}' | xargs -r systemctl disable --now 2>/dev/null || true

# Check unsupported CentOS/Fedora releases.
if { [[ "${DIST}" == "centos" && "${REV}" -lt 9 ]] || \
     [[ "${DIST}" == "redhat" && "${REV}" -lt 8 ]] || \
     { [[ "${DIST}" == "fedora" ]] && ( . /etc/os-release; [ -n "${SUPPORT_END:-}" ] && [ "$(date -d "$SUPPORT_END" +%Y%m%d)" -lt "$(date +%Y%m%d)" ] ); }; }; then
    echo "Your ${DIST} ${REV} operating system has reached the end of its service life."
    echo "Please consider upgrading your operating system or using a Docker installation."
    exit 1
fi

# A dependency can upgrade openssl-libs past the version the installed OpenSSH was built for; sshd then drops every new connection
openssh_openssl_mismatch () {
	rpm -q openssh >/dev/null 2>&1 && { /usr/sbin/sshd -t 2>&1; ssh -V 2>&1; } | grep -q "OpenSSL version mismatch"
}

# Upgrades OpenSSH to match; a failure only warns, since the installation itself has succeeded
repair_openssh_after_openssl_upgrade () {
	openssh_openssl_mismatch || return 0
	echo "OpenSSH does not match the upgraded OpenSSL, upgrading OpenSSH"
	${package_manager} -y upgrade "openssh*" || true
	if openssh_openssl_mismatch; then
		echo "WARNING: OpenSSH still does not match OpenSSL, new SSH connections will fail until OpenSSH is upgraded"
	fi
}

# A newer RabbitMQ refuses to boot on data whose required feature flags are off (nodes upgraded from older releases keep new flags off), so a broker about to be upgraded turns them all on first
enable_rabbitmq_feature_flags () {
	local update_code
	rpm -q rabbitmq-server >/dev/null 2>&1 || return 0
	{ ${package_manager} -q check-update rabbitmq-server >/dev/null 2>&1; update_code=$?; } || true
	[ "${update_code}" -ne 0 ] || return 0
	# Exit code 100 means an update is pending; any other one is a failed check, and the install that follows may still upgrade the broker
	[ "${update_code}" -eq "${UPDATE_AVAILABLE_CODE}" ] || echo "Warning: could not check for a RabbitMQ update (exit code ${update_code}), enabling its feature flags in case it is upgraded" >&2
	if systemctl is-active --quiet rabbitmq-server; then
		timeout 120 rabbitmqctl enable_feature_flag all >/dev/null || echo "Warning: could not enable all RabbitMQ feature flags; if RabbitMQ fails to start after the update, see /var/log/rabbitmq" >&2
	else
		echo "Warning: RabbitMQ is not running, so its feature flags cannot be enabled before the upgrade; if it fails to start after the update, see /var/log/rabbitmq" >&2
	fi
}

# install-preq.sh moves the localhost rules of PostgreSQL to scram-sha-256, which refuses a role created earlier with an md5 hash, so the Docs password is set again and stored as SCRAM
repair_docs_db_login () {
	local DS_CONFIG="/etc/${package_sysname}/documentserver/local.json" DB_HOST DB_PORT DB_NAME DB_USER DB_PASS HASH_TYPE
	{ [ -f "${DS_CONFIG}" ] || [ -f "${DS_CONFIG}.rpmsave" ]; } && systemctl is-active --quiet postgresql || return 0
	[ -r /var/lib/pgsql/data/pg_hba.conf ] || { echo "Warning: /var/lib/pgsql/data/pg_hba.conf is missing or unreadable, so the Docs database password is not checked; if Docs cannot log in after a restart, set it again" >&2; return 0; }
	# Only the scram-sha-256 rules refuse an md5 hash, other rules still accept it and leave nothing to repair
	grep -Eq '^host\s+all\s+all\s+(127\.0\.0\.1/32|::1/128)\s+scram-sha-256' /var/lib/pgsql/data/pg_hba.conf 2>/dev/null || return 0
	DB_HOST=$(get_saved_config_value services.CoAuthoring.sql.dbHost)
	DB_PORT=$(get_saved_config_value services.CoAuthoring.sql.dbPort)
	DB_NAME=$(get_saved_config_value services.CoAuthoring.sql.dbName)
	DB_USER=$(get_saved_config_value services.CoAuthoring.sql.dbUser)
	DB_PASS=$(get_saved_config_value services.CoAuthoring.sql.dbPass)
	# Without dbHost and dbPort Docs uses its defaults, localhost:5432
	case "${DB_HOST:-localhost}" in localhost|127.0.0.1|::1) ;; *) return 0 ;; esac
	[[ "${DB_PORT}" =~ ^[0-9]+$ ]] || DB_PORT=5432
	[ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || return 0
	# The role name goes into SQL unquoted, as the Docs install created it, so only a plain identifier is used
	[[ "${DB_USER}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Warning: the Docs database user name ${DB_USER} is not a plain identifier, its password is left as it is" >&2; return 0; }
	# A working login is not enough: a server that has not applied the scram-sha-256 rules yet still accepts the md5 hash, which fails after the next restart
	if PGPASSWORD="${DB_PASS}" psql -h localhost -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -w -c ';' >/dev/null 2>&1; then
		HASH_TYPE=$(printf "SELECT left(rolpassword, 3) FROM pg_authid WHERE rolname = lower('%s');\n" "${DB_USER}" | su - postgres -s /bin/bash -c "psql -p ${DB_PORT} -tAq" 2>/dev/null) || { echo "Warning: could not check how PostgreSQL stores the password of ${DB_USER}; if Docs cannot log in after a restart, set it again" >&2; return 0; }
		[ "${HASH_TYPE}" = "md5" ] || return 0
	fi

	echo "Storing the Docs database password of ${DB_USER} as SCRAM, the hash it had is refused by the scram-sha-256 rules"
	# The session asks for SCRAM itself, as password_encryption in postgresql.conf also waits for a reload; a failure must not stop the update half-way, the check below reports it
	printf "SET password_encryption = 'scram-sha-256';\nALTER USER %s WITH PASSWORD '%s';\n" "${DB_USER}" "${DB_PASS//"'"/"''"}" | su - postgres -s /bin/bash -c "psql -p ${DB_PORT} -q -v ON_ERROR_STOP=1" || true
	PGPASSWORD="${DB_PASS}" psql -h localhost -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -w -c ';' >/dev/null 2>&1 || echo "Warning: Docs still cannot log in to PostgreSQL as ${DB_USER}, check /var/lib/pgsql/data/pg_hba.conf" >&2
}
