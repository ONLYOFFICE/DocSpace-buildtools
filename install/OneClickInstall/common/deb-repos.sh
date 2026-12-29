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

# Repositories of the DEB dependencies and their updates, loaded after common/deb.sh. OneClickInstall-Workspace and DocSpace-buildtools have the same file: change both copies, tests/lint/shared-files.sh compares them

# Only an active one-line or deb822 entry counts, a commented-out line does not
nodesource_repo_added() {
    grep -rEqs "^[[:space:]]*(deb|URIs:)[[:space:]].*deb\.nodesource\.com/node_$1\.x" /etc/apt/sources.list.d/
}

# Adds the Node.js repository: add_nodesource_repo <Node.js major>
add_nodesource_repo() {
    local DEADLINE=$((SECONDS + 300))
    # The NodeSource script exits with 0 even when its apt step fails, so success is judged by the repository it writes. A stalled apt mirror can hang it forever, so each attempt is time-limited to let the retry run
    until nodesource_repo_added "$1" || { RUN_REMOTE_TIMEOUT=180 run_remote_bash "https://deb.nodesource.com/setup_$1.x" && nodesource_repo_added "$1"; }; do
        [ "${SECONDS}" -lt "${DEADLINE}" ] || die "failed to add the NodeSource Node.js $1 repository"
        echo "The NodeSource repository was not added, retrying..."
        sleep 15
    done
}

add_redis_repo() {
    # Redis replaced its signing key on 2026-12-16 and revoked the old one: check the new key before it replaces the keyring
    install_repo_key https://packages.redis.io/keys/deb /usr/share/keyrings/redis.gpg 7D18B3118601AE8E7164060C1DAFBC586C45B649
    echo "deb [signed-by=/usr/share/keyrings/redis.gpg] https://packages.redis.io/deb ${DISTRIB_CODENAME} main" | tee /etc/apt/sources.list.d/redis.list
    # The re-signed repository also changed its Origin, which a later plain apt-get update refuses; accept it for this repository only
    apt_get -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/redis.list -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 --allow-releaseinfo-change -y update
}

# The package that adds the MySQL repository is pinned and verified by checksum; update the version and the sha256 of the file on repo.mysql.com together
MYSQL_REPO_VERSION="0.8.40-1"
MYSQL_REPO_SHA256="41a796dd6ea681aef4675d3b0b27924873d4f9777e524facf7693eabdf232e93"

install_mysql_repo_package() {
    local PACKAGE_FILE="mysql-apt-config_${MYSQL_REPO_VERSION}_all.deb" PACKAGE_DIR
    PACKAGE_DIR=$(mktemp -d)
    if ! { curl -fsSL --retry 3 "https://repo.mysql.com/${PACKAGE_FILE}" -o "${PACKAGE_DIR}/${PACKAGE_FILE}" \
        && sha256sum -c - >/dev/null <<< "${MYSQL_REPO_SHA256}  ${PACKAGE_DIR}/${PACKAGE_FILE}"; }; then
        rm -rf "${PACKAGE_DIR}"
        die "${PACKAGE_FILE} could not be downloaded or does not match the pinned checksum"
    fi
    dpkg -i "${PACKAGE_DIR}/${PACKAGE_FILE}"
    rm -rf "${PACKAGE_DIR}"
}

# Adds the repository of MySQL 8.4 LTS
add_mysql_repo() {
    set_debconf mysql-apt-config mysql-apt-config/repo-codename select "${DISTRIB_CODENAME}"
    set_debconf mysql-apt-config mysql-apt-config/repo-distro select "${DIST}"
    set_debconf mysql-apt-config mysql-apt-config/select-server select mysql-8.4-lts
    install_mysql_repo_package
}

# Upgrades an older repository package, which an earlier run installed
upgrade_mysql_repo() {
    package_installed mysql-apt-config || return 0
    ! dpkg --compare-versions "$(dpkg-query -W -f='${Version}' mysql-apt-config)" lt "${MYSQL_REPO_VERSION}" || install_mysql_repo_package
}

# Answers the questions of the MySQL server package: preseed_mysql_root_password <password>
preseed_mysql_root_password() {
    set_debconf mysql-community-server mysql-community-server/root-pass password "$1"
    set_debconf mysql-community-server mysql-community-server/re-root-pass password "$1"
    set_debconf mysql-community-server mysql-server/default-auth-override select "Use Strong Password Encryption (RECOMMENDED)"
    set_debconf mysql-server mysql-server/root_password password "$1"
    set_debconf mysql-server mysql-server/root_password_again password "$1"
}

# Leaves the updates of packages to the administrator: exclude_from_auto_upgrades <package or pattern>...
exclude_from_auto_upgrades() {
    local UPGRADES_CONFIG="/etc/apt/apt.conf.d/50unattended-upgrades" PACKAGE_PATTERN
    grep -qs "Package-Blacklist" "${UPGRADES_CONFIG}" || return 0
    for PACKAGE_PATTERN in "$@"; do
        grep -qF "\"${PACKAGE_PATTERN}\"" "${UPGRADES_CONFIG}" || sed -i "/Package-Blacklist/a \\\t\"${PACKAGE_PATTERN}\";" "${UPGRADES_CONFIG}"
    done
}
