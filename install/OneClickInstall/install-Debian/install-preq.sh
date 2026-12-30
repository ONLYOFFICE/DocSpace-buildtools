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

NODE_VERSION="26"
DOTNET_VERSION="11.0"
OPENSEARCH_VERSION="3.5.0"
DASHBOARDS_VERSION="3.5.0"

# Pins the packages that the preserved Docs runs on to their installed versions, for this installation only: finish_debian_install deletes the file
pin_docs_packages() {
    local INSTALLED_PACKAGES PACKAGE_STATUS PACKAGE_NAME PACKAGE_VERSION
    rm -f -- /etc/apt/preferences.d/00onlyoffice-docs-*.pref
    # apt-cache can include uninstalled alternatives; dpkg-query returns 1 for missing packages
    INSTALLED_PACKAGES=$(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\t${Version}\n' "${DOCS_RUNTIME_PACKAGES[@]}") || [ "$?" -eq 1 ]
    # The setup scripts of other repositories run apt too, so the pins are in a file of apt and not only in the options
    DOCS_APT_PREFERENCES=$(mktemp /etc/apt/preferences.d/00onlyoffice-docs-XXXXXX.pref)
    while IFS=$'\t' read -r PACKAGE_STATUS PACKAGE_NAME PACKAGE_VERSION; do
        [ "${PACKAGE_STATUS}" = installed ] || continue
        printf 'Package: %s\nPin: version %s\nPin-Priority: 1001\n\nPackage: %s\nPin: version *\nPin-Priority: -1\n\n' \
            "${PACKAGE_NAME}" "${PACKAGE_VERSION}" "${PACKAGE_NAME}" >> "${DOCS_APT_PREFERENCES}"
    done <<< "${INSTALLED_PACKAGES}"
    [ ! -f /etc/apt/preferences ] || cat /etc/apt/preferences >> "${DOCS_APT_PREFERENCES}"
    DOCS_APT_OPTIONS=(-o "Dir::Etc::preferences=${DOCS_APT_PREFERENCES}" --no-remove)
}

# Installs packages without moving or removing those that the preserved Docs runs on: apt_install [apt-get option]... <package>...
apt_install() {
    apt_get "${DOCS_APT_OPTIONS[@]}" install "$@"
}

# Leaves the updates of the dependencies to the administrator; those that the preserved Docs runs on keep their holds and their update policy
exclude_dependencies_from_auto_upgrades() {
    local PATTERN PACKAGE_NAME PATTERNS=()
    for PATTERN in "dotnet-*" "aspnetcore-*" opensearch redis-server rabbitmq-server opensearch-dashboards fluent-bit; do
        for PACKAGE_NAME in "${DOCS_RUNTIME_PACKAGES[@]}"; do
            # shellcheck disable=SC2053 # Unquoted on purpose: it is a glob pattern
            [[ "${PACKAGE_NAME%%:*}" != ${PATTERN} ]] || continue 2
        done
        PATTERNS+=("${PATTERN}")
        # Earlier installers held these packages
        ! apt-mark showhold | grep -q "^${PATTERN}" || apt-mark unhold "${PATTERN}"
    done
    exclude_from_auto_upgrades "${PATTERNS[@]}"
}

# Earlier runs moved the SHA-1 cut-off of apt on Debian 13 to 2027-02-01 for the old OpenResty key; its trixie dist has a newer key, so that copy of the policy goes unless the admin changed it
remove_sha1_exception() {
    local POLICY_FILE="/etc/crypto-policies/back-ends/apt-sequoia.config"
    if [ -f "${POLICY_FILE}" ] && sed 's/2026-02-01/2027-02-01/' /usr/share/apt/default-sequoia.config 2>/dev/null | cmp -s - "${POLICY_FILE}"; then
        rm -f "${POLICY_FILE}"
    fi
}

add_opensearch_repos() {
    local REPO_URL="https://artifacts.opensearch.org/releases/bundle" KEYRING="/usr/share/keyrings/opensearch-keyring"
    install_repo_key https://artifacts.opensearch.org/publickeys/opensearch-release.pgp "${KEYRING}"
    echo "deb [signed-by=${KEYRING}] ${REPO_URL}/opensearch/3.x/apt stable main" > /etc/apt/sources.list.d/opensearch-3.x.list
    [ "${INSTALL_FLUENT_BIT}" != "true" ] || echo "deb [signed-by=${KEYRING}] ${REPO_URL}/opensearch-dashboards/3.x/apt stable main" > /etc/apt/sources.list.d/opensearch-dashboards-3.x.list
}

add_dotnet_repo() {
    local KEY_NAME REPO_DIR
    if [ "$DIST" = "ubuntu" ]; then
        # install_dependencies updates the package lists after all the repositories are added
        add-apt-repository -y -n ppa:dotnet/backports
        return 0
    fi
    [ "$DIST" = "debian" ] || return 0

    # The repository package is installed only with a valid debsigs signature of a Microsoft key pinned by fingerprint (the 2025 key and the older release key)
    MICROSOFT_KEY_FINGERPRINTS="AA86F75E427A19DD33346403EE4D7792F748182B BC528686B50D79E339D3721CEB3E94ADBE1229CF"
    command -v ar >/dev/null 2>&1 || apt_install -yq binutils
    REPO_DIR="$(mktemp -d)"
    for KEY_NAME in microsoft.asc microsoft-2025.asc; do
        curl -fsSL "https://packages.microsoft.com/keys/${KEY_NAME}" | gpg --batch --dearmor >> "${REPO_DIR}/microsoft.gpg"
    done
    [ "$(primary_key_fingerprints "${REPO_DIR}/microsoft.gpg")" = "${MICROSOFT_KEY_FINGERPRINTS}" ] || { rm -rf "${REPO_DIR}"; die "unexpected Microsoft signing keys"; }
    curl -fsSL "https://packages.microsoft.com/config/${DIST}/${REV}/packages-microsoft-prod.deb" -o "${REPO_DIR}/packages-microsoft-prod.deb"
    # debsigs signs the archive members in their order, without the signature member itself
    ( cd "${REPO_DIR}" && mkdir -m 700 gnupg && ar x packages-microsoft-prod.deb \
        && ar t packages-microsoft-prod.deb | grep -v '^_gpg' | xargs cat \
        | GNUPGHOME="${REPO_DIR}/gnupg" gpg --batch --no-default-keyring --keyring "${REPO_DIR}/microsoft.gpg" --verify _gpgorigin - ) >/dev/null 2>&1 \
        || { rm -rf "${REPO_DIR}"; die "packages-microsoft-prod.deb is not signed with a Microsoft key"; }
    echo -e "Package: *\nPin: origin \"packages.microsoft.com\"\nPin-Priority: 1002" | tee /etc/apt/preferences.d/99microsoft-prod.pref
    dpkg --force-confnew -i "${REPO_DIR}/packages-microsoft-prod.deb"
    rm -rf "${REPO_DIR}"
}

# Sets the root password of a MySQL that install_dependencies installs
set_new_mysql_password() {
    MYSQL_SERVER_PASS=${MYSQL_SERVER_PASS:-"$(saved_mysql_password)"}
    if [ ! -d /var/lib/mysql/mysql ]; then
        MYSQL_FIRST_TIME_INSTALL="true"
        MYSQL_SERVER_PASS=${MYSQL_SERVER_PASS:-"$(random_string 12)"}
        # Before the installation of MySQL: if a later step fails, the next run needs it
        save_mysql_password "${MYSQL_SERVER_PASS}"
        return 0
    fi
    # MySQL keeps the databases of a removed installation and does not apply a new root password to them, so their own root password is needed; install-app.sh checks it
    MYSQL_SERVER_PASS=${MYSQL_SERVER_PASS:-"${DEBCONF_MYSQL_PASS}"}
    [ -n "${MYSQL_SERVER_PASS}" ] || die "/var/lib/mysql holds the databases of an earlier MySQL installation, a new root password would not apply to them.
Pass their root password in the MYSQL_SERVER_PASS environment variable, or move /var/lib/mysql away and run the installer again."
}

add_percona_repo() {
    # The repository package is pinned and verified by checksum; update the version and the sha256 of the file on repo.percona.com together
    local PERCONA_REPO_PACKAGE="percona-release_1.0-34.generic_all.deb" PERCONA_REPO_SHA256="10a419065480e4cd4ad6d1036e742832203e79ff537461115361ec2f7ff62e36" REPO_DIR
    REPO_DIR="$(mktemp -d)"
    curl -fsSL --retry 3 --retry-delay 2 "https://repo.percona.com/apt/${PERCONA_REPO_PACKAGE}" -o "${REPO_DIR}/${PERCONA_REPO_PACKAGE}"
    sha256sum -c - >/dev/null <<< "${PERCONA_REPO_SHA256}  ${REPO_DIR}/${PERCONA_REPO_PACKAGE}" \
        || { rm -rf "${REPO_DIR}"; die "${PERCONA_REPO_PACKAGE} does not match the pinned checksum"; }
    apt_install -yq gnupg2 lsb-release ca-certificates "${REPO_DIR}/${PERCONA_REPO_PACKAGE}"
    rm -rf "${REPO_DIR}"
    percona-release enable ps-84-lts release --scheme https
}

setup_percona() {
    MYSQL_PACKAGES=(percona-server-server percona-server-client)
    export PERCONA_TELEMETRY_DISABLE=1
    ! package_installed percona-server-server || return 0
    ! dependency_installed 'mariadb-server*' >/dev/null || die "MariaDB server packages are installed. Automatic replacement with Percona is not supported."
    add_percona_repo
    set_new_mysql_password
    set_debconf percona-server-server percona-server-server/root-pass password "${MYSQL_SERVER_PASS}"
    set_debconf percona-server-server percona-server-server/re-root-pass password "${MYSQL_SERVER_PASS}"
}

setup_mysql() {
    MYSQL_PACKAGES=(mysql-server mysql-client)
    # Earlier installers left the root password only in debconf; it is read before preseed_mysql_root_password replaces it
    DEBCONF_MYSQL_PASS=$(get_debconf_answer mysql-server/root_password)
    if dependency_installed 'mysql-server*' >/dev/null || package_installed mysql-community-server; then
        # A host that keeps Docs keeps its MySQL repository too
        [ "${PRESERVE_DOCS}" = true ] || upgrade_mysql_repo
    elif [ "$DIST" = "debian" ] && [ "$ARCH" = "arm64" ]; then
        # Oracle's Debian repository has no arm64 packages
        setup_percona
    else
        set_new_mysql_password
        # Ubuntu on arm64 takes MySQL 8.4 from the distribution, the repository has no arm64 build
        [ "$ARCH" != "amd64" ] || add_mysql_repo
        preseed_mysql_root_password "${MYSQL_SERVER_PASS}"
    fi
}

add_openresty_repo() {
    local OPENRESTY_KEY OPENRESTY_KEY_FINGERPRINT REPO_PATH="${DIST}" REPO_CODENAME REPO_COMPONENT="openresty"
    # The trixie dist is signed with the newer OpenResty key, the other dists still with the old one
    if [ "${DISTRIB_CODENAME}" = "trixie" ]; then
        OPENRESTY_KEY="pubkey2.gpg"; OPENRESTY_KEY_FINGERPRINT="4B35DCD2EA45C4E0783135BC8094BE9C9F4696A1"
    else
        OPENRESTY_KEY="pubkey.gpg"; OPENRESTY_KEY_FINGERPRINT="E52218E7087897DC6DEA6D6D97DB7443D5EDEB74"
    fi
    install_repo_key "https://openresty.org/package/${OPENRESTY_KEY}" /usr/share/keyrings/openresty.gpg "${OPENRESTY_KEY_FINGERPRINT}"
    # Temporary OpenResty codename fallback for Ubuntu 26.04, which has no dist yet
    REPO_CODENAME="${DISTRIB_CODENAME/resolute/noble}"
    [ "$ARCH" != "arm64" ] || REPO_PATH="arm64/${DIST}"
    [ "$DIST" != "ubuntu" ] || REPO_COMPONENT="main"
    echo "deb [signed-by=/usr/share/keyrings/openresty.gpg] https://openresty.org/package/${REPO_PATH} ${REPO_CODENAME} ${REPO_COMPONENT}" | tee /etc/apt/sources.list.d/openresty.list
}

add_fluent_bit_repo() {
    install_repo_key https://packages.fluentbit.io/fluentbit.key /usr/share/keyrings/fluentbit-keyring.gpg
    echo "deb [signed-by=/usr/share/keyrings/fluentbit-keyring.gpg] https://packages.fluentbit.io/$DIST/$DISTRIB_CODENAME $DISTRIB_CODENAME main" | tee /etc/apt/sources.list.d/fluent-bit.list
}

install_dependencies() {
    # The configs of the dependencies that the preserved Docs uses stay, also when a package is upgraded
    local CONF_OPTION="--force-confnew"
    [ "${PRESERVE_DOCS}" != true ] || CONF_OPTION="--force-confold"
    apt_get -y update
    apt_install -o DPkg::options::="${CONF_OPTION}" -yq \
        expect \
        nano \
        nodejs \
        gcc \
        make \
        "${MYSQL_PACKAGES[@]}" \
        redis-server \
        rabbitmq-server \
        ffmpeg

    if [ "$INSTALLATION_TYPE" != "community" ] && [ "${PRESERVE_DOCS}" = false ]; then
        apt_get install -yq postgresql
    fi
}

install_dotnet() {
    local RUNTIME_PACKAGE="aspnetcore-runtime-${DOTNET_VERSION}" RUNTIME_VERSION BUILD_DIR
    ! apt_install -yq "${RUNTIME_PACKAGE}" || return 0

    # Temporary fallback for Ubuntu 24.04: the runtime comes from Microsoft's script, and an empty package satisfies the dependency of the Apps packages
    run_remote_bash "https://dot.net/v1/dotnet-install.sh" --channel "${DOTNET_VERSION}" --runtime aspnetcore --install-dir /usr/share/dotnet
    ln -sf /usr/share/dotnet/dotnet /usr/bin/dotnet
    RUNTIME_VERSION=$(dotnet --list-runtimes | awk '$1 == "Microsoft.AspNetCore.App" {print $2}' | sort -V | tail -1)
    [ -n "${RUNTIME_VERSION}" ] || die "ASP.NET Core runtime installation failed"

    # A private directory, so no other local user can plant maintainer scripts into the package installed as root
    BUILD_DIR="$(mktemp -d)"
    mkdir -p "${BUILD_DIR}/${RUNTIME_PACKAGE}/DEBIAN"
    printf "Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: local\nDescription: Provides ASP.NET Core %s Runtime\n" \
        "${RUNTIME_PACKAGE}" "${RUNTIME_VERSION}" "$ARCH" "${DOTNET_VERSION}" > "${BUILD_DIR}/${RUNTIME_PACKAGE}/DEBIAN/control"
    dpkg-deb --build "${BUILD_DIR}/${RUNTIME_PACKAGE}" "${BUILD_DIR}/${RUNTIME_PACKAGE}.deb"
    dpkg -i "${BUILD_DIR}/${RUNTIME_PACKAGE}.deb"
    rm -rf "${BUILD_DIR}"
}

install_opensearch() {
    local PLUGIN_TOOL="/usr/share/opensearch/bin/opensearch-plugin"
    if ! package_installed opensearch; then
        apt_install -yq "opensearch=${OPENSEARCH_VERSION}"
    elif dpkg --compare-versions "$(dpkg-query -W -f='${Version}' opensearch)" ne "${OPENSEARCH_VERSION}"; then
        # install-app.sh upgrades OpenSearch, which does not start with a plugin of another version
        ! "${PLUGIN_TOOL}" list | grep -q ingest-attachment || "${PLUGIN_TOOL}" remove -s ingest-attachment
        systemctl restart opensearch || true
    fi
}

install_fluent_bit() {
    apt_install -o DPkg::options::="--force-confnew" -yq "opensearch-dashboards=${DASHBOARDS_VERSION}" fluent-bit
}

print_title "INSTALL PREREQUISITES"

detect_preserved_docs
DOCS_APT_OPTIONS=()
[ "${PRESERVE_DOCS}" != true ] || pin_docs_packages
exclude_dependencies_from_auto_upgrades

# The fonts package is in contrib, which is not enabled on every Debian
if [ "$DIST" = "debian" ] && [ "$(apt-cache search ttf-mscorefonts-installer | wc -l)" -eq 0 ]; then
    echo "deb http://deb.debian.org/debian/ $DISTRIB_CODENAME main contrib" >> /etc/apt/sources.list
fi
remove_sha1_exception
apt_get -y update

if [ -n "$PRODUCT_VERSION" ] && ! apt-cache madison "$package" | awk '{print $3}' | grep -Eq "^${PRODUCT_VERSION}([.-]|$)"; then
    die "requested ${product_name} version ${PRODUCT_VERSION} not found in repository."
fi

# The packages below start OpenSearch before apps-configuration sets this timeout (install/common/product-configuration, keep in sync): when it is upgraded, or when a failed run left it half-configured; the package then also needs the directory in /run, which systemd deleted
mkdir -p /etc/systemd/system/opensearch.service.d /run/opensearch
printf '[Service]\nTimeoutStartSec=900\n' > /etc/systemd/system/opensearch.service.d/10-startup-timeout.conf
systemctl daemon-reload

package_installed debconf-utils || apt_install -yq debconf-utils
command -v locale-gen &>/dev/null || apt_install -yq locales
locale-gen en_US.UTF-8

export OPENSEARCH_JAVA_HOME="${OPENSEARCH_JAVA_HOME:-/usr/share/opensearch/jdk}"
# Only the package scripts need it (the security plugin is removed afterwards); the fixed prefix satisfies the password policy
export OPENSEARCH_INITIAL_ADMIN_PASSWORD="Aa1!$(random_string 16)"

add_opensearch_repos
# The first apt-get install configures an Apps that a failed run left; the one in the NodeSource script would be stopped in the middle by its time limit
[ "${RESUME_PRODUCT_INSTALL}" = false ] || nodesource_repo_added "${NODE_VERSION}" || apt_install -o DPkg::options::="--force-confnew" -yq --fix-broken
# Also when Docs is preserved: an installed older nodejs has to be upgraded to the version Apps requires
add_nodesource_repo "${NODE_VERSION}"
add_dotnet_repo
setup_mysql
# An existing redis.list is refreshed too, so a host that keeps Docs does not go on trusting the revoked key
if [ "$DIST" = "ubuntu" ] && { [ "${PRESERVE_DOCS}" = false ] || ! package_installed redis-server || [ -f /etc/apt/sources.list.d/redis.list ]; }; then
    add_redis_repo
fi
add_openresty_repo
[ "${INSTALL_FLUENT_BIT}" != "true" ] || add_fluent_bit_repo
set_debconf ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true
[ "${PRESERVE_DOCS}" = true ] || limit_rabbitmq_to_loopback

install_dependencies
install_dotnet
install_opensearch
[ "${INSTALL_FLUENT_BIT}" != "true" ] || install_fluent_bit
