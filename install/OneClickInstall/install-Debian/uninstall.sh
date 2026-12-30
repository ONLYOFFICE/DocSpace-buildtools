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
declare -F limit_rabbitmq_to_loopback >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

print_title "UNINSTALL ${product_name}"

# A Docs that stays after a failed installation of Apps belongs to the user from now on
forget_own_docs() {
    rm -f -- "/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.own"
}

# Removed Apps packages may still have configuration files to purge.
mapfile -t PACKAGES_TO_UNINSTALL < <(dpkg -l | awk '{print $2}' | grep -E "^(${package}|${legacy_product})(-|:|$)" || true)
if [ "${#PACKAGES_TO_UNINSTALL[@]}" -eq 0 ] \
    && [ ! -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.bak" ] \
    && [ ! -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.ssl.bak" ]; then
    forget_own_docs
    echo "No Apps packages to uninstall."
    return 0
fi

# Ask to uninstall dependencies
read -r -p "Uninstall all dependencies (mysql, opensearch and others)? (y/N): " DEP_CHOICE
DEP_CHOICE=${DEP_CHOICE,,}

if [[ "$DEP_CHOICE" =~ ^(y|yes)$ ]]; then
    UNINSTALL_DEPENDENCIES=true
fi

KEEP_DOCS=false
DELETE_MYSQL_DATA=false
mapfile -t DOCUMENT_SERVER_PACKAGES < <(dpkg -l | awk '$1 ~ /^.i/{print $2}' | grep -E "^${package_sysname}-documentserver(-de|-ee)?(:|$)" || true)
if [ "${#DOCUMENT_SERVER_PACKAGES[@]}" -gt 0 ]; then
    read -r -p "Also uninstall ${package_sysname^^} Docs? (y/N): " DOCS_CHOICE || DOCS_CHOICE=""
    if [[ "${DOCS_CHOICE,,}" =~ ^(y|yes)$ ]]; then
        PACKAGES_TO_UNINSTALL+=("${DOCUMENT_SERVER_PACKAGES[@]}")
    else
        KEEP_DOCS=true
    fi
fi

DEPENDENCIES=(
    aspnetcore-runtime-11.0 opensearch opensearch-dashboards fluent-bit openresty
)

if [ "$UNINSTALL_DEPENDENCIES" = true ]; then
    # Docs may use either PostgreSQL or MySQL, including a pre-existing database.
    if [ "${KEEP_DOCS}" = false ]; then
        DEPENDENCIES+=(nodejs postgresql redis-server rabbitmq-server ffmpeg)
        for MYSQL_PACKAGE in mysql-{server,client} mysql-community-{server,client} percona-server-{server,client,common}; do
            if package_installed "${MYSQL_PACKAGE}"; then
                DEPENDENCIES+=("${MYSQL_PACKAGE}")
            fi
        done
        mapfile -t -O "${#PACKAGES_TO_UNINSTALL[@]}" PACKAGES_TO_UNINSTALL < <(dpkg-query -W -f='${Package}\n' | grep -E "^postgresql(-[0-9]+)?(-.*)?$")
        if [ -d /var/lib/mysql ] && printf '%s\n' "${DEPENDENCIES[@]}" | grep -qE '^(mysql|percona)-'; then
            read -r -p "Also delete the MySQL databases in /var/lib/mysql? (y/N): " MYSQL_DATA_CHOICE || MYSQL_DATA_CHOICE=""
            [[ "${MYSQL_DATA_CHOICE,,}" =~ ^(y|yes)$ ]] && DELETE_MYSQL_DATA=true
        fi
    fi
    # apt-get refuses the whole command over one unknown package, such as one whose repository was never added
    for DEPENDENCY in "${DEPENDENCIES[@]}"; do
        DEPENDENCY_STATUS=$(dpkg-query -W -f='${db:Status-Status}' "${DEPENDENCY}" 2>/dev/null) || true
        [ "${DEPENDENCY_STATUS:-not-installed}" = not-installed ] || PACKAGES_TO_UNINSTALL+=("${DEPENDENCY}")
    done
fi

# After the last question, as an interrupted uninstallation changes nothing
forget_own_docs

load_part common/mysql.sh

remove_apps_packages() {
    systemctl stop "${product}-*.service" "${legacy_product}-*.service" >/dev/null 2>&1 || true
    [ "${#PACKAGES_TO_UNINSTALL[@]}" -gt 0 ] || return 0
    apt_get purge -y "${PACKAGES_TO_UNINSTALL[@]}"
}

# Restore the standalone Docs configuration before removing Apps.
if [ "${KEEP_DOCS}" = true ]; then
    load_part common/preserve-docs.sh

    DS_CONF_FILE="/etc/${package_sysname}/documentserver/nginx/ds.conf"
    restore_docs_configuration "${DS_CONF_FILE}" "${DOCUMENT_SERVER_PACKAGES[0]%%:*}" || exit 1
fi
# Package removal can fail partway through; keep the restored Docs configuration.
REMOVE_RESULT=0
remove_apps_packages || REMOVE_RESULT=$?
if [ "${KEEP_DOCS}" = true ]; then
    restore_docs_data_access "${DS_CONF_FILE}" || exit 1
fi
[ "${REMOVE_RESULT}" -eq 0 ] || exit "${REMOVE_RESULT}"
remove_rabbitmq_loopback_settings
package_installed opensearch || rm -f -- /etc/systemd/system/opensearch.service.d/10-startup-timeout.conf
# An OpenResty that stays would go on serving the removed configuration, and its ports would stop the next installation, which enables it again
! package_installed openresty || { systemctl disable --now openresty >/dev/null 2>&1 && echo "OpenResty stays installed, but is stopped and disabled"; } || warn "failed to stop OpenResty, it still holds the ports of ${product_name}"
# MySQL leaves its databases behind, and a new installation cannot use them without their root password
if [ "${DELETE_MYSQL_DATA}" = true ]; then
    rm -rf /var/lib/mysql
    remove_saved_mysql_password
fi
[ "${KEEP_DOCS}" = true ] || [ "${UNINSTALL_DEPENDENCIES}" != true ] || apt_get autoremove -y
apt-get clean
rm -f -- /etc/apt/preferences.d/00onlyoffice-docs-*.pref

rm -f -- "/etc/cron.weekly/${product}-renew-letsencrypt" "/etc/cron.weekly/${legacy_product}-renew-letsencrypt" \
    /etc/letsencrypt/renewal-hooks/deploy/onlyoffice-apps-openresty
rm -f -- "/etc/${package_sysname}/documentserver/nginx/ds.conf".{apps.bak,ssl.bak,apps.install-pending} \
    "/etc/${package_sysname}/documentserver/nginx/ds.conf".apps.*.bak

# Uninstall swap file if it exists
remove_swap "/${product}_swapfile" "/${legacy_product}_swapfile"

report_saved_mysql_password
echo -e "Uninstallation of ${product_name}" \
         "$( [ "$UNINSTALL_DEPENDENCIES" = true ] && echo "and all dependencies" ) \e[32mcompleted.\e[0m"
