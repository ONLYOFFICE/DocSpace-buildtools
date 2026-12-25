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

# Helpers of the Docker installers, on top of common/lib.sh. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

# Keeps the lines up to the matching resume_xtrace out of the xtrace output, because they handle secrets. The pairs can be nested
pause_xtrace() {
    if [[ $- == *x* ]]; then
        set +x
        PAUSED_XTRACE="on ${PAUSED_XTRACE:-}"
    else
        PAUSED_XTRACE="off ${PAUSED_XTRACE:-}"
    fi
}

resume_xtrace() {
    local STATE="${PAUSED_XTRACE%% *}"
    PAUSED_XTRACE="${PAUSED_XTRACE#* }"
    [ "${STATE}" != "on" ] || set -x
}

root_checking() {
    # Docker Desktop runs per user, the entry script refuses root on macOS
    is_macos || [ "${EUID}" -eq 0 ] || die "To perform this action you must be logged in with root rights"
}

is_command_exists() {
    type "$1" >/dev/null 2>&1
}

# Refreshes the package lists once per run, an offline host would only wait for the timeouts
update_apt_lists() {
    [ "${APT_UPDATED:-false}" != "true" ] && [ "${OFFLINE_INSTALLATION:-false}" != "true" ] || return 0
    apt-get -y update
    APT_UPDATED="true"
}

# Installs the package of a command that the host does not have: install_command <command> [DEB package] [RPM package]
install_command() {
    local COMMAND_NAME="$1" DEB_PACKAGE="${2:-$1}" RPM_PACKAGE="${3:-${2:-$1}}"
    ! is_command_exists "${COMMAND_NAME}" || return 0
    if is_command_exists apt-get; then
        update_apt_lists
        apt-get -y -q install "${DEB_PACKAGE}"
    elif is_command_exists yum; then
        yum -y install "${RPM_PACKAGE}"
    fi
    is_command_exists "${COMMAND_NAME}" || die "command ${COMMAND_NAME} not found"
}

# Installs epel-release only when its signature matches the EPEL key with the pinned fingerprint
install_epel_release() {
    local EPEL_DIR EPEL_KEY_FINGERPRINT
    ! rpm -q epel-release >/dev/null 2>&1 || return 0
    case "${REV}" in
        7) EPEL_KEY_FINGERPRINT="91E97D7C4A5E96F17F3E888F6A2FAEA2352C64E5" ;;
        8) EPEL_KEY_FINGERPRINT="94E279EB8D8F25B21810ADF121EA45AB2F86D6A1" ;;
        9) EPEL_KEY_FINGERPRINT="FF8AD1344597106ECE813B918A3872BF3228467C" ;;
        10) EPEL_KEY_FINGERPRINT="7D8D15CBFC4E62688591FB2633D98517E37ED158" ;;
        *) warn "no EPEL key is known for release ${REV}, EPEL is not added"; return 1 ;;
    esac
    # Minimal EL10 images ship no gpg, which reads the key fingerprint below; check it again in case the package gives no gpg command
    { is_command_exists gpg || { yum -y install gnupg2 && is_command_exists gpg; }; } || { warn "gpg is required to verify the EPEL key and could not be installed"; return 1; }
    EPEL_DIR=$(mktemp -d) || return 1
    # A private GNUPGHOME keeps the key check from creating a keyring of root; the rpm of EL7 reports a verified signature as "pgp md5 OK"
    if curl -fsSL --retry 3 "https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-${REV}" -o "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       [ "$(GNUPGHOME="${EPEL_DIR}" gpg --with-colons --with-fingerprint "${EPEL_DIR}/RPM-GPG-KEY-EPEL" 2>/dev/null | awk -F: '$1 == "fpr" {print $10; exit}')" = "${EPEL_KEY_FINGERPRINT}" ] &&
       rpm --import "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       curl -fsSL --retry 3 "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${REV}.noarch.rpm" -o "${EPEL_DIR}/epel-release.rpm" &&
       rpmkeys --checksig "${EPEL_DIR}/epel-release.rpm" | grep -qE 'signatures OK|pgp md5 OK' &&
       yum install -y "${EPEL_DIR}/epel-release.rpm"; then
        rm -rf "${EPEL_DIR}"
        return 0
    fi
    rm -rf "${EPEL_DIR}"
    warn "the EPEL release package could not be verified and installed"
    return 1
}

install_jq() {
    # EPEL is needed only where the distribution has no jq
    if ! is_command_exists jq && ! is_command_exists apt-get && is_command_exists yum; then
        yum -y install jq || install_epel_release
    fi
    install_command jq
}

# Prints the value of a line NAME=value or NAME="value": read_setting <file> <name>
read_setting() {
    sed -n "s/^$2=//p" "$1" | tr -d '"' | head -n 1
}

