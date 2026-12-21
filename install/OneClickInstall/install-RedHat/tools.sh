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
RABBIT_DIST_VER=$( [[ "$REV" == "10" ]] && echo "9" || echo "$REV" )

if [ "$REV" = "10" ]; then
  OPENRESTY_REV="9"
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

# Saves a key file to the given path only when it holds just the pinned primary key and no secret key
save_pinned_key () {
	local KEY_URL="$1" KEY_FINGERPRINT="$2" KEY_PATH="$3" KEY_FILE EXIT_CODE=0
	command -v gpg >/dev/null 2>&1 || ${package_manager} -y install gnupg2
	KEY_FILE="$(mktemp)"
	if ! { [ -n "${KEY_FINGERPRINT}" ] && curl -fsSL --retry 3 --connect-timeout 30 --max-time 120 "${KEY_URL}" -o "${KEY_FILE}" \
		&& [ "$(gpg --show-keys --with-colons "${KEY_FILE}" 2>/dev/null | awk -F: '/^sec:/ {print "secret"; next} /^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs)" = "${KEY_FINGERPRINT}" ] \
		&& install -m 644 "${KEY_FILE}" "${KEY_PATH}"; }; then
		echo "ERROR: the signing key ${KEY_URL} could not be downloaded or is not the expected one" >&2
		EXIT_CODE=1
	fi
	rm -f "${KEY_FILE}"
	return "${EXIT_CODE}"
}

# Imports an rpm signing key only when the key file holds just the pinned primary key
import_pinned_rpm_key () {
	local KEY_FILE EXIT_CODE=0
	KEY_FILE="$(mktemp)"
	if save_pinned_key "$1" "$2" "${KEY_FILE}"; then
		rpm --import "${KEY_FILE}" || { echo "ERROR: the signing key $1 could not be imported" >&2; EXIT_CODE=1; }
	else
		EXIT_CODE=1
	fi
	rm -f "${KEY_FILE}"
	return "${EXIT_CODE}"
}

# Adds the RabbitMQ repository with pinned keys: packagecloud's setup script trusts every key added to the packagecloud repository, and two unknown keys added on 2026-12-18 broke the install
add_rabbitmq_repo () {
	local REPO_VERSION="$1" KEY_DIR="/etc/pki/rpm-gpg" KEY_PACKAGE
	# The repository file of packagecloud's script lists the unknown keys, so it goes before anything else can fail
	rm -f /etc/yum.repos.d/rabbitmq_rabbitmq-server.repo
	# packagecloud's script imported these two unknown keys into the rpm database from 2026-12-18 on, where they would vouch for packages of any repository; removed before the pinned keys are fetched
	for KEY_PACKAGE in gpg-pubkey-d12966c7 gpg-pubkey-12c9394a; do
		! rpm -q "${KEY_PACKAGE}" >/dev/null 2>&1 || rpm -e --allmatches "${KEY_PACKAGE}" || { echo "Error: the unknown key ${KEY_PACKAGE} could not be removed from the rpm database" >&2; return 1; }
	done
	# The packages of RabbitMQ and Erlang are signed with the RabbitMQ release key
	save_pinned_key "https://github.com/rabbitmq/signing-keys/releases/download/3.0/rabbitmq-release-signing-key.asc" \
		"0A9AF2115F4687BD29803A206B73A36E6026DFCA" "${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release" || return 1
	# With the release key already in the rpm database, dnf does not add the packagecloud keys there when it installs a package
	rpm --import "${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release" || return 1
	add_packagecloud_repo rabbitmq-server "${REPO_VERSION}" "8C695B0219AFDEB04A058ED8F4E789204D206F89"
}

# Adds the Erlang repository after add_rabbitmq_repo: packagecloud's setup script leaves its package signatures unchecked, although the packages carry the RabbitMQ release key
add_erlang_repo () {
	add_packagecloud_repo erlang "$1" "2EBDE413D3CE5D35BCD15B7C71C63471DF309A0B"
}

# Adds a RabbitMQ repository of packagecloud whose metadata is checked with its pinned packagecloud key and whose packages with the RabbitMQ release key
add_packagecloud_repo () {
	local REPO_NAME="$1" REPO_VERSION="$2" KEY_FINGERPRINT="$3" KEY_DIR="/etc/pki/rpm-gpg"
	# A repository file of packagecloud's script may list unknown keys, so it goes before anything else can fail
	rm -f "/etc/yum.repos.d/rabbitmq_${REPO_NAME}.repo"
	save_pinned_key "https://packagecloud.io/rabbitmq/${REPO_NAME}/gpgkey" "${KEY_FINGERPRINT}" "${KEY_DIR}/RPM-GPG-KEY-packagecloud-${REPO_NAME}" || return 1
	cat > "/etc/yum.repos.d/rabbitmq_${REPO_NAME}.repo" <<EOF || return 1
[rabbitmq_${REPO_NAME}]
name=rabbitmq_${REPO_NAME}
baseurl=https://packagecloud.io/rabbitmq/${REPO_NAME}/el/${REPO_VERSION}/\$basearch
repo_gpgcheck=1
gpgcheck=1
enabled=1
gpgkey=file://${KEY_DIR}/RPM-GPG-KEY-packagecloud-${REPO_NAME} file://${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release
sslverify=1
sslcacert=/etc/pki/tls/certs/ca-bundle.crt
metadata_expire=300
EOF
	# The keyring of the repository may still hold the unknown keys from packagecloud's file, so it is built again from the pinned keys
	rm -rf "/var/cache/dnf/rabbitmq_${REPO_NAME}-"*/pubring
	# Imports the metadata key into the keyring of the repository, as later queries run without -y
	dnf -q makecache -y --disablerepo='*' --enablerepo="rabbitmq_${REPO_NAME}"
}

# Runs the given install command on a package downloaded from a URL, only when the package carries a valid signature of an imported key
install_signed_rpm () {
	local PACKAGE_URL="$1" PACKAGE_DIR PACKAGE_FILE EXIT_CODE=0
	shift
	PACKAGE_DIR="$(mktemp -d)"
	PACKAGE_FILE="${PACKAGE_DIR}/${PACKAGE_URL##*/}"
	if curl -fsSL "${PACKAGE_URL}" -o "${PACKAGE_FILE}" && rpmkeys -D "_pkgverify_level all" --checksig "${PACKAGE_FILE}" >/dev/null; then
		"$@" "${PACKAGE_FILE}" || EXIT_CODE=$?
	else
		echo "ERROR: ${PACKAGE_URL} could not be downloaded or is not signed with a trusted key" >&2
		EXIT_CODE=1
	fi
	rm -rf "${PACKAGE_DIR}"
	return "${EXIT_CODE}"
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
