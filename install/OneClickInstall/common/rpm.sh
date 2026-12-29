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

# Helpers of the RPM installers, loaded after common/lib.sh and common/docs-db.sh. OneClickInstall-Docs, OneClickInstall-Workspace and DocSpace-buildtools have the same file: change all the copies, tests/lint/shared-files.sh compares them

# A dependency can upgrade openssl-libs past the version the installed OpenSSH was built for; sshd then drops every new connection
openssh_openssl_mismatch() {
    package_installed openssh && { /usr/sbin/sshd -t 2>&1; ssh -V 2>&1; } | grep -q "OpenSSL version mismatch"
}

# Upgrades OpenSSH to match; a failure only warns, since the installation itself has succeeded
repair_openssh_after_openssl_upgrade() {
    openssh_openssl_mismatch || return 0
    echo "OpenSSH does not match the upgraded OpenSSL, upgrading OpenSSH"
    ${package_manager} -y upgrade "openssh*" || true
    if openssh_openssl_mismatch; then
        warn "OpenSSH still does not match OpenSSL, new SSH connections will fail until OpenSSH is upgraded"
    fi
}

# A newer RabbitMQ refuses to boot on data whose required feature flags are off (nodes upgraded from older releases keep new flags off), so a broker about to be upgraded turns them all on first
enable_rabbitmq_feature_flags() {
    local UPDATE_CODE=0
    package_installed rabbitmq-server || return 0
    ${package_manager} -q check-update rabbitmq-server >/dev/null 2>&1 || UPDATE_CODE=$?
    [ "${UPDATE_CODE}" -ne 0 ] || return 0
    # Exit code 100 means an update is pending; any other one is a failed check, and the install that follows may still upgrade the broker
    [ "${UPDATE_CODE}" -eq 100 ] || warn "could not check for a RabbitMQ update (exit code ${UPDATE_CODE}), enabling its feature flags in case it is upgraded"
    if systemctl is-active --quiet rabbitmq-server; then
        timeout 120 rabbitmqctl enable_feature_flag all >/dev/null || warn "could not enable all RabbitMQ feature flags; if RabbitMQ fails to start after the update, see /var/log/rabbitmq"
    else
        warn "RabbitMQ is not running, so its feature flags cannot be enabled before the upgrade; if it fails to start after the update, see /var/log/rabbitmq"
    fi
}

# Saves a key file to the given path only when it holds just the pinned primary key and no secret key
save_pinned_key() {
    local KEY_URL="$1" KEY_FINGERPRINT="$2" KEY_PATH="$3" KEY_DIR EXIT_CODE=0
    { command -v gpg >/dev/null 2>&1 || { ${package_manager} -y install gnupg2 && command -v gpg >/dev/null 2>&1; }; } || { echo "Error: gpg is required to verify the key ${KEY_URL} and could not be installed" >&2; return 1; }
    KEY_DIR=$(mktemp -d) || return 1
    # A private GNUPGHOME keeps the key check from creating a keyring of root; the gpg of EL7 has no --show-keys, and its key listing skips secret keys, so they are looked for in the packets
    if ! { [ -n "${KEY_FINGERPRINT}" ] && curl -fsSL --retry 3 --connect-timeout 30 --max-time 120 "${KEY_URL}" -o "${KEY_DIR}/key" \
        && [ "$(GNUPGHOME="${KEY_DIR}" gpg --with-colons --with-fingerprint "${KEY_DIR}/key" 2>/dev/null | awk -F: '$1 == "pub" {primary = 1; next} primary && $1 == "fpr" {print $10; primary = 0}' | sort | xargs)" = "${KEY_FINGERPRINT}" ] \
        && ! GNUPGHOME="${KEY_DIR}" gpg --list-packets "${KEY_DIR}/key" 2>/dev/null | grep -q "secret" \
        && install -m 644 "${KEY_DIR}/key" "${KEY_PATH}"; }; then
        echo "Error: the signing key ${KEY_URL} could not be downloaded or is not the expected one" >&2
        EXIT_CODE=1
    fi
    rm -rf "${KEY_DIR}"
    return "${EXIT_CODE}"
}

