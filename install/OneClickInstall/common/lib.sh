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

# Helpers of the DEB and RPM installers. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

die() {
    echo "Error: $*" >&2
    exit 1
}

warn() {
    echo "Warning: $*" >&2
}

# Exits unless the value of a parameter is one of the valid ones: validate_choice <parameter> <value> <valid value>...
validate_choice() {
    local PARAMETER="$1" VALUE="$2" VALID_VALUE VALID_VALUES
    shift 2
    for VALID_VALUE in "$@"; do
        [ "${VALUE}" != "${VALID_VALUE}" ] || return 0
    done
    VALID_VALUES=$(printf ', %s' "$@")
    die "Invalid ${PARAMETER} '${VALUE}'. Valid values: ${VALID_VALUES:2}."
}

validate_bool() {
    validate_choice "$1" "$2" true false
}

# Prints random letters and digits: random_string <length>
random_string() {
    LC_ALL=C tr -dc A-Za-z0-9 < /dev/urandom | head -c "$1"
}

# The RPM entry scripts set package_manager. The commands of the host do not tell the package format: a RedHat host can have dpkg and a Debian one rpm
is_rpm_host() {
    [ -n "${package_manager:-}" ]
}

package_installed() {
    if is_rpm_host; then
        rpm -q "$1" >/dev/null 2>&1
    else
        [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null)" = "installed" ]
    fi
}

# Prints the installed package matching a name or glob on DEB, or a name or provided capability on RPM
dependency_installed() {
    local MATCHED
    if is_rpm_host; then
        MATCHED=$(rpm -q --whatprovides --qf '%{NAME}\n' "$1" 2>/dev/null) || return 1
        MATCHED=${MATCHED%%$'\n'*}
    else
        MATCHED=$(dpkg-query -W -f='${Package} ${db:Status-Status}\n' "$1" 2>/dev/null | awk '$2 == "installed" { print $1; exit }')
    fi
    [ -n "${MATCHED}" ] && echo "${MATCHED}"
}

# Compares the host with the minimal requirements, unless --skiphardwarecheck is true, and asks whether to go on when it does not meet them: check_hardware <free disk space, MB> <RAM, MB> <CPU cores>
check_hardware() {
    local DISK_REQUIREMENTS="$1" MEMORY_REQUIREMENTS="$2" CORE_REQUIREMENTS="$3"
    local AVAILABLE_DISK_SPACE TOTAL_MEMORY CPU_CORES_NUMBER CONTINUE_CHOICE REQUIREMENTS_NOT_MET=""

    [ "${SKIP_HARDWARE_CHECK:-false}" != "true" ] || return 0

    AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
    TOTAL_MEMORY=$(LC_ALL=C free --mega | awk '/^Mem:/ { print $2 }')
    CPU_CORES_NUMBER=$(nproc --all)

    if [ "${AVAILABLE_DISK_SPACE}" -lt "${DISK_REQUIREMENTS}" ]; then
        REQUIREMENTS_NOT_MET+="\n  - at least ${DISK_REQUIREMENTS} MB of free disk space (available: ${AVAILABLE_DISK_SPACE} MB)"
    fi
    if [ "${TOTAL_MEMORY}" -lt "${MEMORY_REQUIREMENTS}" ]; then
        REQUIREMENTS_NOT_MET+="\n  - at least ${MEMORY_REQUIREMENTS} MB of RAM (available: ${TOTAL_MEMORY} MB)"
    fi
    if [ "${CPU_CORES_NUMBER}" -lt "${CORE_REQUIREMENTS}" ]; then
        REQUIREMENTS_NOT_MET+="\n  - a CPU with at least ${CORE_REQUIREMENTS} cores (available: ${CPU_CORES_NUMBER})"
    fi
    [ -n "${REQUIREMENTS_NOT_MET}" ] || return 0

    printf "Minimal requirements are not met, your system needs:%b\n\n" "${REQUIREMENTS_NOT_MET}"
    # Without a terminal or in non-interactive mode there is nobody to ask
    if [ "${NON_INTERACTIVE:-false}" = "true" ] || [ ! -t 0 ]; then
        echo "To skip this check, use the --skiphardwarecheck true parameter"
        exit 1
    fi
    read -r -p "Continue installation anyway? (y/N): " CONTINUE_CHOICE
    [[ "${CONTINUE_CHOICE,,}" =~ ^(y|yes)$ ]] || exit 1
}

# Installs ss, which reads the listening ports, on a host without it
install_ss() {
    ! command -v ss >/dev/null 2>&1 || return 0
    if is_rpm_host; then
        ${package_manager} -y install iproute
    else
        apt_get install -yq iproute2
    fi
}

# Prints those of the given TCP ports that already have a listener, comma separated
get_used_ports() {
    local LISTENERS
    LISTENERS=$(ss -H -lnt) || die "could not read the listening TCP ports with ss"
    awk -v ports="$*" '
        BEGIN { count = split(ports, required, " ") }
        { sub(/^.*:/, "", $4); busy[$4] = 1 }
        END {
            for (position = 1; position <= count; position++)
                if (required[position] in busy) { printf "%s%s", separator, required[position]; separator = ", " }
        }' <<< "${LISTENERS}"
}
