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
declare -F wait_for_ready >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

# Prints the packages other than Docs that still record /etc/onlyoffice with an owner other than root:root
config_dir_holders() {
    local CONFIG_DIR="/etc/${package_sysname}" OWNERS OWNER HOLDERS=""
    OWNERS=$(rpm -qf --qf '%{NAME}\n' "${CONFIG_DIR}" 2>/dev/null) || return 0
    for OWNER in ${OWNERS}; do
        [[ "${OWNER}" != "${package_sysname}"-documentserver* ]] || continue
        rpm -q --dump "${OWNER}" | awk -v dir="${CONFIG_DIR}" '$1 == dir && ($6 != "root" || $7 != "root") { found = 1 } END { exit !found }' \
            && HOLDERS+="${HOLDERS:+ }${OWNER}"
    done
    echo "${HOLDERS}"
}

update_docs() {
    if ! package_installed "${DOCS_PACKAGE}"; then
        # install_docs installs the other edition
        ${package_manager} -y remove "${DS_INSTALLED_PKG_NAME}" --setopt=clean_requirements_on_remove=false
        DOCUMENT_SERVER_INSTALLED="false"
        RECONFIGURE_PRODUCT="true"
    elif [ "${PRODUCT_INSTALLED}" = "false" ]; then
        # The run after a failed one: --nobest as in install_docs, and the update changes the installation time that the mark holds
        ${package_manager} -y update "${DOCS_PACKAGE}" --nobest
        mark_own_docs "${DOCS_PACKAGE}"
    elif [ -n "$(config_dir_holders)" ]; then
        # Docs 10.0.3+ declares /etc/onlyoffice as root:root, which conflicts with the owner an older Apps or DocSpace package recorded, so Docs is updated after the Apps packages replace it
        DOCS_UPDATE_DEFERRED="true"
        RECONFIGURE_PRODUCT="true"
    else
        ${package_manager} -y update "${DOCS_PACKAGE}"
    fi
}

# Prints the last temporary root password that MySQL wrote to its log
logged_mysql_password() {
    grep "temporary password" /var/log/mysqld.log 2>/dev/null | awk 'END {print $NF}'
}

# Checks that the root password of MySQL is still the temporary one, which allows nothing but its change
mysql_password_is_temporary() {
    local TEMPORARY_PASSWORD
    TEMPORARY_PASSWORD=$(logged_mysql_password)
    [ -n "${TEMPORARY_PASSWORD}" ] && mysql_password_works "${TEMPORARY_PASSWORD}" --connect-expired-password && ! mysql_password_works "${TEMPORARY_PASSWORD}"
}

