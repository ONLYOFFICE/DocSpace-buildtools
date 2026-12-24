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
EPEL_URL="https://dl.fedoraproject.org/pub/epel"
# Fingerprints of the EPEL signing keys by major release, from ${EPEL_URL}/RPM-GPG-KEY-EPEL-<release>
declare -gA EPEL_KEY_FINGERPRINTS=([8]="94E279EB8D8F25B21810ADF121EA45AB2F86D6A1" [9]="FF8AD1344597106ECE813B918A3872BF3228467C" [10]="7D8D15CBFC4E62688591FB2633D98517E37ED158")

# Installs packages without moving those that the preserved Docs runs on: rpm_install [option]... <package>...
rpm_install() {
    ${package_manager} "${DOCS_RPM_OPTIONS[@]}" -y install "$@"
}

# Keeps the Redis and the MySQL that the host of the preserved Docs already has
keep_docs_servers() {
    local PACKAGE_NAME
    for PACKAGE_NAME in redis valkey; do
        ! package_installed "${PACKAGE_NAME}" || REDIS_PACKAGE="${PACKAGE_NAME}"
    done
    if package_installed mysql-server || package_installed mysql-community-server; then
        KEEP_MYSQL=true
    fi
}

# Imports an rpm signing key only when the key file holds just the pinned primary key: import_pinned_rpm_key <URL> <fingerprint>
import_pinned_rpm_key() {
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

# Runs an install command on a downloaded package, only when the package carries a valid signature of an imported key: install_signed_rpm <URL> <install command>...
install_signed_rpm() {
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

add_epel_repo() {
    ! package_installed epel-release || return 0
    { import_pinned_rpm_key "${EPEL_URL}/RPM-GPG-KEY-EPEL-${REV}" "${EPEL_KEY_FINGERPRINTS[$REV]}" \
        && install_signed_rpm "${EPEL_URL}/epel-release-latest-${REV}.noarch.rpm" rpm -ivh; } || true
}

# Installs ladspa of EPEL 10 on RHEL 9 and later
install_ladspa() {
    local PACKAGES_URL="${EPEL_URL}/10/Everything/${ARCH}/Packages/l" PACKAGE_FILE
    [ "${PRESERVE_DOCS}" = false ] || ! package_installed ladspa || return 0
    PACKAGE_FILE=$(curl -fsSL "${PACKAGES_URL}/" | grep -oP 'ladspa-[0-9].*?\.rpm' | sort -V | tail -n 1)
    [ -n "${PACKAGE_FILE}" ] || die "ladspa package not found for ${ARCH}"
    import_pinned_rpm_key "${EPEL_URL}/RPM-GPG-KEY-EPEL-10" "${EPEL_KEY_FINGERPRINTS[10]}" || exit 1
    install_signed_rpm "${PACKAGES_URL}/${PACKAGE_FILE}" rpm_install || exit 1
}

add_mysql_repo() {
    local LTS_REPO="mysql-8.4-lts-community" PACKAGE_PREFIX="mysql84-community-release-el${REV}-" FEDORA_RELEASE="$REV" REPO_DIR REPO_PACKAGE CANDIDATE
    if [ "$DIST" = "fedora" ]; then
        # MySQL publishes no release RPM past fc43 yet, so newer Fedora uses the fc43 repository
        [ "$REV" -lt 44 ] || FEDORA_RELEASE="43"
        PACKAGE_PREFIX="mysql84-community-release-fc${FEDORA_RELEASE}-"
    elif [ "$REV" -lt 10 ]; then
        # EL8 and EL9 have MySQL as a module too, which hides the packages of the repository
        dnf "${DOCS_RPM_OPTIONS[@]}" remove -y @mysql
        dnf module -y reset mysql
        dnf module -y disable mysql
    fi

    # The release package is installed only with a valid signature of the MySQL key, which is pinned by its checksum
    # RPM-GPG-KEY-mysql-2025 is the 2023 key (BCA43417C3B485DD128EC6D4B7B3B788A8D3785C) with its expiry moved to 2027-10-23; the -2023 file expired in 2025 and Sequoia-based rpm (EL10, Fedora) rejects it
    MYSQL_KEY_SHA256="a4bcd9f16a53cc763f87b9955dbcdced33c7aa90296b157eb6ceef0f156f4327"
    REPO_PACKAGE="${PACKAGE_PREFIX}$(curl -fsSL https://repo.mysql.com | grep -oP "${PACKAGE_PREFIX}\K.*" | grep -o '^[^.]*' | sort -n | tail -n1).noarch.rpm"
    REPO_DIR=$(mktemp -d)
    curl -fsSL -o "${REPO_DIR}/RPM-GPG-KEY-mysql-2025" https://repo.mysql.com/RPM-GPG-KEY-mysql-2025 \
        && sha256sum -c - >/dev/null <<< "${MYSQL_KEY_SHA256}  ${REPO_DIR}/RPM-GPG-KEY-mysql-2025" \
        && rpm --import "${REPO_DIR}/RPM-GPG-KEY-mysql-2025" \
        || { rm -rf "${REPO_DIR}"; die "the MySQL signing key could not be downloaded or does not match its checksum"; }
    if curl -fsSL -o "${REPO_DIR}/${REPO_PACKAGE}" "https://repo.mysql.com/${REPO_PACKAGE}"; then
        rpmkeys -D "_pkgverify_level all" --checksig "${REPO_DIR}/${REPO_PACKAGE}" >/dev/null \
            || { rm -rf "${REPO_DIR}"; die "${REPO_PACKAGE} is not signed with the MySQL key"; }
        rpm_install "${REPO_DIR}/${REPO_PACKAGE}" || true
    else
        # Not fatal: an already installed release package still provides the repository checked below
        warn "${REPO_PACKAGE} could not be downloaded from repo.mysql.com"
    fi
    rm -rf "${REPO_DIR}"

    yum-config-manager --disable 'mysql*' >/dev/null 2>&1 || true
    yum-config-manager --enable "${LTS_REPO}" >/dev/null 2>&1 || die "failed to enable ${LTS_REPO} repo"
    [ "$DIST" != "fedora" ] || sed -i "s/\$releasever/${FEDORA_RELEASE}/g" /etc/yum.repos.d/mysql-community*.repo
    CANDIDATE="$(dnf repoquery -q --available --repo="${LTS_REPO}" --queryformat='%{version}\n' mysql-community-server 2>/dev/null | grep -E '^[0-9]' | sort -V | tail -n1)"
    [[ "${CANDIDATE}" == 8.4.* ]] || die "mysql-community-server 8.4.x not available for ${DIST}${REV}, found: '${CANDIDATE}'"
}

add_opensearch_repos() {
    local REPO_URL="https://artifacts.opensearch.org/releases/bundle"
    curl -fsSL "${REPO_URL}/opensearch/3.x/opensearch-3.x.repo" -o /etc/yum.repos.d/opensearch-3.x.repo
    [ "${INSTALL_FLUENT_BIT}" != "true" ] || curl -fsSL "${REPO_URL}/opensearch-dashboards/3.x/opensearch-dashboards-3.x.repo" -o /etc/yum.repos.d/opensearch-dashboards-3.x.repo
}

add_nginx_repo() {
    cat > /etc/yum.repos.d/nginx.repo <<END
[nginx-stable]
name=nginx stable repo
baseurl=https://nginx.org/packages/centos/$REV/\$basearch/
gpgcheck=1
enabled=1
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true
END
}

add_openresty_repo() {
    local REPO_RELEASE="" REPO_FILE="openresty.repo"
    if [ "$DIST" = "fedora" ]; then
        # OpenResty has no builds for Fedora 37 and later
        [ "$REV" -lt 37 ] || REPO_RELEASE="36"
    elif [ "$REV" -ge 9 ]; then
        REPO_FILE="openresty2.repo"
        # The EL9 builds install on EL10
        [ "$REV" != "10" ] || REPO_RELEASE="9"
    fi
    curl -fsSL -o /etc/yum.repos.d/openresty.repo "https://openresty.org/package/${DIST/redhat/rhel}/${REPO_FILE}"
    [ -z "${REPO_RELEASE}" ] || sed -i "s/\$releasever/${REPO_RELEASE}/g" /etc/yum.repos.d/openresty.repo
}

# RHEL 8 takes ffmpeg from RPM Fusion and the libraries it needs from CodeReady Builder
add_rhel8_repos() {
    BUILDER_REPO=$(dnf -q repolist all | awk "/^codeready-builder-for-rhel-8-${ARCH}-rpms/ {print \$1; exit} /^codeready-builder-for-rhel-8-rhui-rpms/ {print \$1; exit}")
    [ -z "${BUILDER_REPO}" ] || subscription-manager repos --enable="${BUILDER_REPO}" || true
    import_pinned_rpm_key "https://download1.rpmfusion.org/free/el/RPM-GPG-KEY-rpmfusion-free-el-${REV}" "837935CD19E123AA7F8A8E69979F0C69158B3811" || exit 1
    install_signed_rpm "https://download1.rpmfusion.org/free/el/rpmfusion-free-release-${REV}.noarch.rpm" rpm_install || exit 1
}

install_dependencies() {
    # nodejs is never excluded, so it is upgraded as on Debian
    local PACKAGE_NAME PACKAGES=(nodejs) INSTALL_OPTIONS=(--enablerepo=opensearch-3.x)
    if [ "$DIST" = "fedora" ] || [ "$REV" -ge 10 ]; then
        INSTALL_OPTIONS+=(--setopt=install_weak_deps=False)
    fi
    [ -z "${BUILDER_REPO}" ] || INSTALL_OPTIONS+=("--enablerepo=${BUILDER_REPO}")
    [ "$DIST" = "fedora" ] || PACKAGES+=(epel-release)
    [ "${KEEP_MYSQL}" = true ] || PACKAGES+=(mysql-community-server)
    for PACKAGE_NAME in python3 "aspnetcore-runtime-${DOTNET_VERSION}" "opensearch-${OPENSEARCH_VERSION}" \
        rabbitmq-server "${REDIS_PACKAGE}" SDL2 expect; do
        # An excluded installed package cannot also be an install target
        [ "${PRESERVE_DOCS}" = false ] || ! package_installed "${PACKAGE_NAME}" || continue
        PACKAGES+=("${PACKAGE_NAME}")
    done
    rpm_install "${INSTALL_OPTIONS[@]}" "${PACKAGES[@]}"
}

install_fluent_bit() {
    # The script of Fluent Bit does not support Fedora
    if [ "$DIST" = "fedora" ] || ! FLUENT_BIT_INSTALL_YUM_PARAMETERS="${DOCS_RPM_OPTIONS[*]}" run_remote_bash "https://raw.githubusercontent.com/fluent/fluent-bit/master/install.sh"; then
        rpm_install fluent-bit
    fi
    rpm_install "opensearch-dashboards-${DASHBOARDS_VERSION}" --enablerepo=opensearch-dashboards-3.x
}

configure_selinux() {
    command -v semanage >/dev/null 2>&1 || rpm_install policycoreutils-python-utils
    command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled && [ "$(getenforce 2>/dev/null)" = "Enforcing" ] || return 0
    if [ "${ALLOW_HTTPD_T_PERMISSIVE:-false}" = "true" ]; then
        semanage permissive -a httpd_t
    else
        warn "SELinux is enforcing. Not making httpd_t permissive automatically; set ALLOW_HTTPD_T_PERMISSIVE=true only if AVC logs show it is required."
    fi
}

print_title "INSTALL PREREQUISITES"

detect_preserved_docs
DOCS_RPM_OPTIONS=()
KEEP_MYSQL=false
if [ "${PRESERVE_DOCS}" = true ]; then
    # The packages that the preserved Docs runs on stay at their installed versions
    DOCS_RPM_OPTIONS=("${DOCS_RUNTIME_PACKAGES[@]/#/--exclude=}")
    keep_docs_servers
fi

${package_manager} clean all
if [ "${PRESERVE_DOCS}" = false ] || ! package_installed yum-utils; then
    rpm_install yum-utils
fi

if [ -n "$PRODUCT_VERSION" ] && ! ${package_manager} list --showduplicates "$package" | awk '{print $2}' | grep -Eq "^${PRODUCT_VERSION}([.-]|$)"; then
    die "requested ${product_name} version ${PRODUCT_VERSION} not found in repository."
fi
! rpm -qa | grep 'mariadb.*config' | grep -qv 'connector' || die "to continue the installation, you need to remove MariaDB"

[ "$DIST" = "fedora" ] || add_epel_repo
# crypto-policies with the rpm-sequoia back-end (EL 9.7+) trusts SHA-1 package signatures in every policy, so only an older EL9 still weakens the host-wide policy
if [ "$REV" = "9" ] && ! grep -qs '^sha1.collision_resistance = "always"' /etc/crypto-policies/back-ends/rpm-sequoia.config; then
    update-crypto-policies --set DEFAULT:SHA1
fi
[ "$DIST" != "redhat" ] || [ "$REV" -lt 9 ] || install_ladspa

if [ "$DIST" != "fedora" ] && { [ "${PRESERVE_DOCS}" = false ] || ! package_installed rabbitmq-server; }; then
    add_rabbitmq_repo "${REV}" || exit 1
    enable_rabbitmq_feature_flags
    setup_erlang "${REV}" "${DOCS_RPM_OPTIONS[@]}"
fi

# Also when Docs is preserved: an installed older nodejs has to be upgraded to the version Apps requires
run_remote_bash "https://rpm.nodesource.com/setup_${NODE_VERSION}.x"

if [ "${KEEP_MYSQL}" = false ]; then
    add_mysql_repo
    # Databases kept from a removed MySQL ignore a new root password, so install-app.sh connects to them like to an installed MySQL
    package_installed mysql-community-server || [ -d /var/lib/mysql/mysql ] || MYSQL_FIRST_TIME_INSTALL="true"
fi

export OPENSEARCH_JAVA_HOME="${OPENSEARCH_JAVA_HOME:-/usr/share/opensearch/jdk}"
# Only the package scripts need it (the security plugin is removed afterwards); the fixed prefix satisfies the password policy
export OPENSEARCH_INITIAL_ADMIN_PASSWORD="Aa1!$(random_string 16)"

add_opensearch_repos
[ "$DIST" = "fedora" ] || [ "${PRESERVE_DOCS}" = true ] || add_nginx_repo
add_openresty_repo
BUILDER_REPO=""
[ "$DIST$REV" != "redhat8" ] || add_rhel8_repos
[ "${PRESERVE_DOCS}" = true ] || limit_rabbitmq_to_loopback

install_dependencies
# These packages can upgrade OpenSSL past the installed OpenSSH; repair it now so a failure below does not leave the host without SSH
repair_openssh_after_openssl_upgrade
[ "${INSTALL_FLUENT_BIT}" != "true" ] || install_fluent_bit
configure_selinux

# PostgreSQL is needed only when installing Docs, not when reusing it
if [ "$INSTALLATION_TYPE" != "community" ] && [ "${PRESERVE_DOCS}" = false ]; then
    install_postgresql
fi

# The packages installed after the prerequisites may have upgraded OpenSSL as well
repair_openssh_after_openssl_upgrade