# Adds the RabbitMQ repository of the official RabbitMQ mirrors, which replace packagecloud: it stopped at RabbitMQ 3.13 and Erlang 26.2.5.4, and from 2026-12-18 its setup script listed two unknown keys: add_rabbitmq_repo <EL release>
add_rabbitmq_repo() {
    # The mirrors have no el/10 build, the el/9 packages install on EL10
    local REPO_VERSION="${1/#10/9}" KEY_DIR="/etc/pki/rpm-gpg" KEY_PACKAGE
    # The old packagecloud files may list the unknown keys, so they go before anything else can fail
    rm -f /etc/yum.repos.d/rabbitmq_rabbitmq-server.repo /etc/yum.repos.d/rabbitmq_erlang.repo
    # packagecloud's script imported these two unknown keys into the rpm database from 2026-12-18 on, where they would vouch for packages of any repository
    for KEY_PACKAGE in gpg-pubkey-d12966c7 gpg-pubkey-12c9394a; do
        ! package_installed "${KEY_PACKAGE}" || rpm -e --allmatches "${KEY_PACKAGE}" || { echo "Error: the unknown key ${KEY_PACKAGE} could not be removed from the rpm database" >&2; return 1; }
    done
    if [ "${REPO_VERSION}" = "7" ]; then
        # The mirrors have no el/7 build, so EL7 keeps packagecloud, whose packages carry the RabbitMQ release key
        save_pinned_key "https://github.com/rabbitmq/signing-keys/releases/download/3.0/rabbitmq-release-signing-key.asc" \
            "0A9AF2115F4687BD29803A206B73A36E6026DFCA" "${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release" || return 1
        # With the release key already in the rpm database, yum does not add the packagecloud keys there when it installs a package
        rpm --import "${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release" || return 1
        add_packagecloud_repo rabbitmq-server "${REPO_VERSION}" "8C695B0219AFDEB04A058ED8F4E789204D206F89"
    else
        # The mirrors also hold RabbitMQ 4, which needs Erlang 27 or later: RabbitMQ stays on 3.x, and its Erlang major in add_erlang_repo moves with it
        add_rabbitmq_mirror_repo rabbitmq-server "rabbitmq/el/${REPO_VERSION}/noarch" "rabbitmq-server-3.*" \
            "cloudsmith.rabbitmq-server.9F4587F226208342.key" "C072C9604725BAA218E1F2479F4587F226208342"
    fi
}

# Offers to replace a RabbitMQ that did not come from the repository of add_rabbitmq_repo; a refusal keeps it without the new repositories
replace_old_rabbitmq() {
    local SOURCE_REPO
    package_installed rabbitmq-server || return 0
    # The list shows the source repository of an installed package on yum and dnf; the ui_from_repo tag of repoquery does so only on yum
    SOURCE_REPO=$(${package_manager} -q list installed rabbitmq-server | awk '$1 ~ /^rabbitmq-server\./ {sub(/^@/, "", $NF); print $NF; exit}')
    [ "${SOURCE_REPO}" != "rabbitmq_rabbitmq-server" ] || return 0
    echo "You have an old version of RabbitMQ installed. The update will cause the RabbitMQ database to be deleted."
    echo "If you use the database only in the ONLYOFFICE configuration, then the update will be safe for you."
    echo "Select 'Y' to install the new version of RabbitMQ (recommended). Select 'N' to keep the current version of RabbitMQ."
    if ask_yes_no "Install a new version of RabbitMQ"; then
        # Stop the broker before wiping its data: a running node writes to mnesia on shutdown, and the node is named after the host, not localhost
        systemctl stop rabbitmq-server || true
        ${package_manager} -y remove rabbitmq-server 'erlang*'
        rm -rf /var/lib/rabbitmq/mnesia
        rm -f /etc/yum.repos.d/rabbitmq-server.repo
    else
        rm -f /etc/yum.repos.d/rabbitmq_*
    fi
}

# Prepares the Erlang that RabbitMQ needs, after add_rabbitmq_repo: setup_erlang <EL release> [package manager option for aarch64]...
setup_erlang() {
    if [ "$(uname -m)" = "aarch64" ]; then
        install_erlang_aarch64 "$@"
    else
        add_erlang_repo "$1"
    fi
}

