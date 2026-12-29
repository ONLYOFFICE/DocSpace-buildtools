#!/bin/bash
# The meetings (MEET_ENABLED) and the team chat (CHAT_ENABLED) inside the standalone container; sourced by docker-standalone-entrypoint.sh.
# Both are optional: when one cannot be set up, the portal starts without it.
# They run as nonroot, not as onlyoffice, so the configuration and the files of the portal stay closed to them.

MEET_CHAT_SETTINGS_DIR="/run/meet-chat"
MEET_CHAT_SECRETS=(POSTGRES_PASSWORD MEET_GATE_APP_PASSWORD MEET_GATE_ADMIN_PASSWORD CHAT_APP_DATABASE_PASSWORD CHAT_ADMIN_DATABASE_PASSWORD CHAT_ADMIN_TOKEN)
# Shell variables from here on: the other programs of the container must not inherit them
export -n "${MEET_CHAT_SECRETS[@]}"

is_enabled() { [ "${1,,}" = "true" ]; }

require_settings() {
    local NAME
    for NAME in "$@"; do
        [ -n "${!NAME:-}" ] || { log "❌ ${NAME} must be set"; return 1; }
    done
}

postgres_url() {
    echo "postgresql://$1:$2@${POSTGRES_HOST:-${POSTGRES_CONTAINER_NAME:-onlyoffice-postgres}}:${POSTGRES_PORT:-5432}/$3"
}

# Writes a file for nonroot only: the settings that come with the image, then those of this installation from the input
write_settings() {
    local SETTINGS_FILE="${MEET_CHAT_SETTINGS_DIR}/$2"
    install -m 640 -g nonroot /dev/null "${SETTINGS_FILE}" && cat "$1" - > "${SETTINGS_FILE}"
}

# Writes the settings a service updates its database with, for migrate-and-run.sh: they have the administrator of PostgreSQL, so only root reads them
write_migrate_settings() {
    local SETTINGS_FILE="${MEET_CHAT_SETTINGS_DIR}/$1"
    install -m 600 /dev/null "${SETTINGS_FILE}" && cat > "${SETTINGS_FILE}"
}

setup_chat() {
    local CHAT_DIR="${SRC_PATH}/publish/services/Chat" DATABASE="${CHAT_DATABASE:-chat}" ROLE_PREFIX="${CHAT_ROLE_PREFIX:-chat}"
    require_settings POSTGRES_PASSWORD DOCSPACE_DEPLOYMENT_ID CHAT_APP_DATABASE_PASSWORD CHAT_ADMIN_DATABASE_PASSWORD CHAT_ADMIN_TOKEN || return 1
    write_migrate_settings chat.env.migrate <<SETTINGS || return 1
CHAT_MIGRATE_DATABASE_URL=$(postgres_url "${POSTGRES_USER:-postgres}" "${POSTGRES_PASSWORD}" "${DATABASE}")
CHAT_ROLE_PREFIX=${ROLE_PREFIX}
CHAT_APP_DATABASE_PASSWORD=${CHAT_APP_DATABASE_PASSWORD}
CHAT_ADMIN_DATABASE_PASSWORD=${CHAT_ADMIN_DATABASE_PASSWORD}
SETTINGS
    # A folder of the host (VOLUMES_DIR) belongs to root when Docker creates it
    chown -h nonroot:nonroot /var/lib/onlyoffice-chat/files || return 1
    write_settings "${CHAT_DIR}/chat.env" chat.env <<SETTINGS || return 1
CHAT_DATABASE_URL=$(postgres_url "${ROLE_PREFIX}_app" "${CHAT_APP_DATABASE_PASSWORD}" "${DATABASE}")
CHAT_ADMIN_DATABASE_URL=$(postgres_url "${ROLE_PREFIX}_admin" "${CHAT_ADMIN_DATABASE_PASSWORD}" "${DATABASE}")
CHAT_ADMIN_TOKEN=${CHAT_ADMIN_TOKEN}
CHAT_DOCSPACE_API_BASE_URL=http://127.0.0.1:8092
CHAT_DOCSPACE_DEPLOYMENT_ID=${DOCSPACE_DEPLOYMENT_ID}
SETTINGS
    cp -r /app/onlyoffice/template/chat/etc/. /etc/
}

# The keys the gate signs its tokens with and the secret of the names of the rooms' meetings, the same files as in the volume of meet.yml
make_meet_keys() {
    local KEY
    umask 077
    mkdir -p /keys/meet
    for KEY in login system; do
        [ -s "/keys/meet/${KEY}.key" ] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "/keys/meet/${KEY}.key" 2>/dev/null
        openssl pkey -in "/keys/meet/${KEY}.key" -pubout -out "/keys/meet/${KEY}.pub"
    done
    [ -s /keys/meet/room-names.key ] || openssl rand -hex 32 | tr -d '\n' > /keys/meet/room-names.key
}

