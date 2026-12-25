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

# The PostgreSQL database of Docs, loaded after common/lib.sh. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

# Prints a value (dot path) from the config of a Docs installed on this host before: apt-get remove leaves local.json in place, rpm -e renames it to local.json.rpmsave. It is read with jq, or with Node.js on a host without jq
get_saved_config_value() {
    local CONFIG_FILE SAVED_VALUE
    for CONFIG_FILE in "/etc/${package_sysname}/documentserver/local.json" "/etc/${package_sysname}/documentserver/local.json.rpmsave"; do
        [ -f "${CONFIG_FILE}" ] || continue
        if command -v jq >/dev/null 2>&1; then
            SAVED_VALUE=$(jq -r --arg path "$1" 'getpath($path | split(".")) | strings, numbers' "${CONFIG_FILE}" 2>/dev/null) || true
        else
            SAVED_VALUE=$(CONFIG_FILE="${CONFIG_FILE}" VALUE_PATH="$1" node -e 'let value = JSON.parse(require("fs").readFileSync(process.env.CONFIG_FILE, "utf8")); for (const key of process.env.VALUE_PATH.split(".")) value = value == null ? undefined : value[key]; if (["string", "number"].includes(typeof value)) process.stdout.write(String(value))' 2>/dev/null) || true
        fi
        if [ -n "${SAVED_VALUE}" ]; then
            printf '%s\n' "${SAVED_VALUE}"
            return 0
        fi
    done
}

# Print the JWT settings for a new Docs package: the given value, else the one of the Docs installed before, so integrations keep working after a reinstallation or a change of the edition: docs_jwt_secret [secret], docs_jwt_header [header]
docs_jwt_secret() {
    local SECRET="${1:-$(get_saved_config_value services.CoAuthoring.secret.inbox.string)}"
    printf '%s\n' "${SECRET:-$(random_string 32)}"
}

docs_jwt_header() {
    local HEADER="${1:-$(get_saved_config_value services.CoAuthoring.token.inbox.header)}"
    printf '%s\n' "${HEADER:-AuthorizationJwt}"
}

# A host is local when it is empty, a Unix socket path, or resolves to a loopback or local address
docs_host_is_local() {
    # documentserver-configure also takes a host with its port
    local ADDRESSES DB_HOST="${1%:5432}"
    case "${DB_HOST:-localhost}" in
        /*|localhost|localhost.*|127.*|::1|0.0.0.0|"$(hostname)"|"$(hostname -f 2>/dev/null)") return 0 ;;
    esac
    ADDRESSES=$(getent ahosts "${DB_HOST}" 2>/dev/null | awk '{print $1}' | sort -u)
    [ -n "${ADDRESSES}" ] || ADDRESSES=${DB_HOST}
    grep -qE '^(127\.|::1$)' <<< "${ADDRESSES}" && return 0
    ip -o addr show 2>/dev/null | awk '{split($4, address, "/"); print address[1]}' | grep -qxF -f <(printf '%s\n' "${ADDRESSES}")
}

# Runs the SQL given on stdin as the postgres superuser, so no password shows up in a command line: run_postgres_sql [psql option]...
run_postgres_sql() {
    su - postgres -s /bin/bash -c "psql -X -q -v ON_ERROR_STOP=1 $*"
}

# Prints the name that PostgreSQL has for a database or role, which is in lower case when it was created unquoted: find_postgres_name <column> <table> <name>
find_postgres_name() {
    run_postgres_sql -tA <<< "SELECT $1 FROM $2 WHERE $1 IN ('$3', lower('$3')) ORDER BY $1 = '$3' DESC LIMIT 1;" || true
}

# A role without the Docs database is left from an interrupted installation; a superuser or one with objects, grants or memberships is in use, so its password must not change
check_docs_db_role() {
    local UNUSED_ROLE
    UNUSED_ROLE=$(run_postgres_sql -tA <<< "SELECT 1 FROM pg_roles r WHERE rolname = '$1' AND NOT rolsuper AND NOT EXISTS (SELECT 1 FROM pg_shdepend WHERE refclassid = 'pg_authid'::regclass AND refobjid = r.oid) AND NOT EXISTS (SELECT 1 FROM pg_auth_members WHERE r.oid IN (roleid, member));")
    [ "${UNUSED_ROLE}" = "1" ] || die "the PostgreSQL role $1 is already in use, set DS_DB_USER to another name"
}

# Checks a login to the local PostgreSQL: docs_db_login_works <database> <user> <password> [psql option]...
docs_db_login_works() {
    PGPASSWORD="$3" psql -h localhost -U "$2" -d "$1" "${@:4}" -w -c ';' >/dev/null 2>&1
}

# Creates the database and the user of Docs that a local PostgreSQL does not have yet and sets DS_DB_NAME, DS_DB_USER and DS_DB_PWD to what Docs has to use: setup_docs_db <database host>
setup_docs_db() {
    local FOUND_DATABASE FOUND_ROLE ROLE_ACTION=""
    DS_DB_NAME=${DS_DB_NAME:-$DS_COMMON_NAME}
    DS_DB_USER=${DS_DB_USER:-$DS_COMMON_NAME}

    if ! docs_host_is_local "$1"; then
        # The password of a database on another server can only be given or saved, the installer cannot set it
        DS_DB_PWD=${DS_DB_PWD:-$(get_saved_config_value services.CoAuthoring.sql.dbPass)}
        [ -n "${DS_DB_PWD}" ] || die "set DS_DB_PWD to the password of the Docs database on $1"
        return 0
    fi

    FOUND_DATABASE=$(find_postgres_name datname pg_database "${DS_DB_NAME}")
    FOUND_ROLE=$(find_postgres_name rolname pg_roles "${DS_DB_USER}")
    DS_DB_NAME=${FOUND_DATABASE:-${DS_DB_NAME,,}}
    DS_DB_USER=${FOUND_ROLE:-${DS_DB_USER,,}}

    if [ -z "${FOUND_ROLE}" ]; then
        # A new role would have no rights on the tables of a kept database
        [ -z "${FOUND_DATABASE}" ] || die "the PostgreSQL database ${DS_DB_NAME} exists but the role ${DS_DB_USER} does not, set DS_DB_USER to the user of this database"
        ROLE_ACTION=CREATE
    elif [ -z "${FOUND_DATABASE}" ]; then
        check_docs_db_role "${FOUND_ROLE}"
        ROLE_ACTION=ALTER
    elif [ -z "${DS_DB_PWD}" ]; then
        # A kept database keeps the password of the Docs that used it, so reinstalling or switching the edition does not rotate it
        DS_DB_PWD=$(get_saved_config_value services.CoAuthoring.sql.dbPass)
        # Nothing else knows the password of a kept database without a working config, so the Docs installed now sets a new one
        [ -n "${DS_DB_PWD}" ] && docs_db_login_works "${DS_DB_NAME}" "${DS_DB_USER}" "${DS_DB_PWD}" || { DS_DB_PWD=""; ROLE_ACTION=ALTER; }
    fi
    [ -n "${ROLE_ACTION}" ] || return 0

    # A new password is random instead of the well-known default
    DS_DB_PWD=${DS_DB_PWD:-$(random_string 24)}
    {
        printf "%s USER \"%s\" WITH LOGIN PASSWORD '%s';\n" "${ROLE_ACTION}" "${DS_DB_USER}" "${DS_DB_PWD//"'"/"''"}"
        [ -n "${FOUND_DATABASE}" ] || printf 'CREATE DATABASE "%s" OWNER "%s";\n' "${DS_DB_NAME}" "${DS_DB_USER}"
    } | run_postgres_sql
}