# Adds the Erlang repository, limited on the mirrors to the Erlang major that RabbitMQ 3.13 supports: add_erlang_repo <EL release>
add_erlang_repo() {
    local REPO_VERSION="${1/#10/9}"
    if [ "${REPO_VERSION}" = "7" ]; then
        add_packagecloud_repo erlang "${REPO_VERSION}" "2EBDE413D3CE5D35BCD15B7C71C63471DF309A0B"
    else
        add_rabbitmq_mirror_repo erlang "erlang/el/${REPO_VERSION}/\$basearch" "erlang-26.*" \
            "cloudsmith.rabbitmq-erlang.E495BB49CC4BBE5B.key" "A16A42516F6A691BC1FF5621E495BB49CC4BBE5B"
    fi
}

# Installs Erlang for aarch64, which the mirrors do not have, from the GitHub releases of erlang-rpm: install_erlang_aarch64 <EL release> [package manager option]...
install_erlang_aarch64() {
    local EL_RELEASE="$1" ERLANG_MAJOR ERLANG_URL RELEASES_FILE
    shift
    ERLANG_MAJOR=$(dnf repoquery -q --disablerepo='*' --enablerepo='rabbitmq_rabbitmq-server' --latest-limit=1 --requires rabbitmq-server | sed -n 's/^erlang >= \([0-9][0-9]*\)\..*/\1/p' | head -n 1)
    # An empty major would let the URL pattern below match any Erlang release
    [ -n "${ERLANG_MAJOR}" ] || die "the Erlang version required by rabbitmq-server could not be determined"
    # The release list is several MB: a file keeps it out of an xtrace log. The default page holds only 30 releases, too few to reach the last aarch64 build of an older Erlang major
    RELEASES_FILE=$(mktemp)
    curl -fsSL --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 "https://api.github.com/repos/rabbitmq/erlang-rpm/releases?per_page=100" -o "${RELEASES_FILE}" \
        || { rm -f "${RELEASES_FILE}"; die "the Erlang release list could not be downloaded from the GitHub API"; }
    ERLANG_URL=$(grep -oP "https://github.com/rabbitmq/erlang-rpm/releases/download/v${ERLANG_MAJOR}\.[^\"]*/erlang-${ERLANG_MAJOR}\.[0-9.]+-1\.el${EL_RELEASE}\.aarch64\.rpm" "${RELEASES_FILE}" | head -n 1)
    rm -f "${RELEASES_FILE}"
    [ -n "${ERLANG_URL}" ] || die "no Erlang package for el${EL_RELEASE} aarch64 was found"
    ${package_manager} "$@" -y install "${ERLANG_URL}"
}

# Adds a repository of the official RabbitMQ mirrors whose metadata and packages are checked with its pinned key; the repository ids of packagecloud are kept, so hosts that installed from packagecloud see the same repository
add_rabbitmq_mirror_repo() {
    local REPO_NAME="$1" REPO_PATH="$2" REPO_PACKAGES="$3" KEY_NAME="$4" KEY_FINGERPRINT="$5" KEY_PATH="/etc/pki/rpm-gpg/RPM-GPG-KEY-rabbitmq_${1}"
    save_pinned_key "https://github.com/rabbitmq/signing-keys/releases/download/3.0/${KEY_NAME}" "${KEY_FINGERPRINT}" "${KEY_PATH}" || return 1
    rpm --import "${KEY_PATH}" || return 1
    cat > "/etc/yum.repos.d/rabbitmq_${REPO_NAME}.repo" <<EOF || return 1
[rabbitmq_${REPO_NAME}]
name=rabbitmq_${REPO_NAME}
baseurl=https://yum1.rabbitmq.com/${REPO_PATH}
        https://yum2.rabbitmq.com/${REPO_PATH}
includepkgs=${REPO_PACKAGES}
repo_gpgcheck=1
gpgcheck=1
enabled=1
gpgkey=file://${KEY_PATH}
sslverify=1
sslcacert=/etc/pki/tls/certs/ca-bundle.crt
metadata_expire=300
EOF
    # The keyring of the repository may still hold the packagecloud keys and the unknown ones, so it is built again from the pinned key
    rm -rf "/var/cache/dnf/rabbitmq_${REPO_NAME}-"*/pubring
    # Imports the metadata key into the keyring of the repository, as later queries run without -y
    ${package_manager} -q makecache -y --disablerepo='*' --enablerepo="rabbitmq_${REPO_NAME}"
}

