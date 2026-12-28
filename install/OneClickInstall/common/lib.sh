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

# Helpers of the installers. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

die() {
    echo "Error: $*" >&2
    exit 1
}

warn() {
    echo "Warning: $*" >&2
}

# Exits on an operating system without updates: die_end_of_life <name and release>
die_end_of_life() {
    die "your $1 operating system has reached the end of its service life. Please consider upgrading it or using a Docker installation."
}

# Prints the title of an installation step
print_title() {
    printf '\n#######################################\n#  %s\n#######################################\n\n' "$1"
}

# Asks until the answer is Y or N and fails on N: ask_yes_no <question>
ask_yes_no() {
    local ANSWER
    while true; do
        # A closed stdin would repeat the question forever
        read -r -p "$1 [Y/N]? " ANSWER || [ -n "${ANSWER}" ] || { echo; die "no answer on stdin to the question above, run the installer in a terminal or pipe all its answers into it, one per line"; }
        case "${ANSWER}" in
            y|Y ) return 0 ;;
            n|N ) return 1 ;;
            * ) echo "Please, enter Y or N" ;;
        esac
    done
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

# Exits when a parameter came without its value: require_value <parameter> <value>
require_value() {
    [ -n "${2-}" ] || die "Missing value for ${1%%=*}"
}

# Prints random letters and digits: random_string <length>
random_string() {
    local RANDOM_STRING=""
    # In finite chunks: an endless stream cut with head lets tr complain about a broken pipe
    while [ "${#RANDOM_STRING}" -lt "$1" ]; do
        RANDOM_STRING+=$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc A-Za-z0-9)
    done
    printf '%s' "${RANDOM_STRING:0:$1}"
}

# Succeeds when a version is not lower than another one: version_at_least <version> <minimum>
version_at_least() {
    [ "$(printf '%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]
}

# Only the Docker installers of Docs and Apps run on macOS
is_macos() {
    [[ "${OSTYPE}" == darwin* ]]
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

# Prints the installed Docs package, of any edition
installed_docs_package() {
    local PACKAGE_NAME
    for PACKAGE_NAME in "${package_sysname}"-documentserver{,-de,-ee}; do
        ! package_installed "${PACKAGE_NAME}" || { echo "${PACKAGE_NAME}"; return 0; }
    done
    return 1
}

# Prints the name of the Docs package of an edition: docs_package_name <installation type>
docs_package_name() {
    case "${1,,}" in
        developer ) echo "${package_sysname}-documentserver-de" ;;
        enterprise | workspace_enterprise ) echo "${package_sysname}-documentserver-ee" ;;
        * ) echo "${package_sysname}-documentserver" ;;
    esac
}

# Starts services now and at every boot; a failure names the service and where to look, instead of a bare systemctl error: start_services <service>...
start_services() {
    local SERVICE
    for SERVICE in "$@"; do
        systemctl enable --now "${SERVICE}" || die "failed to start ${SERVICE}, see: systemctl status ${SERVICE}; journalctl -u ${SERVICE}"
    done
}

# Makes Redis listen only on loopback and removes the snapshot rules of its package, in those of the config files that exist; a running Redis applies it at once: configure_redis <service> <config>...
configure_redis() {
    local SERVICE="$1" CONFIG_FILE
    shift
    for CONFIG_FILE in "$@"; do
        [ ! -e "${CONFIG_FILE}" ] || sed -E -i "s_^bind.*_bind 127.0.0.1_; /^save\s[0-9]+/d" "${CONFIG_FILE}"
    done
    systemctl try-restart "${SERVICE}"
}

# Runs a downloaded script, but not one that was cut off on the way; RUN_REMOTE_TIMEOUT (seconds) stops a script stalled on a dead mirror: run_remote_bash <URL> [argument]...
run_remote_bash() {
    local URL="$1" SCRIPT_FILE EXIT_CODE=0
    shift
    SCRIPT_FILE=$(mktemp)
    if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 60 "${URL}" -o "${SCRIPT_FILE}" && bash -n "${SCRIPT_FILE}"; then
        # Without a terminal on stdin apt under timeout does not stop on its settings, and the script does not read the answers for the installer
        ${RUN_REMOTE_TIMEOUT:+timeout -k 10 "${RUN_REMOTE_TIMEOUT}"} bash "${SCRIPT_FILE}" "$@" < /dev/null || EXIT_CODE=$?
    else
        EXIT_CODE=1
    fi
    rm -f "${SCRIPT_FILE}"
    return "${EXIT_CODE}"
}

# Prints the RAM, MB; containers get only the memory of the Docker Desktop VM on macOS
total_memory() {
    if is_macos; then
        echo $(( $(docker info --format '{{.MemTotal}}') / 1000000 ))
    else
        LC_ALL=C free --mega | awk '/^Mem:/ { print $2 }'
    fi
}

# Compares the host with the minimal requirements, unless --skiphardwarecheck is true, and asks whether to go on when it does not meet them: check_hardware <free disk space, MB> <RAM, MB> <CPU cores>
check_hardware() {
    local DISK_REQUIREMENTS="$1" MEMORY_REQUIREMENTS="$2" CORE_REQUIREMENTS="$3"
    local AVAILABLE_DISK_SPACE TOTAL_MEMORY CPU_CORES_NUMBER CONTINUE_CHOICE REQUIREMENTS_NOT_MET=""

    [ "${SKIP_HARDWARE_CHECK:-false}" != "true" ] || return 0

    TOTAL_MEMORY=$(total_memory)
    if is_macos; then
        AVAILABLE_DISK_SPACE=$(df -Pm "${HOME}" | awk 'NR == 2 { print $4 }')
        CPU_CORES_NUMBER=$(docker info --format '{{.NCPU}}')
    else
        AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
        CPU_CORES_NUMBER=$(nproc --all)
    fi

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
    # The disk is that of the host, only CPU and memory are limited by Docker Desktop
    if is_macos && [[ "${REQUIREMENTS_NOT_MET}" == *"of RAM"* || "${REQUIREMENTS_NOT_MET}" == *"a CPU"* ]]; then
        printf "CPU and memory limits can be raised in Docker Desktop: Settings > Resources\n\n"
    fi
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
    # The local address is the fourth field of all, as 0.0.0.0:80 or, in the BSD netstat, *.80; the header lines have no port there
    if is_macos; then
        LISTENERS=$(netstat -an | awk '$1 ~ /^tcp/ && $6 == "LISTEN"')
    elif command -v ss >/dev/null 2>&1; then
        LISTENERS=$(ss -lnt)
    else
        LISTENERS=$(netstat -lnt)
    fi || die "could not read the listening TCP ports"
    awk -v ports="$*" '
        BEGIN { count = split(ports, required, " ") }
        { sub(/^.*[:.]/, "", $4); busy[$4] = 1 }
        END {
            for (position = 1; position <= count; position++)
                if (required[position] in busy) { printf "%s%s", separator, required[position]; separator = ", " }
        }' <<< "${LISTENERS}"
}
