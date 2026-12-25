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

# Fedora names the end of its support itself
fedora_end_of_life() {
    local SUPPORT_END
    SUPPORT_END=$(. /etc/os-release; echo "${SUPPORT_END}")
    [ "$DIST" = "fedora" ] && [ -n "${SUPPORT_END}" ] && [ "$(date -d "${SUPPORT_END}" +%Y%m%d)" -lt "$(date +%Y%m%d)" ]
}

check_hardware 40960 8000 4

ARCH="$(rpm --eval '%{_arch}')"
[[ "$ARCH" =~ ^(x86_64|aarch64)$ ]] || die "${product_name} doesn't support architecture '$ARCH'"

DIST=$(rpm -qa --queryformat '%{NAME}\n' | grep -E 'centos-release|redhat-release|fedora-release' | awk -F '-' '{print $1}' | head -n 1)
DIST=${DIST:-$(awk -F= '/^ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
# The rebuilds of RHEL are installed like CentOS
[[ "$DIST" =~ ^(centos|redhat|fedora)$ ]] || DIST="centos"
REV=$(. /etc/os-release; echo "${VERSION_ID%%.*}")
REV=${REV:-"7"}

if [[ ( "$DIST" == "centos" && "$REV" -lt 9 ) || ( "$DIST" == "redhat" && "$REV" -lt 8 ) ]] || fedora_end_of_life; then
    die_end_of_life "$DIST $REV"
fi

REDIS_PACKAGE="redis"
[[ ! "$REV" =~ ^(8|10)$ ]] || REDIS_PACKAGE="valkey"

# Disable Cockpit to free 9090 for identity-api
systemctl list-sockets | awk '$1 ~ /:9090$/ && $2 ~ /cockpit/ {print $2; exit}' | xargs -r systemctl disable --now 2>/dev/null || true