# Sets KERNEL, DIST and REV and exits on a host that is not supported: get_os_info <architecture>...
get_os_info() {
    local ARCHITECTURE
    ARCHITECTURE=$(uname -m)
    [[ " $* " == *" ${ARCHITECTURE} "* ]] || die "the ${ARCHITECTURE} architecture is not supported, only: $*"

    KERNEL=$(uname -r)
    DIST=""
    REV=""
    if is_macos; then
        DIST=$(sw_vers -productName)
        REV=$(sw_vers -productVersion)
    elif grep -qsw release /etc/redhat-release; then
        DIST=$(sed 's/ release.*//' /etc/redhat-release)
        # Kylin has no number there: "release V10 (Tercel)"
        REV=$(grep -oP '(?<=release )\d+' /etc/redhat-release || read_setting /etc/os-release VERSION_ID)
    elif [ -f /etc/SuSE-release ]; then
        DIST="SuSe"
        REV=$(read_setting /etc/os-release VERSION_ID)
    elif [ -f /etc/debian_version ] && [ -f /etc/lsb-release ]; then
        DIST=$(read_setting /etc/lsb-release DISTRIB_ID)
        REV=$(read_setting /etc/lsb-release DISTRIB_RELEASE)
    elif [ -f /etc/debian_version ]; then
        # Docker does not support every derivative of Debian, lsb_release tells their names
        DIST=$(lsb_release -si 2>/dev/null || echo "Debian")
        REV=$(cat /etc/debian_version)
    elif [ -f /etc/VERSION ]; then
        # Synology DSM
        DIST=$(read_setting /etc/VERSION os_name)
        REV=$(read_setting /etc/VERSION majorversion)
    elif [ -f /etc/os-release ]; then
        DIST=$(read_setting /etc/os-release ID)
        REV=$(read_setting /etc/os-release VERSION_ID)
    fi
    DIST=$(xargs <<< "${DIST}")
    REV=$(xargs <<< "${REV}")

    [ -n "${KERNEL}" ] && [ -n "${DIST}" ] && [ -n "${REV}" ] || die "Not supported OS: kernel '${KERNEL}', name '${DIST}', release '${REV}'"
    is_macos || version_at_least "${KERNEL%%[!0-9.]*}" 3.10 || die "Not supported OS Kernel ${KERNEL}, 3.10 or newer is required"
}

# Exits when another program listens on one of the TCP ports: check_free_ports <port>...
check_free_ports() {
    local USED_PORTS
    is_macos || is_command_exists netstat || install_command ss iproute2 iproute
    USED_PORTS=$(get_used_ports "$@") || exit 1
    [ -z "${USED_PORTS}" ] || die "The following TCP Ports must be available: ${USED_PORTS}"
}

# The entry script finds Homebrew and sets BREW_BIN
install_docker_desktop() {
    echo "Docker Desktop is not installed, installing it with Homebrew..."
    "${BREW_BIN}" install --cask docker || die "Failed to install Docker Desktop, see https://docs.docker.com/desktop/setup/install/mac-install/"
    is_command_exists docker || die "docker was not found after the installation of Docker Desktop"
}

# Installs Docker Desktop on macOS when it is missing and starts it. With --no-install it fails when Docker Desktop is missing
prepare_docker_desktop() {
    local START_TIMEOUT=180

    # Docker Desktop, also the one installed below, may come without its CLI linked into PATH
    is_command_exists docker || export PATH="${PATH}:/Applications/Docker.app/Contents/Resources/bin"
    if ! is_command_exists docker; then
        # The uninstall must not install Docker Desktop, it has nothing to do with Docker then
        [ "${1:-}" != "--no-install" ] || return 1
        install_docker_desktop
        # A fresh Docker Desktop waits for the user to accept its license and to allow its helper
        START_TIMEOUT=600
    fi

    if ! docker info >/dev/null 2>&1; then
        echo "Starting Docker Desktop..."
        [ "${START_TIMEOUT}" -le 180 ] || echo "Accept the license agreement and allow the helper in the Docker Desktop window, waiting up to ${START_TIMEOUT} seconds."
        # By path first: right after the installation Launch Services does not know the application by name yet
        open /Applications/Docker.app || open -a Docker || die "Failed to start Docker Desktop"
        timeout "${START_TIMEOUT}" bash -c 'until docker info >/dev/null 2>&1; do sleep 3; done' || die "Docker Desktop did not start within ${START_TIMEOUT} seconds"
    fi
}

# Logs in with USERNAME and PASSWORD when both are given: docker_login [registry]
docker_login() {
    pause_xtrace
    if [ -n "${USERNAME}" ] && [ -n "${PASSWORD}" ]; then
        printf '%s' "${PASSWORD}" | docker login ${1:+"$1"} --username "${USERNAME}" --password-stdin || die "Docker authentication failed"
    fi
    resume_xtrace
}

# Creates a network unless it exists: create_network <name>
create_network() {
    docker network inspect "$1" >/dev/null 2>&1 || docker network create --driver bridge "$1" >/dev/null || die "Failed to create the Docker network $1"
}
