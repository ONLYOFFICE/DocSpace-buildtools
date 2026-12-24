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

# The entry scripts of earlier releases do not load the shared helpers
declare -F die >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

check_hardware 40960 8000 4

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

# Check unsupported CentOS/Fedora releases.
if { [[ "${DIST}" == "centos" && "${REV}" -lt 9 ]] || \
     [[ "${DIST}" == "redhat" && "${REV}" -lt 8 ]] || \
     { [[ "${DIST}" == "fedora" ]] && ( . /etc/os-release; [ -n "${SUPPORT_END:-}" ] && [ "$(date -d "$SUPPORT_END" +%Y%m%d)" -lt "$(date +%Y%m%d)" ] ); }; }; then
    echo "Your ${DIST} ${REV} operating system has reached the end of its service life."
    echo "Please consider upgrading your operating system or using a Docker installation."
    exit 1
fi

# Disable Cockpit to free 9090 for identity-api.
systemctl list-sockets | awk '$1 ~ /:9090$/ && $2 ~ /cockpit/ {print $2; exit}' | xargs -r systemctl disable --now 2>/dev/null || true

# Imports an rpm signing key only when the key file holds just the pinned primary key
import_pinned_rpm_key () {
	local KEY_FILE EXIT_CODE=0
	KEY_FILE="$(mktemp)"
	if save_pinned_key "$1" "$2" "${KEY_FILE}"; then
		rpm --import "${KEY_FILE}" || { echo "Error: the signing key $1 could not be imported" >&2; EXIT_CODE=1; }
	else
		EXIT_CODE=1
	fi
	rm -f "${KEY_FILE}"
	return "${EXIT_CODE}"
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
		echo "Error: ${PACKAGE_URL} could not be downloaded or is not signed with a trusted key" >&2
		EXIT_CODE=1
	fi
	rm -rf "${PACKAGE_DIR}"
	return "${EXIT_CODE}"
}