setup_meet() {
    local MEET_DIR="${SRC_PATH}/publish/services/Meet" DATABASE="${MEET_GATE_DATABASE:-gate}" ROLE_PREFIX="${MEET_GATE_ROLE_PREFIX:-gate}"
    require_settings POSTGRES_PASSWORD DOCSPACE_DEPLOYMENT_ID MEET_GATE_APP_PASSWORD MEET_GATE_ADMIN_PASSWORD || return 1
    write_migrate_settings meet.env.migrate <<SETTINGS || return 1
MEET_GATE_MIGRATE_DATABASE_URL=$(postgres_url "${POSTGRES_USER:-postgres}" "${POSTGRES_PASSWORD}" "${DATABASE}")
MEET_GATE_ROLE_PREFIX=${ROLE_PREFIX}
MEET_GATE_APP_PASSWORD=${MEET_GATE_APP_PASSWORD}
MEET_GATE_ADMIN_PASSWORD=${MEET_GATE_ADMIN_PASSWORD}
SETTINGS
    # The containers of meet.yml keep these files for another account; the keys are made as nonroot, so root never writes into the volume
    chown -hR nonroot:nonroot /keys || return 1
    setpriv --reuid=nonroot --regid=nonroot --init-groups bash -euo pipefail -c "$(declare -f make_meet_keys); make_meet_keys" || return 1
    write_settings "${MEET_DIR}/meet.env" meet.env <<SETTINGS || return 1
MEET_GATE_DATABASE_URL=$(postgres_url "${ROLE_PREFIX}_app" "${MEET_GATE_APP_PASSWORD}" "${DATABASE}")
MEET_GATE_ADMIN_DATABASE_URL=$(postgres_url "${ROLE_PREFIX}_admin" "${MEET_GATE_ADMIN_PASSWORD}" "${DATABASE}")
MEET_GATE_DOCSPACE_API_BASE_URL=http://127.0.0.1:8092
MEET_GATE_DOCSPACE_DEPLOYMENT_ID=${DOCSPACE_DEPLOYMENT_ID}
MEET_GATE_MEETING_URL=${MEET_PUBLIC_URL:-https://localhost}
MEET_GATE_PORTAL_SCHEME=${MEET_PORTAL_SCHEME:-https}
JVB_PORT=${MEET_PORT:-10000}
JVB_ADVERTISE_IPS=${MEET_PUBLIC_IP:-}
JVB_AUTH_PASSWORD=$(openssl rand -hex 24)
JICOFO_AUTH_PASSWORD=$(openssl rand -hex 24)
SETTINGS
    # The invitations to a room's meeting go through the chat's bot, when the chat runs here too
    if [ -f /etc/supervisor/conf.d/chat.conf ]; then
        printf '%s' "${CHAT_ADMIN_TOKEN}" | write_settings /dev/null chat-admin.token || return 1
        cat >> "${MEET_CHAT_SETTINGS_DIR}/meet.env" <<SETTINGS || return 1
MEET_GATE_CHAT_ADMIN_URL=http://127.0.0.1:5181
MEET_GATE_CHAT_ADMIN_TOKEN_FILE=${MEET_CHAT_SETTINGS_DIR}/chat-admin.token
MEET_GATE_CHAT_BOT_ID=5f1e7d2a-6c3b-4e8a-9d0f-1b2c3d4e5f60
MEET_GATE_CHAT_BOT_USERNAME=meetings
MEET_GATE_CHAT_BOT_NAME=Meetings
SETTINGS
    fi
    cp -r /app/onlyoffice/template/meet/etc/. /etc/
}

setup_meet_chat() {
    # Made anew on every start: what a restart cannot set up must not run with the files of the previous one
    rm -rf "${MEET_CHAT_SETTINGS_DIR}"
    find /app/onlyoffice/template/{chat,meet}/etc -type f -printf '/etc/%P\0' | xargs -0 rm -f
    mkdir -p "${MEET_CHAT_SETTINGS_DIR}"
    if is_enabled "${CHAT_ENABLED:-}" || is_enabled "${MEET_ENABLED:-}"; then
        run_as_onlyoffice install -d -m 750 /app/onlyoffice/data/{Products,Studio,ExtDb} || log "⚠️ The files of the portal are open to the meetings and the chat"
    fi
    if is_enabled "${CHAT_ENABLED:-}"; then
        log "💬 Setting up the team chat..."
        setup_chat && log "✅ The team chat is set up" || log "❌ The portal starts without the team chat"
    fi
    if is_enabled "${MEET_ENABLED:-}"; then
        log "🎥 Setting up the meetings..."
        setup_meet && log "✅ The meetings are set up" || log "❌ The portal starts without the meetings"
    fi
}