# Adds a RabbitMQ repository of packagecloud for EL7, whose metadata is checked with its pinned packagecloud key and whose packages with the RabbitMQ release key
add_packagecloud_repo() {
    local REPO_NAME="$1" REPO_VERSION="$2" KEY_FINGERPRINT="$3" KEY_DIR="/etc/pki/rpm-gpg"
    save_pinned_key "https://packagecloud.io/rabbitmq/${REPO_NAME}/gpgkey" "${KEY_FINGERPRINT}" "${KEY_DIR}/RPM-GPG-KEY-packagecloud-${REPO_NAME}" || return 1
    # The yum of EL7 needs pygpgme to check the signature of the repository metadata
    ${package_manager} -y install pygpgme || return 1
    cat > "/etc/yum.repos.d/rabbitmq_${REPO_NAME}.repo" <<EOF || return 1
[rabbitmq_${REPO_NAME}]
name=rabbitmq_${REPO_NAME}
baseurl=https://packagecloud.io/rabbitmq/${REPO_NAME}/el/${REPO_VERSION}/\$basearch
repo_gpgcheck=1
gpgcheck=1
enabled=1
gpgkey=file://${KEY_DIR}/RPM-GPG-KEY-packagecloud-${REPO_NAME} file://${KEY_DIR}/RPM-GPG-KEY-rabbitmq-release
sslverify=1
sslcacert=/etc/pki/tls/certs/ca-bundle.crt
metadata_expire=300
EOF
    # The keyring of the repository may still hold the unknown keys from packagecloud's file, so it is built again from the pinned keys
    rm -rf "/var/cache/dnf/rabbitmq_${REPO_NAME}-"*/pubring /var/lib/yum/repos/*/*/"rabbitmq_${REPO_NAME}"/gpgdir*
    # Imports the metadata key into the keyring of the repository, as later queries run without -y
    ${package_manager} -q makecache -y --disablerepo='*' --enablerepo="rabbitmq_${REPO_NAME}"
}

# Installs PostgreSQL of the distribution, moves the data of an older major release to it and turns on SCRAM passwords
install_postgresql() {
    local UPDATE_CODE=0
    ${package_manager} check-update postgresql || UPDATE_CODE=$?
    ${package_manager} -y install postgresql postgresql-server
    # Exit code 100 means that an update was pending
    if [ "${UPDATE_CODE}" -eq 100 ]; then
        ${package_manager} -y install postgresql-upgrade
        postgresql-setup --upgrade || true
    fi
    postgresql-setup --initdb || true
    configure_postgres_auth
}

# Makes PostgreSQL store and ask for SCRAM passwords on localhost, which a running server does only after reload_postgresql
configure_postgres_auth() {
    sed -E -i "s/(host\s+(all|replication)\s+all\s+(127\.0\.0\.1\/32|\:\:1\/128)\s+)(ident|trust|md5)/\1scram-sha-256/" /var/lib/pgsql/data/pg_hba.conf
    sed -i "s/^#\?password_encryption = .*/password_encryption = 'scram-sha-256'/" /var/lib/pgsql/data/postgresql.conf
}

reload_postgresql() {
    systemctl reload postgresql || warn "could not reload PostgreSQL, see: systemctl status postgresql; journalctl -u postgresql"
}

