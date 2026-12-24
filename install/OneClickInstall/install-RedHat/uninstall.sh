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

# The entry scripts of earlier releases do not load the shared helpers
declare -F die >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

echo "
#######################################
#  UNINSTALL ${product_name}
#######################################
"

mapfile -t PACKAGES_TO_UNINSTALL < <(rpm -qa --qf '%{NAME}\n' | grep -E "^(${package}|${legacy_product})(-|$)" || true)
if [ "${#PACKAGES_TO_UNINSTALL[@]}" -eq 0 ] \
    && [ ! -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.bak" ] \
    && [ ! -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.ssl.bak" ]; then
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
mapfile -t DOCUMENT_SERVER_PACKAGES < <(rpm -qa --qf '%{NAME}\n' | grep -E "^${package_sysname}-documentserver(-de|-ee)?$" || true)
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
        DEPENDENCIES+=(nodejs mysql-community-server postgresql postgresql-server redis rabbitmq-server ffmpeg)
        rpm -q valkey &>/dev/null && DEPENDENCIES+=("valkey")
        if [ -d /var/lib/mysql ] && rpm -q mysql-community-server >/dev/null 2>&1; then
            read -r -p "Also delete the MySQL databases in /var/lib/mysql? (y/N): " MYSQL_DATA_CHOICE || MYSQL_DATA_CHOICE=""
            [[ "${MYSQL_DATA_CHOICE,,}" =~ ^(y|yes)$ ]] && DELETE_MYSQL_DATA=true
        fi
    fi
    PACKAGES_TO_UNINSTALL+=("${DEPENDENCIES[@]}")
fi

remove_apps_packages() {
    systemctl stop "${product}-*.service" "${legacy_product}-*.service" >/dev/null 2>&1 || true
    [ "${#PACKAGES_TO_UNINSTALL[@]}" -gt 0 ] || return 0
    yum remove -y "${PACKAGES_TO_UNINSTALL[@]}" --setopt=clean_requirements_on_remove=false --disableplugin=updateinfo
}

# Restore the standalone Docs configuration before removing Apps.
if [ "${KEEP_DOCS}" = true ]; then
    load_part common/preserve-docs.sh

    restore_docs_configuration "/etc/${package_sysname}/documentserver/nginx/ds.conf" || exit 1
fi
# Package removal can fail partway through; keep the restored Docs configuration.
REMOVE_RESULT=0
remove_apps_packages || REMOVE_RESULT=$?
if [ "${KEEP_DOCS}" = true ]; then
    restore_docs_data_access "/etc/${package_sysname}/documentserver/nginx/ds.conf" || exit 1
fi
[ "${REMOVE_RESULT}" -eq 0 ] || exit "${REMOVE_RESULT}"
# The loopback-only RabbitMQ settings of setup_rabbitmq outlive the RabbitMQ package, and the epmd override breaks the next RabbitMQ installed without them
if ! rpm -q rabbitmq-server >/dev/null 2>&1; then
    rm -f /etc/systemd/system/epmd.socket.d/apps.conf /etc/rabbitmq/apps_erl_inetrc
    rmdir /etc/systemd/system/epmd.socket.d 2>/dev/null || true
    [ ! -f /etc/rabbitmq/rabbitmq-env.conf ] || sed -i '/^[[:space:]]*\(export[[:space:]]\+\)\?ERL_\(EPMD_ADDRESS\|INETRC\)=/d; /inet_dist_use_interface/d' /etc/rabbitmq/rabbitmq-env.conf
    [ ! -f /etc/rabbitmq/rabbitmq.conf ] || sed -i '/^[[:space:]]*listeners\.tcp\.1[[:space:]]*=[[:space:]]*127\.0\.0\.1:[0-9]\+[[:space:]]*$/d' /etc/rabbitmq/rabbitmq.conf
    systemctl daemon-reload
fi
# MySQL leaves its databases and the log with their temporary root password behind, and a new installation cannot use them without their root password
[ "${DELETE_MYSQL_DATA}" != true ] || rm -rf /var/lib/mysql /var/log/mysqld.log
[ "${KEEP_DOCS}" = true ] || [ "${UNINSTALL_DEPENDENCIES}" != true ] || yum autoremove -y
yum clean all

rm -f -- "/etc/cron.weekly/${product}-renew-letsencrypt" "/etc/cron.weekly/${legacy_product}-renew-letsencrypt" \
    /etc/letsencrypt/renewal-hooks/deploy/onlyoffice-apps-openresty
rm -f -- "/etc/${package_sysname}/documentserver/nginx/ds.conf".{apps.bak,ssl.bak,apps.install-pending} \
    "/etc/${package_sysname}/documentserver/nginx/ds.conf".apps.*.bak

# Uninstall swap file if it exists
remove_swap "/${product}_swapfile" "/${legacy_product}_swapfile"

echo -e "Uninstallation of ${product_name}" \
         "$( [ "$UNINSTALL_DEPENDENCIES" = true ] && echo "and all dependencies" ) \e[32mcompleted.\e[0m"
