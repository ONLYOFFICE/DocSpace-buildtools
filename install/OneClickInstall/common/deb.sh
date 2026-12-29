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

# Helpers of the DEB installers, loaded after common/lib.sh. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

# Runs apt-get, which waits up to 60 seconds for the dpkg lock
apt_get() {
    apt-get -o DPkg::Lock::Timeout=60 "$@"
}

# Stops apt auto-updates and their running jobs, which hold the dpkg lock. Only the units that were active are started again, so a host with auto-updates disabled stays that way
pause_apt_timers() {
    local APT_UNIT
    APT_UNITS_TO_RESTORE=()
    for APT_UNIT in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do
        ! systemctl is-active --quiet "${APT_UNIT}" || APT_UNITS_TO_RESTORE+=("${APT_UNIT}")
    done
    systemctl stop apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
}

# Starts the units stopped by pause_apt_timers, for the EXIT trap of the installer
resume_apt_timers() {
    [ "${#APT_UNITS_TO_RESTORE[@]}" -eq 0 ] || systemctl start "${APT_UNITS_TO_RESTORE[@]}" >/dev/null 2>&1 || true
}

# Waits up to 60 seconds for another package manager to finish; apt_get itself waits for a slower one
wait_for_dpkg_lock() {
    fuser /var/lib/dpkg/lock-frontend &>/dev/null || return 0
    echo "Waiting for /var/lib/dpkg/lock-frontend to be released (up to 60 seconds)..."
    timeout 60 bash -c 'while fuser /var/lib/dpkg/lock-frontend &>/dev/null; do sleep 1; done' || true
}

# Sets DIST, REV and DISTRIB_CODENAME of the host in lower case; REV is only the major release on Debian: debian 12 bookworm, ubuntu 24.04 noble
detect_debian_release() {
    if [ -f /etc/lsb-release ]; then
        DIST=$(sed -n 's/^DISTRIB_ID=//p' /etc/lsb-release)
        REV=$(sed -n 's/^DISTRIB_RELEASE=//p' /etc/lsb-release)
        DISTRIB_CODENAME=$(sed -n 's/^DISTRIB_CODENAME=//p' /etc/lsb-release)
    elif command -v lsb_release >/dev/null 2>&1; then
        DIST=$(lsb_release -si)
        REV=$(lsb_release -sr)
        DISTRIB_CODENAME=$(lsb_release -sc)
    else
        DIST="debian"
        REV=$(< /etc/debian_version)
        DISTRIB_CODENAME=$(. /etc/os-release; echo "${VERSION_CODENAME}")
    fi
    DIST=$(xargs <<< "${DIST,,}")
    REV=$(xargs <<< "${REV}")
    DISTRIB_CODENAME=$(xargs <<< "${DISTRIB_CODENAME,,}")
    [ "${DIST}" != "debian" ] || REV=${REV%%.*}
}

# Refuses the releases that are out of support: check_debian_release <oldest Ubuntu> <oldest Debian>
check_debian_release() {
    local RELEASE="${REV%%.*}"
    # Testing/unstable Debian has no numeric release and is not checked
    [[ "${RELEASE}" =~ ^[0-9]+$ ]] || return 0
    if { [ "$DIST" = "ubuntu" ] && [ "${RELEASE}" -lt "$1" ]; } || { [ "$DIST" = "debian" ] && [ "${RELEASE}" -lt "$2" ]; }; then
        die_end_of_life "$DIST $REV"
    fi
}

# Installs those of the packages that are missing; apt-get install would also configure a package that a failed installation left half-configured and stop on it again: install_missing_packages <package>...
install_missing_packages() {
    local PACKAGE_NAME MISSING_PACKAGES=()
    for PACKAGE_NAME in "$@"; do
        package_installed "${PACKAGE_NAME}" || MISSING_PACKAGES+=("${PACKAGE_NAME}")
    done
    [ "${#MISSING_PACKAGES[@]}" -eq 0 ] || apt_get install --no-upgrade -yq "${MISSING_PACKAGES[@]}"
}

# Prints the fingerprints of the primary keys in a keyring, sorted and separated by spaces: primary_key_fingerprints <keyring>
primary_key_fingerprints() {
    gpg --show-keys --with-colons "$1" | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs
}

# Saves the signing key of a repository as a keyring; with a fingerprint only a file that holds just this primary key is accepted: install_repo_key <URL> <keyring> [fingerprint]
install_repo_key() {
    local KEY_URL="$1" KEYRING="$2" KEY_FINGERPRINT="${3:-}" KEY_DIR
    KEY_DIR=$(mktemp -d)
    if ! { curl -fsSL --retry 3 --connect-timeout 30 --max-time 120 "${KEY_URL}" -o "${KEY_DIR}/key" \
        && gpg --batch --yes --dearmor -o "${KEY_DIR}/keyring" "${KEY_DIR}/key" \
        && { [ -z "${KEY_FINGERPRINT}" ] || [ "$(primary_key_fingerprints "${KEY_DIR}/keyring")" = "${KEY_FINGERPRINT}" ]; } \
        && install -m 644 "${KEY_DIR}/keyring" "${KEYRING}"; }; then
        rm -rf "${KEY_DIR}"
        die "the signing key ${KEY_URL} could not be downloaded or is not the expected one"
    fi
    rm -rf "${KEY_DIR}"
}

# Answers a question of a package before its installation: set_debconf <package> <question> <type> <value>
set_debconf() {
    printf '%s %s %s %s\n' "$@" | debconf-set-selections
}

# Passes the JWT settings to a Docs package before its installation: preseed_docs_jwt <package>
preseed_docs_jwt() {
    set_debconf "$1" "${DS_COMMON_NAME}/jwt-enabled" boolean "${DS_JWT_ENABLED}"
    set_debconf "$1" "${DS_COMMON_NAME}/jwt-secret" password "${DS_JWT_SECRET}"
    set_debconf "$1" "${DS_COMMON_NAME}/jwt-header" string "${DS_JWT_HEADER}"
}

# Passes the database settings of setup_docs_db to a Docs package before its installation. The password type keeps a secret preseeded before the templates exist in the root-only passwords.dat, not in the world-readable config.dat: preseed_docs_db <package>
preseed_docs_db() {
    set_debconf "$1" "${DS_COMMON_NAME}/db-pwd" password "${DS_DB_PWD}"
    set_debconf "$1" "${DS_COMMON_NAME}/db-user" string "${DS_DB_USER}"
    set_debconf "$1" "${DS_COMMON_NAME}/db-name" string "${DS_DB_NAME}"
}

# Disables the default sites of nginx, which take port 80 from another server: disable_nginx_default_sites <server>
disable_nginx_default_sites() {
    [ ! -e /etc/nginx/sites-enabled/default ] || mv -f /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.disabled
    [ ! -e /etc/nginx/conf.d/default.conf ] || mv -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
    echo "Note: nginx default sites disabled to avoid conflict with $1."
    systemctl is-active --quiet nginx && systemctl reload nginx || systemctl start nginx
}
