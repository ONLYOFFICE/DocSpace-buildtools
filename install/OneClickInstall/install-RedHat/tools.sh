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

function make_swap () {
	local DISK_REQUIREMENTS=6144 #6Gb free space
	local MEMORY_REQUIREMENTS=12000 #RAM ~12Gb
	SWAPFILE="/${product}_swapfile"

	local AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
	local TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
	local EXIST=$(swapon -s | awk '{ print $1 }' | { grep -x ${SWAPFILE} || true; })

	if [[ -z $EXIST ]] && [ "${TOTAL_MEMORY}" -lt ${MEMORY_REQUIREMENTS} ] && [ "${AVAILABLE_DISK_SPACE}" -gt ${DISK_REQUIREMENTS} ]; then
		touch "$SWAPFILE"
		[[ "$(df -T / | awk 'NR==2{print $2}')" = "btrfs" ]] && chattr +C "$SWAPFILE"
		fallocate -l 6G "$SWAPFILE"
		chmod 600 "$SWAPFILE"
		mkswap "$SWAPFILE"
		swapon "$SWAPFILE"
		awk -v swapfile="$SWAPFILE" '$1 == swapfile && $3 == "swap" { found = 1 } END { exit !found }' /etc/fstab || echo "$SWAPFILE none swap sw 0 0" >> /etc/fstab
	fi
}

check_hardware () {
	local DISK_REQUIREMENTS=40960
	local MEMORY_REQUIREMENTS=8000
	local CORE_REQUIREMENTS=4

	AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
	TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
	CPU_CORES_NUMBER=$(nproc)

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
  DNF_NOGPG="--nogpgcheck"
fi

if [ "$DIST" == "fedora" ]; then
	REMI_DISTR_NAME="fedora"
	RPMFUSION_DISTR_NAME="fedora"
	MYSQL_DISTR_NAME="fc"
	MYSQL_REPO_REV=$([ "$REV" = "44" ] && echo 43 || echo "$REV")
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

CONFIG_DIR="/etc/${package_sysname}"

# Prints the owner (user:group) a package list gives the shared config directory, read from rpm file lists on stdin
config_dir_owner() {
	awk -v dir="${CONFIG_DIR}" '$1 == dir { print $2; exit }'
}

# Prints the installed packages that hold the shared config directory; rpm -qf reports an unowned path on stdout with a failure status
config_dir_holders() {
	local holders
	holders=$(rpm -qf --qf '%{NAME}\n' "${CONFIG_DIR}" 2>/dev/null) || return 0
	sort -u <<< "${holders}"
}

# Prints the installed packages that declare the shared config directory with an owner other than $1
config_dir_holders_other_than() {
	local holder
	for holder in $(config_dir_holders); do
		[ "$(rpm -q --qf '[%{FILENAMES} %{FILEUSERNAME}:%{FILEGROUPNAME}\n]' "${holder}" | config_dir_owner)" = "$1" ] || echo "${holder}"
	done
}

config_dir_held_by_docs() {
	config_dir_holders | grep -q -- "-documentserver"
}

# Temporary until Apps 4.1 reaches master: Docs 10.0.5 owns the config directory as root:root and Apps 4.0.x as onlyoffice, so rpm needs --replacefiles
install_over_config_dir_conflict() {
	local manager_options=() own_files=() dependency_packages=()
	local download_dir rpm_file package_nevra package_name new_owner holder conflict="false"
	while [ $# -gt 0 ] && [ "$1" != "--" ]; do
		manager_options+=("$1")
		shift
	done
	shift
	download_dir=$(mktemp -d -p /var/tmp)
	if ! ${package_manager} -y download --resolve --arch="$(uname -m),noarch" --destdir="${download_dir}" "$@"; then
		echo "ERROR: cannot download $* to check the owner of ${CONFIG_DIR}." >&2
		rm -rf "${download_dir}"
		return 1
	fi
	for rpm_file in "${download_dir}"/*.rpm; do
		[ -e "${rpm_file}" ] || continue
		package_nevra=$(rpm -qp --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}' "${rpm_file}")
		rpm -q "${package_nevra}" >/dev/null 2>&1 && continue
		package_name=$(rpm -qp --qf '%{NAME}' "${rpm_file}")
		# Third-party dependencies go through the package manager, so its repository signature checks apply
		if [[ "${package_name}" != "${package_sysname}-"* ]]; then
			dependency_packages+=("${package_nevra}")
			continue
		fi
		own_files+=("${rpm_file}")
		new_owner=$(rpm -qp --qf '[%{FILENAMES} %{FILEUSERNAME}:%{FILEGROUPNAME}\n]' "${rpm_file}" | config_dir_owner)
		[ -n "${new_owner}" ] || continue
		for holder in $(config_dir_holders_other_than "${new_owner}"); do
			[ "${holder}" = "${package_name}" ] || conflict="true"
		done
	done
	if [ "${conflict}" = "true" ]; then
		echo "Note: ${CONFIG_DIR} is declared with different owners by the installed and the new packages; installing them with --replacefiles."
		if [ ${#dependency_packages[@]} -gt 0 ] && ! ${package_manager} -y install "${manager_options[@]}" "${dependency_packages[@]}"; then
			echo "ERROR: cannot install the dependencies of $*." >&2
			rm -rf "${download_dir}"
			return 1
		fi
		for rpm_file in "${own_files[@]}"; do
			if ! LC_ALL=C rpm -K "${rpm_file}" | grep -q "signatures OK"; then
				echo "ERROR: ${rpm_file##*/} has no valid signature." >&2
				rm -rf "${download_dir}"
				return 1
			fi
		done
		if ! rpm -Uvh --replacefiles "${own_files[@]}"; then
			echo "ERROR: cannot install $* over ${CONFIG_DIR}." >&2
			rm -rf "${download_dir}"
			return 1
		fi
		# Apps 4.0.x installed last leaves the directory to onlyoffice; restore the Docs 10.0.5 and Apps 4.1 owner (Bug 83184)
		if ! chown root:root "${CONFIG_DIR}" || ! chmod 755 "${CONFIG_DIR}"; then
			echo "ERROR: cannot restore the owner of ${CONFIG_DIR}." >&2
			rm -rf "${download_dir}"
			return 1
		fi
	fi
	rm -rf "${download_dir}"
}

# Prints the installed packages of the product, all of which are updated in one rpm transaction because they require the same common version
installed_product_packages() {
	rpm -qa --qf '%{NAME}\n' | grep -E "^${package}(-|$)" | sort -u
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
