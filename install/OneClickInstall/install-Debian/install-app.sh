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

update_docs() {
    if package_installed "${DOCS_PACKAGE}"; then
        apt_get install -y --only-upgrade "${DOCS_PACKAGE}"
        return 0
    fi
    # install_docs installs the other edition
    apt_get remove -yq "${DS_INSTALLED_PKG_NAME}"
    RECONFIGURE_PRODUCT="true"
    DOCUMENT_SERVER_INSTALLED="false"
}

install_docs() {
    DS_JWT_ENABLED=${DS_JWT_ENABLED:-true}
    DS_JWT_SECRET=$(docs_jwt_secret "$DS_JWT_SECRET")
    DS_JWT_HEADER=$(docs_jwt_header "$DS_JWT_HEADER")
    set_debconf "${DOCS_PACKAGE}" "$DS_COMMON_NAME/listenaddress" string "127.0.0.1:${DS_PORT:-8083}"
    preseed_docs_jwt "${DOCS_PACKAGE}"
    if [ "$INSTALLATION_TYPE" != "community" ]; then
        # The package answers leave the database host at localhost
        setup_docs_db localhost
        preseed_docs_db "${DOCS_PACKAGE}"
    fi

    apt_get install -yq "${DOCS_PACKAGE}"
    mkdir -p "${OWN_DOCS_FILE%/*}"
    touch "${OWN_DOCS_FILE}"
    disable_nginx_default_sites openresty
}

install_product() {
    local INSTALL_CODE=0 CLEAR_COMMANDS
    set_debconf "${package}" "${package}/db-host" string "$MYSQL_SERVER_HOST"
    set_debconf "${package}" "${package}/db-port" string "$MYSQL_SERVER_PORT"
    set_debconf "${package}" "${package}/db-name" string "$MYSQL_SERVER_DB_NAME"
    set_debconf "${package}" "${package}/db-user" string "$MYSQL_SERVER_USER"
    set_debconf "${package}" "${package}/db-pwd" password "$MYSQL_SERVER_PASS"

    apt_install -y "${package}${PRODUCT_VERSION:+*=${PRODUCT_VERSION}}" || INSTALL_CODE=$?
    # Upgrades read the database settings from the configuration files, so the administrative credentials are dropped whatever the result
    CLEAR_COMMANDS=$(printf "SET ${package}/%s\n" db-host db-name db-user db-pwd db-port)
    # The second pass rewrites config.dat once more, so its config.dat-old backup no longer holds a value preseeded by an earlier run
    debconf-communicate "${package}" <<< "${CLEAR_COMMANDS}" >/dev/null || true
    debconf-communicate "${package}" <<< "${CLEAR_COMMANDS}" >/dev/null || true
    [ "${INSTALL_CODE}" -eq 0 ] || die "installation of ${package} failed"
}

update_product() {
    local CURRENT_VERSION CANDIDATE_VERSION
    CURRENT_VERSION=$(dpkg-query -W -f='${Version}' "${package}" 2>/dev/null) || true
    CANDIDATE_VERSION=$(apt-cache show --no-all-versions "${package}" 2>/dev/null | awk '/^Version:/{print $2; exit}')
    if [ -z "${CURRENT_VERSION}" ]; then # (DS v4.0.0) take over an installation made before the rename to ONLYOFFICE Apps
        apt_install -o DPkg::options::="--force-confnew" -y "${package}" "opensearch=${OPENSEARCH_VERSION}"
    elif dpkg --compare-versions "${CURRENT_VERSION}" lt "${CANDIDATE_VERSION}"; then
        apt_install -o DPkg::options::="--force-confnew" -y --only-upgrade "${package}" "opensearch=${OPENSEARCH_VERSION}"
    elif [ "${RECONFIGURE_PRODUCT}" = "true" ]; then
        dpkg-reconfigure "${package}"
    fi
}

print_title "INSTALL APP"

apt_get -y update

DOCS_PACKAGE=$(docs_package_name "$INSTALLATION_TYPE")
if [ "$UPDATE" = "true" ] && [ "$DOCUMENT_SERVER_INSTALLED" = "true" ] && [ "${PRESERVE_DOCS}" = false ]; then
    update_docs
fi

if [ "${MYSQL_FIRST_TIME_INSTALL}" != "true" ] && [ "$PRODUCT_INSTALLED" = "false" ]; then
    wait_for_mysql
    find_mysql_password MYSQL_SERVER_PASS "${DEBCONF_MYSQL_PASS}"
fi

[ "$DOCUMENT_SERVER_INSTALLED" != "false" ] || install_docs
[ "$MAKESWAP" != "true" ] || make_swap "/${product}_swapfile"

if [ "$PRODUCT_INSTALLED" = "false" ]; then
    install_product
elif [ "$UPDATE" = "true" ]; then
    update_product
fi
# Only the run after a failed one needs the mark: a Docs found after a later removal of Apps may be another one
rm -f -- "${OWN_DOCS_FILE}"

wait_for_ready 5007

echo ""
echo "$RES_INSTALL_SUCCESS"
echo "$RES_QUESTIONS"
echo ""