# The rules of configure_postgres_auth refuse a role created earlier with an md5 hash, so the Docs password is set again and stored as SCRAM
repair_docs_db_login() {
    local DS_CONFIG="/etc/${package_sysname}/documentserver/local.json" DB_HOST DB_PORT DB_NAME DB_USER DB_PASS HASH_TYPE
    { [ -f "${DS_CONFIG}" ] || [ -f "${DS_CONFIG}.rpmsave" ]; } && systemctl is-active --quiet postgresql || return 0
    [ -r /var/lib/pgsql/data/pg_hba.conf ] || { warn "/var/lib/pgsql/data/pg_hba.conf is missing or unreadable, so the Docs database password is not checked; if Docs cannot log in after a restart, set it again"; return 0; }
    # Only the scram-sha-256 rules refuse an md5 hash, other rules still accept it; CentOS 7 keeps md5 rules and a PostgreSQL without SCRAM
    grep -Eq '^host\s+all\s+all\s+(127\.0\.0\.1/32|::1/128)\s+scram-sha-256' /var/lib/pgsql/data/pg_hba.conf || return 0
    DB_HOST=$(get_saved_config_value services.CoAuthoring.sql.dbHost)
    DB_PORT=$(get_saved_config_value services.CoAuthoring.sql.dbPort)
    DB_NAME=$(get_saved_config_value services.CoAuthoring.sql.dbName)
    DB_USER=$(get_saved_config_value services.CoAuthoring.sql.dbUser)
    DB_PASS=$(get_saved_config_value services.CoAuthoring.sql.dbPass)
    # Without dbHost and dbPort Docs uses its defaults, localhost:5432
    case "${DB_HOST:-localhost}" in localhost|127.0.0.1|::1) ;; *) return 0 ;; esac
    [[ "${DB_PORT}" =~ ^[0-9]+$ ]] || DB_PORT=5432
    [ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || return 0
    # The role name goes into SQL unquoted, as the Docs install created it, so only a plain identifier is used
    [[ "${DB_USER}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { warn "the Docs database user name ${DB_USER} is not a plain identifier, its password is left as it is"; return 0; }
    # A working login is not enough: a server that has not applied the scram-sha-256 rules yet still accepts the md5 hash, which fails after the next restart
    HASH_TYPE=$(run_postgres_sql -p "${DB_PORT}" -tA <<< "SELECT left(rolpassword, 3) FROM pg_authid WHERE rolname = lower('${DB_USER}');" 2>/dev/null) || { warn "could not check how PostgreSQL stores the password of ${DB_USER}; if Docs cannot log in after a restart, set it again"; return 0; }
    if [ "${HASH_TYPE}" != "md5" ]; then
        # The config of a removed Docs can be out of date, so its password replaces only an md5 hash
        [ -f "${DS_CONFIG}" ] || return 0
        ! docs_db_login_works "${DB_NAME}" "${DB_USER}" "${DB_PASS}" -p "${DB_PORT}" || return 0
    fi

    echo "Storing the Docs database password of ${DB_USER} as SCRAM, the hash it had is refused by the scram-sha-256 rules"
    # The session asks for SCRAM itself, as password_encryption in postgresql.conf also waits for a reload; a failure must not stop the update half-way, the check below reports it
    printf "SET password_encryption = 'scram-sha-256';\nALTER USER %s WITH PASSWORD '%s';\n" "${DB_USER}" "${DB_PASS//"'"/"''"}" | run_postgres_sql -p "${DB_PORT}" || true
    docs_db_login_works "${DB_NAME}" "${DB_USER}" "${DB_PASS}" -p "${DB_PORT}" || warn "Docs still cannot log in to PostgreSQL as ${DB_USER}, check /var/lib/pgsql/data/pg_hba.conf"
}

# Configures an installed Docs package with its command, whose old name is documentserver-configure.sh; the paid editions also get the database of setup_docs_db, RabbitMQ and Redis: configure_docs <package>
configure_docs() {
    if [ "$1" = "${package_sysname}-documentserver" ]; then
        documentserver-configure
        return
    fi
    # The passwords go through the environment, which keeps them off the command line
    DB_PWD="${DS_DB_PWD}" AMQP_SERVER_PWD="${DS_RABBITMQ_PWD:-guest}" documentserver-configure \
        --databasehost "${DS_DB_HOST:-localhost}" --databasename "${DS_DB_NAME}" --databaseuser "${DS_DB_USER}" \
        --amqphost "${DS_RABBITMQ_HOST:-localhost}" --amqpuser "${DS_RABBITMQ_USER:-guest}" --redishost "${DS_REDIS_HOST:-localhost}"
    # A package that ignored DB_PWD would leave Docs without its database, so that is reported instead of passing silently
    [ "$(get_saved_config_value services.CoAuthoring.sql.dbPass)" = "${DS_DB_PWD}" ] || die "documentserver-configure did not store the database password in local.json"
}
