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

# Saves the signing key of a repository as a keyring; with a fingerprint only a file that holds just this primary key is accepted: install_repo_key <URL> <keyring> [fingerprint]
install_repo_key() {
    local KEY_URL="$1" KEYRING="$2" KEY_FINGERPRINT="${3:-}" KEY_DIR
    KEY_DIR=$(mktemp -d)
    if ! { curl -fsSL --retry 3 --connect-timeout 30 --max-time 120 "${KEY_URL}" -o "${KEY_DIR}/key" \
        && gpg --batch --yes --dearmor -o "${KEY_DIR}/keyring" "${KEY_DIR}/key" \
        && { [ -z "${KEY_FINGERPRINT}" ] || [ "$(gpg --show-keys --with-colons "${KEY_DIR}/keyring" | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs)" = "${KEY_FINGERPRINT}" ]; } \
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
