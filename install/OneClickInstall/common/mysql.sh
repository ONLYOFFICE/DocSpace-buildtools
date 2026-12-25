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

# The connection of Apps to MySQL on DEB and RPM hosts, loaded after common/lib.sh

MYSQL_SERVER_HOST=${MYSQL_SERVER_HOST:-"localhost"}
MYSQL_SERVER_PORT=${MYSQL_SERVER_PORT:-"3306"}
MYSQL_SERVER_DB_NAME=${MYSQL_SERVER_DB_NAME:-"${package_sysname}"}
MYSQL_SERVER_USER=${MYSQL_SERVER_USER:-"root"}
# The product connects over TCP, so MySQL is checked over TCP too, not through its socket
MYSQL_PROBE_HOST=${MYSQL_SERVER_HOST}
[ "${MYSQL_PROBE_HOST}" != "localhost" ] || MYSQL_PROBE_HOST="127.0.0.1"

# Waits up to 60 seconds for a MySQL that was installed before this run
wait_for_mysql() {
    local DEADLINE=$((SECONDS + 60)) PING_OUTPUT
    while true; do
        PING_OUTPUT=$(mysqladmin -h "${MYSQL_PROBE_HOST}" -P "${MYSQL_SERVER_PORT}" -u "${MYSQL_SERVER_USER}" ping 2>&1) || true
        # A refused password still proves that the server is up
        [[ "${PING_OUTPUT}" != *"alive"* && "${PING_OUTPUT}" != *"Access denied"* ]] || return 0
        [ "${SECONDS}" -lt "${DEADLINE}" ] || die "MySQL is already installed but does not answer on ${MYSQL_PROBE_HOST}:${MYSQL_SERVER_PORT}."
        sleep 1
    done
}

# Checks the login of the product, an empty password means a login without one: mysql_login_works <password>
mysql_login_works() {
    # The password reaches the client as in apps-configuration, through the environment: no command line shows it, and a password in ~/.my.cnf wins in both, so the check sees the login that the configuration will use
    MYSQL_PWD="$1" mysql --connect-expired-password -h "${MYSQL_PROBE_HOST}" -P "${MYSQL_SERVER_PORT}" -u "${MYSQL_SERVER_USER}" -e ";" >/dev/null 2>&1
}

# Exits when no known password works: die_mysql_login <variable that passes the password to the installer>
die_mysql_login() {
    die "cannot connect to MySQL at ${MYSQL_PROBE_HOST}:${MYSQL_SERVER_PORT} as '${MYSQL_SERVER_USER}'.
Pass a working password in the $1 environment variable and run the installer again. A password in ~/.my.cnf wins over it, so check that file too.
If no password is known, remove MySQL together with /var/lib/mysql: this deletes its databases.
Note: a '${MYSQL_SERVER_USER}' user authenticated by unix socket cannot be used, the product connects over TCP."
}
