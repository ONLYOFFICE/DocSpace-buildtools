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
# The root password that the installer gave MySQL, readable only by root; it outlives the packages, so a reinstallation can connect again
MYSQL_ROOT_PASS_FILE="/etc/${package_sysname}/${product}/.private/mysql-root-password"

# Prints the saved root password, or nothing
saved_mysql_password() {
    head -n 1 "${MYSQL_ROOT_PASS_FILE}" 2>/dev/null || true
}

# Saves the root password of the local MySQL for the administrator and for later runs: save_mysql_password <password>
save_mysql_password() {
    # The install command of Ubuntu 26.04 creates missing parents with the umask of the caller, and the services have to read /etc/onlyoffice
    ( umask 022; mkdir -p "$(dirname "${MYSQL_ROOT_PASS_FILE}")" )
    install -d -m 700 -o root -g root "$(dirname "${MYSQL_ROOT_PASS_FILE}")"
    ( umask 077; printf '%s\n' "$1" > "${MYSQL_ROOT_PASS_FILE}" )
    echo "The MySQL root password is saved in ${MYSQL_ROOT_PASS_FILE}"
}

# Removes the saved root password together with the databases that it opened, and the directories that were left only for it
remove_saved_mysql_password() {
    rm -f -- "${MYSQL_ROOT_PASS_FILE}"
    rmdir -p --ignore-fail-on-non-empty -- "$(dirname "${MYSQL_ROOT_PASS_FILE}")" 2>/dev/null || true
}

# Tells at the end of an uninstallation that the saved root password stayed
report_saved_mysql_password() {
    [ ! -f "${MYSQL_ROOT_PASS_FILE}" ] || echo "The MySQL root password is still saved in ${MYSQL_ROOT_PASS_FILE}"
}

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

# Checks a login with this very password, not with one from an option file: mysql_password_works <password> [option]...
mysql_password_works() {
    # --no-defaults still reads ~/.mylogin.cnf
    MYSQL_TEST_LOGIN_FILE=/dev/null MYSQL_PWD="$1" mysql --no-defaults "${@:2}" -h "${MYSQL_PROBE_HOST}" -P "${MYSQL_SERVER_PORT}" -u "${MYSQL_SERVER_USER}" -e ";" >/dev/null 2>&1
}

# Sets <variable> to the first password that logs in (its value, the saved one, none, a candidate) and saves it, or exits: find_mysql_password <variable> [candidate]...
find_mysql_password() {
    local VARIABLE="$1" PASSWORD
    shift
    # An unset variable is skipped: with a password in ~/.my.cnf the empty one logs in too, and the saved one would never be tried
    for PASSWORD in ${!VARIABLE:+"${!VARIABLE}"} "$(saved_mysql_password)" "" "$@"; do
        if mysql_login_works "${PASSWORD}"; then
            printf -v "${VARIABLE}" '%s' "${PASSWORD}"
            # Saved only if it is the root password of the local MySQL, not expired and not replaced by one from an option file
            if [ -n "${PASSWORD}" ] && [ "${MYSQL_SERVER_USER}@${MYSQL_PROBE_HOST}" = "root@127.0.0.1" ] \
                && mysql_password_works "${PASSWORD}"; then
                save_mysql_password "${PASSWORD}"
            fi
            return 0
        fi
    done
    die "cannot connect to MySQL at ${MYSQL_PROBE_HOST}:${MYSQL_SERVER_PORT} as '${MYSQL_SERVER_USER}'.
Pass a working password in the ${VARIABLE} environment variable and run the installer again. A password in ~/.my.cnf wins over it, so check that file too.
If no password is known, remove MySQL together with /var/lib/mysql: this deletes its databases.
Note: a '${MYSQL_SERVER_USER}' user authenticated by unix socket cannot be used, the product connects over TCP."
}