# Replaces the temporary root password of a new MySQL, which stays readable in its log
set_mysql_root_password() {
    local TEMPORARY_PASSWORD
    TEMPORARY_PASSWORD=$(logged_mysql_password)
    until mysqladmin ping -u root --silent; do
        sleep 1
    done
    # A temporary password allows nothing but its change, so a login that works is not one
    ! MYSQL_PWD="${TEMPORARY_PASSWORD}" mysql -u "${MYSQL_SERVER_USER}" -e ";" >/dev/null 2>&1 || return 0

    # The fixed prefix satisfies the default password policy; random_string has no ; and =, which break connection strings
    MYSQL_ROOT_PASS=${MYSQL_ROOT_PASS:-"Aa1_$(random_string 20)"}
    # MySQL reads a backslash in SQL by its sql_mode, which a session with a temporary password can neither show nor change
    [[ "${MYSQL_ROOT_PASS}" != *[\\\']* ]] || die "MYSQL_ROOT_PASS must not have a backslash or a single quote, as the installer sets it as the password of a new MySQL."
    # Before the change: a run that stops in between would lose it
    save_mysql_password "${MYSQL_ROOT_PASS}"
    # The passwords go through the environment and stdin, so they never appear in a command line
    MYSQL_PWD="${TEMPORARY_PASSWORD}" mysql --connect-expired-password -u "${MYSQL_SERVER_USER}" >/dev/null 2>&1 \
        <<< "ALTER USER '${MYSQL_SERVER_USER}'@'localhost' IDENTIFIED WITH caching_sha2_password BY '${MYSQL_ROOT_PASS}'" \
        || { remove_saved_mysql_password; die "MySQL refused the new root password. Check ~/.my.cnf for an old password, and if you set MYSQL_ROOT_PASS, check it against the password policy of MySQL. Then run the installer again."; }
}

# Disables the default sites of nginx, which take port 80 from OpenResty
disable_nginx_default_server() {
    if grep -qs "server {" /etc/nginx/nginx.conf; then
        [ -f /etc/nginx/nginx.conf.bak ] || cp -f /etc/nginx/nginx.conf /etc/nginx/nginx.conf.bak
        echo "Note: removed default server block from /etc/nginx/nginx.conf to avoid conflict with openresty (backup: /etc/nginx/nginx.conf.bak)."
        remove_nginx_default_server
    fi
    if [ -e /etc/nginx/conf.d/default.conf ]; then
        mv -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
        echo "Note: nginx default site disabled to avoid conflict with openresty."
    fi
    systemctl reload-or-restart nginx
}

install_docs() {
    DS_COMMON_NAME=${DS_COMMON_NAME:-ds}
    DS_PORT=${DS_PORT:-8083}
    JWT_SECRET=$(docs_jwt_secret "$JWT_SECRET")
    JWT_HEADER=$(docs_jwt_header "$JWT_HEADER")
    # The scripts of the package read these settings
    export DS_PORT LISTEN_ADDRESS="127.0.0.1:${DS_PORT}" JWT_ENABLED="${JWT_ENABLED:-true}" JWT_SECRET JWT_HEADER

    [ "$INSTALLATION_TYPE" = "community" ] || setup_docs_db "${DS_DB_HOST:-localhost}"
    # RHEL 8 cannot always install the newest dependencies
    ${package_manager} -y install "${DOCS_PACKAGE}" --nobest
    mark_own_docs "${DOCS_PACKAGE}"
    disable_nginx_default_server
    configure_docs "${DOCS_PACKAGE}"
}

install_package() {
    local PACKAGE_VERSION="${PRODUCT_VERSION}"
    # The fourth number of a version is the release of the package
    [[ ! "${PACKAGE_VERSION}" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || PACKAGE_VERSION="${PACKAGE_VERSION%.*}-${PACKAGE_VERSION##*.}"
    ${package_manager} install -y "${PRODUCT_RPM_OPTIONS[@]}" "${package}${PACKAGE_VERSION:+-${PACKAGE_VERSION}}"
}

# Configures Apps and removes the unconfigured mark, which the configuration script of an earlier package leaves in place: configure_product [parameter]...
configure_product() {
    "${product}-configuration" "$@"
    rm -f -- "${UNCONFIGURED_FILE}"
}

install_product() {
    install_package
    db_connection_checksum > "${UNCONFIGURED_FILE}"
    # The password goes through the environment, which keeps it off the command line
    DB_PWD="${MYSQL_ROOT_PASS}" configure_product -mysqlh "${MYSQL_SERVER_HOST}" -mysqlport "${MYSQL_SERVER_PORT}" -mysqld "${MYSQL_SERVER_DB_NAME}" -mysqlu "${MYSQL_SERVER_USER}"
}

update_product() {
    local UPDATE_CODE=0
    if ! package_installed "${package}"; then # (DS v4.0.0) take over an installation made before the rename to ONLYOFFICE Apps
        install_package
        : > "${UNCONFIGURED_FILE}"
    else
        ${package_manager} check-update "${package}" || UPDATE_CODE=$?
        # Exit code 100 means that an update is pending
        [ "${UPDATE_CODE}" -eq 100 ] || [ "${RECONFIGURE_PRODUCT}" = "true" ] || return 0
        # Before the update, as its scripts stop the services of Apps
        : > "${UNCONFIGURED_FILE}"
        ${package_manager} update -y "${PRODUCT_RPM_OPTIONS[@]}" "${package}"
    fi
    # With a deferred Docs update the configuration runs once, after Docs, since the Docs package resets the owner of the shared Data directory
    [ "${DOCS_UPDATE_DEFERRED}" = "true" ] || configure_product
}

print_title "INSTALL APP"

# The services of a preserved Docs keep their own boot settings
if [ "${PRESERVE_DOCS}" = true ]; then
    systemctl start rabbitmq-server "${REDIS_PACKAGE}" mysqld
else
    start_services rabbitmq-server "${REDIS_PACKAGE}" mysqld
    if [ "$INSTALLATION_TYPE" != "community" ]; then
        start_services postgresql
        # install-preq.sh changed the login rules, a running server applies them after a reload
        reload_postgresql
        repair_docs_db_login
    fi
fi

DOCS_PACKAGE=$(docs_package_name "$INSTALLATION_TYPE")
DOCS_UPDATE_DEFERRED="false"
if [ "$PRODUCT_INSTALLED" = "false" ] && [ "$DOCUMENT_SERVER_INSTALLED" = "true" ] && [ "${PRESERVE_DOCS}" = false ]; then
    update_docs
    # The failed run may have stopped before it configured this Docs, so install_docs goes through all its steps again
    DOCUMENT_SERVER_INSTALLED="false"
elif [ "$UPDATE" = "true" ] && [ "$DOCUMENT_SERVER_INSTALLED" = "true" ] && [ "${PRESERVE_DOCS}" = false ]; then
    update_docs
fi

if [ "${MYSQL_FIRST_TIME_INSTALL}" = "true" ]; then
    set_mysql_root_password
elif [ "$PRODUCT_INSTALLED" = "false" ]; then
    wait_for_mysql
    if mysql_password_is_temporary; then
        # Nobody has set the root password yet, for example the run that installed this MySQL stopped before that
        set_mysql_root_password
    else
        # Earlier installers made the root password from the temporary one
        find_mysql_password MYSQL_ROOT_PASS "$(logged_mysql_password | sed 's/[;=]/%/g')"
    fi
fi

[ "$DOCUMENT_SERVER_INSTALLED" != "false" ] || install_docs
[ "$MAKESWAP" != "true" ] || make_swap "/${product}_swapfile"

# dnf5 of Fedora takes --allowerasing only after the name of the command
PRODUCT_RPM_OPTIONS=("${DOCS_RPM_OPTIONS[@]}" --best)
[ "${PRESERVE_DOCS}" = true ] || PRODUCT_RPM_OPTIONS+=(--allowerasing)
[ "$DIST" != "centos" ] || PRODUCT_RPM_OPTIONS+=(--enablerepo=crb)
if [ "$PRODUCT_INSTALLED" = "false" ]; then
    install_product
elif [ "$UPDATE" = "true" ]; then
    update_product
else
    configure_product
fi

CONFIG_DIR_HOLDERS=""
if [ "${DOCS_UPDATE_DEFERRED}" = "true" ]; then
    # The Apps step may not have replaced the package that holds the directory, so the update is skipped rather than failing halfway
    CONFIG_DIR_HOLDERS=$(config_dir_holders)
    [ -n "${CONFIG_DIR_HOLDERS}" ] || ${package_manager} -y update "${DOCS_PACKAGE}"
    configure_product
fi
# Only the run after a failed one needs the mark: a Docs found after a later removal of Apps may be another one
rm -f -- "${OWN_DOCS_FILE}"

repair_openssh_after_openssl_upgrade

# An unapplied Docs update must not end as success
[ -z "${CONFIG_DIR_HOLDERS}" ] || die "${DOCS_PACKAGE} not updated: /etc/${package_sysname} is held by ${CONFIG_DIR_HOLDERS}; update it and run the installer again."

wait_for_ready 5007

echo ""
echo "$RES_INSTALL_SUCCESS"
echo "$RES_QUESTIONS"
echo ""
