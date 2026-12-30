#!/bin/bash
# Usage:
#   docker-utils.sh test-install [MODE_ARGS]  — download, patch and run install-Docker.sh
#   docker-utils.sh check-services SERVICES   — verify all services were created ("auto": by the detected mode)
#   docker-utils.sh status                    — print health status for all containers
#   docker-utils.sh logs [TAIL]               — print logs for unhealthy containers and exit on failure
#   docker-utils.sh smoke-test [PYTEST_ARGS]  — run browser smoke tests (env: LICENSE, SMOKE_SUMMARY_TITLE)
#   docker-utils.sh restart SERVICES          — recreate the installed containers, keeping volumes
#   docker-utils.sh log-audit                 — fail on OOM kills and crashed containers, warn on restarts and log errors
#   docker-utils.sh summary                   — add a container table to the job summary
#   docker-utils.sh install-previous          — install the latest released DocSpace, once more after removing all Docker state on a failure (env: PREVIOUS_VERSION, DOCKERHUB_USERNAME_PAT, DOCKERHUB_TOKEN_PAT)
#   docker-utils.sh update-install [ARGS]     — update the installed release with install-Docker.sh from this branch
#   docker-utils.sh verify-update             — check that no container still runs the previous release and its event bus queues are gone
#   docker-utils.sh switch-mode MODE          — switch the installed deployment to MODE with install-Docker.sh from this branch
#   docker-utils.sh verify-switch MODE        — check the mode, leftover containers of the other mode and the event bus queues

set -e

COMMAND="${1:-status}"
TAIL="${2:-30}"
INSTALL_DIR="/app/onlyoffice"
STATE_DIR="${RUNNER_TEMP:-/tmp}"

print_status() {
  while IFS= read -r CONTAINER; do
    local STATUS COLOR
    STATUS=$(docker inspect --format="{{if .State.Health}}{{.State.Health.Status}}{{else}}no healthcheck{{end}}" "$CONTAINER")
    case "$STATUS" in
      healthy)          COLOR="\033[0;32m" ;;
      starting | "no healthcheck") COLOR="\033[0;33m" ;;
      *)                COLOR="\033[0;31m" ;;
    esac
    printf "%-50s ${COLOR}%s\033[0m\n" "${CONTAINER}:" "$STATUS"
  done < <(docker ps --all --format "{{.Names}}")
}

print_logs() {
  local FAILED=0
  while IFS= read -r CONTAINER; do
    local STATUS
    STATUS=$(docker inspect --format="{{if .State.Health}}{{.State.Health.Status}}{{else}}no healthcheck{{end}}" "$CONTAINER")
    case "$STATUS" in
      healthy | "no healthcheck") continue ;;
    esac
    FAILED=1
    echo "Logs for container $CONTAINER:"
    docker logs --tail "$TAIL" "$CONTAINER" | sed "s/^/\t/g"
  done < <(docker ps --all --format "{{.Names}}")
  if [ "$FAILED" -ne 0 ]; then
    echo "::error::One or more containers are still not healthy."
    return 1
  fi
}

# Every step collects its part of the job summary here; publish_summary decides at the end
SUMMARY_STAGING="${STATE_DIR}/summary-staging.md"

summary_append() {
  cat >> "$SUMMARY_STAGING"
}

# Publishes the collected summary only when something is wrong: a failed job, or a section that is open
publish_summary() {
  [ -f "$SUMMARY_STAGING" ] || return 0
  if [ "${JOB_STATUS:-success}" != "success" ] || grep -q '<details open' "$SUMMARY_STAGING"; then
    [ -z "${GITHUB_STEP_SUMMARY:-}" ] || cat "$SUMMARY_STAGING" >> "$GITHUB_STEP_SUMMARY"
  fi
  rm -f "$SUMMARY_STAGING"
}

# Pads a summary title with non-breaking spaces to the width used by the smoke test lines
summary_title() {
  local TEXT="$1" PADDING="" COUNT
  for (( COUNT=${#TEXT}; COUNT<34; COUNT++ )); do PADDING+="&nbsp;"; done
  printf '%s%s' "$TEXT" "$PADDING"
}

wait_for_containers() {
  echo "Waiting for containers..."
  if ! timeout 300 bash -c 'while docker ps | grep -q "starting"; do sleep 5; done'; then
    echo "::warning::Timed out waiting for container health checks; checking live status after the smoke test."
  fi
}

env_value() {
  sudo grep -E "^\s*$1=" "${INSTALL_DIR}/.env" 2>/dev/null | tail -n 1 \
    | sed -E -e 's/\r$//' -e 's/^[^=]*=//' -e 's/^[[:space:]]+|[[:space:]]+$//g' -e 's/^"(.*)"$/\1/'
}

# Fills the caller's YML_ARGS with -f options for the given service names
compose_args() {
  local SERVICE
  YML_ARGS=()
  for SERVICE in $1; do YML_ARGS+=( -f "${INSTALL_DIR}/${SERVICE}.yml" ); done
  # the installer adds these mounts when it adopted an existing Document Server
  case " $1 " in
    *" ds "* | *" docker-compose "*) [ -f "${INSTALL_DIR}/config/ds-mounts.json" ] && YML_ARGS+=( -f "${INSTALL_DIR}/config/ds-mounts.json" ) ;;
  esac
  return 0
}

# The 4testing images carry the builds of every branch, so a release or hotfix branch takes the newest build of its own version
branch_docker_tag() {
  local VERSION TOKEN TAG
  VERSION=$(grep -oP '^(release|hotfix)/v\K[0-9]+\.[0-9]+\.[0-9]+' <<< "${GITHUB_REF_NAME:-}" || true)
  [ -n "$VERSION" ] || return 0
  # The credentials and the token reach jq and curl through the environment and pipes, so no process gets them as arguments
  TOKEN=$(HUB_USERNAME="$DOCKERHUB_USERNAME_PAT" HUB_PASSWORD="$DOCKERHUB_TOKEN_PAT" jq -n '{username: env.HUB_USERNAME, password: env.HUB_PASSWORD}' \
    | curl -fsS --retry 3 --max-time 30 -H "Content-Type: application/json" -X POST -d @- https://hub.docker.com/v2/users/login/ | jq -r '.token // empty' || true)
  # Docker Hub lists ordering=last_updated newest first (unlike the DRF convention; -last_updated is oldest first), so the latest build is on the first page
  TAG=$({ [ -z "$TOKEN" ] || printf 'Authorization: JWT %s\n' "$TOKEN"; } \
    | curl -fsS --retry 3 --max-time 30 -H @- \
      "https://hub.docker.com/v2/repositories/onlyoffice/4testing-apps/tags?page_size=100&ordering=last_updated&name=${VERSION}." \
    | jq -r '.results[].name' | grep -E "^${VERSION//./\\.}\.[0-9]+$" | sort -V | tail -n 1 || true)
  [ -n "$TAG" ] || { echo "::error::No 4testing-apps image tag for ${VERSION}." >&2; return 1; }
  echo "$TAG"
}

# Swap on never-written blocks freezes runners with a device-mapper root (actions/runner-images#15576); 0 = the installer must get -ms false
prepare_written_swap() {
  local SWAPFILE="/written_swapfile"
  [[ "$(findmnt -no SOURCE /)" == /dev/mapper/* ]] || return 1
  ! swapon --show=NAME --noheadings | grep -qx "$SWAPFILE" || return 0
  echo "The root disk is a device-mapper volume, writing a 6 GB swap file block by block..."
  { sudo dd if=/dev/zero of="$SWAPFILE" bs=1M count=6144 oflag=direct status=none && sudo chmod 600 "$SWAPFILE" \
    && sudo mkswap "$SWAPFILE" >/dev/null && sudo swapon "$SWAPFILE"; } \
    || { sudo rm -f "$SWAPFILE"; echo "::warning::The swap file was not created, the installation runs without swap."; }
}

run_installer() {
  local PATCHED_SCRIPT; PATCHED_SCRIPT=$(mktemp --suffix=.sh)
  cp "${GITHUB_WORKSPACE}/install/OneClickInstall/install-Docker.sh" "$PATCHED_SCRIPT"

  # compose prints every layer of a pull as a separate line when the output is not a terminal, and sudo drops the variable without env
  # The mode arguments are split on whitespace only, so nothing in them is ever evaluated by the shell
  local MODE_ARGS; read -r -a MODE_ARGS <<< "$*"
  local INSTALL_ARGS=(-skiphc true -noni true -gb "$GITHUB_REF_NAME" "${MODE_ARGS[@]}")
  [ "${IS_4TESTING:-true}" != "false" ] && \
    INSTALL_ARGS+=(-s 4testing- -un "$DOCKERHUB_USERNAME_PAT" -p "$DOCKERHUB_TOKEN_PAT")
  if [ "${IS_4TESTING:-true}" != "false" ] && [ -z "${DOCKER_TAG:-}" ]; then
    DOCKER_TAG=$(branch_docker_tag) || exit 1
    [ -n "$DOCKER_TAG" ] && echo "4testing image tag of ${GITHUB_REF_NAME}: ${DOCKER_TAG}"
  fi
  [ -n "${DOCKER_TAG:-}" ] && INSTALL_ARGS+=(-dsv "$DOCKER_TAG")
  if prepare_written_swap; then INSTALL_ARGS+=(-ms false); fi

  # The outbound-proxy of GitHub holds 127.0.0.2:443 on some runners (actions/runner-images#15496), so HTTPS gets another port there; a port published by Docker does not count
  local PORT_OWNER; PORT_OWNER=$(sudo ss -Hltnp 'sport = :443' | grep -v docker-proxy | tr -s ' ' | paste -sd';' || true)
  if [ -n "$PORT_OWNER" ]; then
    echo "::notice::Port 443 is taken on this runner, HTTPS is installed on port 8443. Owner: ${PORT_OWNER}"
    INSTALL_ARGS+=(-eph 8443)
  fi

  sed -i "1i set -x" "$PATCHED_SCRIPT"

  sudo env COMPOSE_PROGRESS=quiet bash "$PATCHED_SCRIPT" "${INSTALL_ARGS[@]}" || exit $?
  wait_for_containers
}

test_install() {
  run_installer "${1:-}"
}

check_services() {
  local SERVICES_STR="$1"
  [ "$SERVICES_STR" = "auto" ] && SERVICES_STR=$(default_services)
  local YML_ARGS=() MISSING_COUNT=0 SVC_LIST SERVICE
  compose_args "$SERVICES_STR"
  SVC_LIST=$(sudo docker compose "${YML_ARGS[@]}" config --services) || \
    { echo "::error::Could not read the installed Compose configuration."; return 1; }
  [ -n "$SVC_LIST" ] || { echo "::error::No services found in the Compose configuration."; return 1; }
  for SERVICE in $SVC_LIST; do
    sudo docker compose "${YML_ARGS[@]}" ps --all "$SERVICE" | grep -Fq "$SERVICE" || \
      { echo "::error::$SERVICE was not created"; MISSING_COUNT=$((MISSING_COUNT+1)); }
  done
  [ "$MISSING_COUNT" -gt 0 ] && { echo "::error::$MISSING_COUNT service(s) were not created."; exit 1; } || true
}

# Services of the installed deployment, as the matrix of the install workflow lists them
default_services() {
  case "$(detect_mode)" in
    standalone) echo "docker-compose" ;;
    stack)      echo "apps-stack dashboards db ds fluent opensearch proxy rabbitmq redis" ;;
    *)          echo "apps identity dashboards db ds fluent opensearch proxy rabbitmq redis" ;;
  esac
}

detect_mode() {
  if docker ps --all --format '{{.Names}}' | grep -qx 'onlyoffice-apps'; then
    echo standalone
  elif docker ps --all --format '{{.Names}}' | grep -qx 'onlyoffice-dotnet-services'; then
    echo stack
  else
    echo microservices
  fi
}

smoke_test() {
  # later phases of the same job find the packages already installed
  python3 -c 'import pytest, selenium' 2>/dev/null || \
    PIP_BREAK_SYSTEM_PACKAGES=1 pip install -q --disable-pip-version-check -r tests/smoke/requirements.txt

  # arm64 runners have no Chrome/chromedriver builds — fall back to the selenium container there
  if ! command -v google-chrome >/dev/null; then
    # later phases reuse the container started by the first one
    if ! docker ps --all --format '{{.Names}}' | grep -qx selenium; then
      docker pull -q selenium/standalone-chromium:latest
      # the co-editing test drives two browsers at once
      docker run -d --name selenium --network host --shm-size 2g -e SE_NODE_MAX_SESSIONS=2 -e SE_NODE_OVERRIDE_MAX_SESSIONS=true selenium/standalone-chromium:latest
    fi
    timeout 60 bash -c 'until curl -sf http://localhost:4444/status | grep -qE "\"ready\":\s*true"; do sleep 2; done'       || { echo "::error::selenium container is not ready"; exit 1; }
    export SELENIUM_REMOTE_URL=http://localhost:4444
  fi

  DEPLOYMENT_MODE=$(detect_mode)
  export DEPLOYMENT_MODE
  export SMOKE_STATE_FILE="${SMOKE_STATE_FILE:-${STATE_DIR}/smoke-state.json}"
  export SMOKE_SUMMARY_FILE="$SUMMARY_STAGING"
  if [ "$DEPLOYMENT_MODE" != "standalone" ]; then
    DASHBOARDS_USERNAME=$(env_value DASHBOARDS_USERNAME)
    DASHBOARDS_PASSWORD=$(env_value DASHBOARDS_PASSWORD)
    export DASHBOARDS_USERNAME DASHBOARDS_PASSWORD
  fi

  wait_font_generation
  python3 -m pytest tests/smoke/smoke_test.py -v -s "$@" || { print_document_server_logs; return 1; }
}

# Document Server restarts docservice when its background font generation ends, which drops editor sessions opened before
wait_font_generation() {
  local DEADLINE=$((SECONDS + 600))
  pgrep -f documentserver-generate-allfonts >/dev/null || return 0
  echo "Waiting for the Document Server font generation..."
  while pgrep -f documentserver-generate-allfonts >/dev/null; do
    [ "$SECONDS" -lt "$DEADLINE" ] || { echo "::warning::Document Server font generation is still running; editor tests may fail."; return 0; }
    sleep 5
  done
}

print_document_server_logs() {
  local CONTAINER
  while IFS= read -r CONTAINER; do
    echo "::group::Logs for container $CONTAINER"
    docker logs --tail 200 "$CONTAINER" 2>&1
    echo "::endgroup::"
  done < <(docker ps --all --format '{{.Names}}' | grep -E -- '-document-server$' || true)
}

restart_services() {
  local YML_ARGS=()
  compose_args "$1"
  echo "Recreating the containers (volumes are kept)..."
  sudo docker compose "${YML_ARGS[@]}" down || { echo "::error::docker compose down failed."; return 1; }
  sudo docker compose "${YML_ARGS[@]}" up -d --quiet-pull || { echo "::error::docker compose up failed."; return 1; }
  wait_for_containers
}

log_audit() {
  # log levels: NLog/Java print ERROR and FATAL, Fluent Bit prints [error]; plain words like "fatal" do not count
  local FAILED=0 PATTERN='(^|[^A-Za-z])(ERROR|FATAL)([^A-Za-z]|$)|\[(error|fatal)\]'
  # crash signatures that carry no log level, matched in any case
  local CRASH_PATTERN='panic|unhandled exception|outofmemory|segmentation fault'
  local CONTAINER_IDS=() NAME RESTARTS OOM_KILLED STATE EXIT_CODE LOG_LINES ERROR_LINES MATCHES SAMPLE
  local ROWS=()
  mapfile -t CONTAINER_IDS < <(docker ps --all --quiet --filter "name=^onlyoffice")
  [ "${#CONTAINER_IDS[@]}" -gt 0 ] || { echo "::error::No containers to audit."; return 1; }

  while read -r NAME RESTARTS OOM_KILLED STATE EXIT_CODE; do
    NAME="${NAME#/}"
    if [ "$OOM_KILLED" = "true" ]; then
      echo "::error::$NAME was killed by the OOM killer."
      ROWS+=("| \`$NAME\` | ❌ | OOM killed |")
      FAILED=1
    fi
    if [ "$STATE" = "exited" ] && [ "$EXIT_CODE" != "0" ]; then
      echo "::error::$NAME exited with code $EXIT_CODE."
      ROWS+=("| \`$NAME\` | ❌ | exited with code $EXIT_CODE |")
      FAILED=1
    fi
    if [ "$RESTARTS" -gt 0 ]; then
      echo "::warning::$NAME was restarted $RESTARTS time(s)."
      ROWS+=("| \`$NAME\` | ⚠️ | restarted $RESTARTS time(s) |")
    fi
    # OpenSearch prints ERROR lines of its own plugins during a normal start
    case "$NAME" in *-opensearch) continue ;; esac
    # a container removed in the meantime must not stop the audit of the others
    LOG_LINES=$(docker logs --tail 2000 "$NAME" 2>&1) || true
    # both passes keep the order of the log; a line found by both passes is listed once
    ERROR_LINES=$({ grep -nE "$PATTERN" <<< "$LOG_LINES"; grep -niE "$CRASH_PATTERN" <<< "$LOG_LINES"; } | sort -t: -k1,1n -u | cut -d: -f2- || true)
    MATCHES=$(grep -c . <<< "$ERROR_LINES" || true)
    if [ "$MATCHES" -gt 0 ]; then
      # the first line goes to the summary without characters that break a table cell
      SAMPLE=$(head -n 1 <<< "$ERROR_LINES" | cut -c1-150 | tr '|`' '  ')
      echo "::warning::$NAME logged $MATCHES error line(s), e.g. $SAMPLE"
      ROWS+=("| \`$NAME\` | ⚠️ | $MATCHES error line(s), e.g. $SAMPLE |")
    fi
  done < <(docker inspect --format '{{.Name}} {{.RestartCount}} {{.State.OOMKilled}} {{.State.Status}} {{.State.ExitCode}}' "${CONTAINER_IDS[@]}")

  # kept until the summary step, which prints it right before the container table
  {
    if [ "${#ROWS[@]}" -eq 0 ]; then
      # a collapsible line like the others, so that all lines start at the same position
      echo "<details><summary><code>$(summary_title "Container audit") — ✅ clean</code></summary>"
      echo
      echo "No OOM kills, crashes, restarts or error lines in the last 2000 log lines of each container."
      echo
      echo "</details>"
    else
      echo "<details open><summary><code>$(summary_title "Container audit") — $([ "$FAILED" -ne 0 ] && echo "❌" || echo "⚠️") ${#ROWS[@]} finding(s)</code></summary>"
      echo
      echo "| Container | | Finding |"
      echo "|---|---|---|"
      printf '%s\n' "${ROWS[@]}"
      echo
      echo "</details>"
    fi
    echo
  } > "${STATE_DIR}/audit-summary.md"

  return "$FAILED"
}

write_summary() {
  local NAME IMAGE STATE HEALTH RESTARTS EXIT_CODE ROW TOTAL=0 HEALTHY=0
  if [ -f "${STATE_DIR}/audit-summary.md" ]; then
    summary_append < "${STATE_DIR}/audit-summary.md"
    rm -f "${STATE_DIR}/audit-summary.md"
  fi
  local OK_ROWS=() PROBLEM_ROWS=()
  while IFS='|' read -r NAME IMAGE STATE HEALTH RESTARTS EXIT_CODE; do
    [ -n "$NAME" ] || continue
    TOTAL=$((TOTAL+1))
    ROW="| \`$NAME\` | $IMAGE | $STATE | $HEALTH | $RESTARTS |"
    # a finished one-shot container (migration runner) is fine, a running unhealthy or restarted one is not
    if { [ "$STATE" = "running" ] && [ "$HEALTH" != "healthy" ] && [ "$HEALTH" != "-" ]; } \
        || { [ "$STATE" != "running" ] && [ "$EXIT_CODE" != "0" ]; } || [ "$RESTARTS" -gt 0 ]; then
      PROBLEM_ROWS+=("$ROW")
    else
      OK_ROWS+=("$ROW")
      HEALTHY=$((HEALTHY+1))
    fi
  done < <(docker ps --all --quiet | xargs -r docker inspect --format \
    '{{slice .Name 1}}|{{.Config.Image}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}|{{.RestartCount}}|{{.State.ExitCode}}')

  {
    # open only when something is wrong; the problem rows come first
    echo "<details$([ "${#PROBLEM_ROWS[@]}" -gt 0 ] && echo " open")><summary><code>$(summary_title "Containers") — ${HEALTHY} of ${TOTAL} are fine</code></summary>"
    echo
    echo "| Container | Image | State | Health | Restarts |"
    echo "|---|---|---|---|---|"
    [ "${#PROBLEM_ROWS[@]}" -eq 0 ] || printf '%s\n' "${PROBLEM_ROWS[@]}"
    printf '%s\n' "${OK_ROWS[@]}"
    echo
    echo "</details>"
    echo
  } | summary_append
  publish_summary
}

# One run of the released installer; it carries on after a failed pull, so only a created onlyoffice-api counts as success
try_released_install() {
  RELEASED_INSTALL_ERROR=""
  # The released script is the final DocSpace one and asks for confirmation, which has to be given up front without a terminal
  sudo env COMPOSE_PROGRESS=quiet DOCSPACE_LEGACY_CONFIRMED=true bash "$@" || { RELEASED_INSTALL_ERROR="The released installer failed."; return 1; }
  wait_for_containers
  docker inspect onlyoffice-api >/dev/null 2>&1 || { RELEASED_INSTALL_ERROR="onlyoffice-api was not created by the released installer."; return 1; }
}

# Clears a failed released install so that the next run starts as on a fresh runner, where nothing else uses Docker yet
remove_released_install() {
  local FAILED=0 CONTAINERS
  # a pipe would hide a failed docker ps behind the status of xargs
  CONTAINERS=$(docker ps --all --quiet) || FAILED=1
  xargs -r sudo docker rm --force >/dev/null <<< "$CONTAINERS" || FAILED=1
  sudo docker volume prune --all --force >/dev/null || FAILED=1
  sudo docker network prune --force >/dev/null || FAILED=1
  sudo rm -rf "$INSTALL_DIR" || FAILED=1
  return "$FAILED"
}

install_previous() {
  local OLD_SCRIPT; OLD_SCRIPT=$(mktemp --suffix=.sh)
  local ARGS=(-skiphc true -noni true)
  [ -n "${PREVIOUS_VERSION:-}" ] && ARGS+=(-dsv "$PREVIOUS_VERSION")
  if prepare_written_swap; then ARGS+=(-ms false); fi
  # The installer pulls as root, where the login of the job does not apply; -un/-p would also put the token on its command line
  if [ -n "${DOCKERHUB_USERNAME_PAT:-}" ] && [ -n "${DOCKERHUB_TOKEN_PAT:-}" ]; then
    printf '%s' "$DOCKERHUB_TOKEN_PAT" | sudo docker login --username "$DOCKERHUB_USERNAME_PAT" --password-stdin >/dev/null \
      || echo "::warning::Docker Hub login as root failed; the released installer pulls anonymously."
  fi

  # the latest release still ships under the DocSpace name
  curl -fsSL --retry 3 --retry-delay 2 "https://download.onlyoffice.com/docspace/install-Docker.sh" -o "$OLD_SCRIPT" || \
    { echo "::error::Could not download the released install-Docker.sh."; return 1; }
  if ! try_released_install "$OLD_SCRIPT" "${ARGS[@]}"; then
    # Docker Hub fails now and then (500 on manifests, TLS timeouts, tag lookups), and the released installer has no retries of its own
    echo "::warning::${RELEASED_INSTALL_ERROR} Retrying once on a clean host in 60 s."
    remove_released_install || echo "::warning::Could not clear the failed install completely."
    sleep 60
    try_released_install "$OLD_SCRIPT" "${ARGS[@]}" || { echo "::error::${RELEASED_INSTALL_ERROR}"; return 1; }
  fi

  local IMAGE
  IMAGE=$(docker inspect --format '{{.Config.Image}}' onlyoffice-api) || { echo "::error::Could not read the image of onlyoffice-api."; return 1; }
  echo "${IMAGE##*:}" > "${STATE_DIR}/previous-image-tag"
  echo "Installed release: ${IMAGE}"
}

# One line every 15 s, so that the log of a slow or failed update shows whether the memory ran out
sample_resources() {
  while true; do
    echo "[resources] $(date -u +%T) load $(cut -d ' ' -f 1-3 /proc/loadavg)," \
      "$(free -m | awk '/^Mem:/ { printf "%d of %d MB available", $7, $2 } /^Swap:/ { printf ", swap %d of %d MB used", $3, $2 }')," \
      "top: $(timeout 10 docker stats --no-stream --format '{{.MemUsage}} {{.Name}}' 2>/dev/null | sed 's| / [^ ]*||' | sort -rh | head -n 5 | paste -sd ',')"
    sleep 15 >/dev/null 2>&1  # the sleep orphaned by the kill must not keep the step output open
  done
}

update_install() {
  sample_resources &
  SAMPLER_PID=$!
  trap 'kill "$SAMPLER_PID" 2>/dev/null || true' EXIT
  run_installer "-u true" "${1:-}"
}

verify_update() {
  local OLD_TAG NEW_TAG LEFTOVERS QUEUES ROLE
  OLD_TAG=$(cat "${STATE_DIR}/previous-image-tag")
  NEW_TAG=$(env_value DOCKER_TAG)
  echo "Previous release tag: ${OLD_TAG}, installed tag: ${NEW_TAG}"
  { [ -n "$NEW_TAG" ] && [ "$NEW_TAG" != "$OLD_TAG" ]; } || \
    { echo "::error::DOCKER_TAG did not change after the update (${OLD_TAG} -> ${NEW_TAG})."; return 1; }
  # compare the tag as a plain string: its dots must not act as regex wildcards
  LEFTOVERS=$(docker ps --all --format '{{.Names}} {{.Image}}' \
    | awk -v suffix=":${OLD_TAG}" 'substr($2, length($2) - length(suffix) + 1) == suffix')
  if [ -n "$LEFTOVERS" ]; then
    echo "::error::Containers still use the previous release:"
    echo "$LEFTOVERS"
    return 1
  fi
  if [ "$(detect_mode)" = "microservices" ]; then
    # the queues of the services before 4.1: every host reads the queue of its role now
    QUEUES=$(event_bus_queues) || { echo "::error::Could not list the RabbitMQ queues."; return 1; }
    echo "Event bus queues (name messages consumers):"; echo "$QUEUES"
    LEFTOVERS=$(awk '$1 ~ /^asc_event_bus_(ai_service|backup|files_service|notify|studio_notify|telegram|webstudio)_queue(_dlx)?$/' <<< "$QUEUES")
    [ -z "$LEFTOVERS" ] || { echo "::error::Event bus queues of the previous release are left:"; echo "$LEFTOVERS"; return 1; }
    # a role that did not subscribe loses its events silently
    for ROLE in worker files_worker backup_worker; do
      awk -v queue="asc_event_bus_${ROLE}_queue" '$1 == queue && $3 > 0 { found = 1 } END { exit !found }' <<< "$QUEUES" || \
        { echo "::error::asc_event_bus_${ROLE}_queue has no consumer."; return 1; }
    done
  fi
  {
    echo "<details><summary><code>$(summary_title "Update") — ${OLD_TAG} → ${NEW_TAG}</code></summary>"
    echo
    echo "No container runs the previous release any more."
    echo
    echo "</details>"
    echo
  } | summary_append
}

switch_mode() {
  run_installer "-dm ${1:?mode}"
}

# Event bus queues of the bundled RabbitMQ as "name messages consumers" lines
event_bus_queues() {
  local VHOST; VHOST=$(env_value RABBIT_VIRTUAL_HOST)
  docker exec onlyoffice-rabbitmq rabbitmqctl list_queues -p "${VHOST:-/}" --quiet --no-table-headers name messages consumers \
    | awk '$1 ~ /^asc_event_bus_/' | sort
  return "${PIPESTATUS[0]}"  # a failed rabbitmqctl, not the sort after it
}

# Run after some traffic (a smoke test): a queue bound to the exchange that no service reads fills up, which is what an incomplete cleanup of a switch leaves.
verify_switch() {
  local MODE="${1:?mode}" ACTUAL LEFTOVERS QUEUES ORPHANS EXTRA FAILED=0
  ACTUAL=$(detect_mode)
  [ "$ACTUAL" = "$MODE" ] || { echo "::error::The deployment mode is ${ACTUAL}, expected ${MODE}."; return 1; }

  case "$MODE" in
    stack)
      LEFTOVERS=$(docker ps --all --format '{{.Names}}' | grep -xE 'onlyoffice-(api|api-system|studio|studio-notify|files|files-worker|people-server|notify|backup|backup-worker|clear-events|ai|ai-worker|ai-chat|telegram|healthchecks|migration-runner|identity-api|identity-authorization|socket|worker|ssoauth|doceditor|login|management|sdk)' || true) ;;
    microservices)
      LEFTOVERS=$(docker ps --all --format '{{.Names}}' | grep -xE 'onlyoffice-(dotnet|node|java)-services' || true) ;;
    *) echo "::error::verify-switch supports stack and microservices, not ${MODE}."; return 1 ;;
  esac
  if [ -n "$LEFTOVERS" ]; then
    echo "::error::Containers of the previous mode are left:"; echo "$LEFTOVERS"; FAILED=1
  fi

  QUEUES=$(event_bus_queues) || { echo "::error::Could not list the RabbitMQ queues."; return 1; }
  [ -n "$QUEUES" ] || { echo "::error::RabbitMQ has no event bus queues."; return 1; }
  echo "Event bus queues (name messages consumers):"; echo "$QUEUES"
  ORPHANS=$(awk '$1 !~ /_dlx$/ && $2 > 0 && $3 == 0' <<< "$QUEUES")
  if [ -n "$ORPHANS" ]; then
    echo "::error::Event bus queues hold messages that no service reads:"; echo "$ORPHANS"; FAILED=1
  fi
  if [ "$MODE" = "stack" ]; then
    # ASC.Monolith reads every event from the default queue; the installer deletes the per-service queues
    EXTRA=$(awk '$1 != "asc_event_bus_default_queue" && $1 != "asc_event_bus_default_queue_dlx"' <<< "$QUEUES")
    if [ -n "$EXTRA" ]; then
      echo "::error::Per-service event bus queues are left in the stack:"; echo "$EXTRA"; FAILED=1
    fi
    awk '$1 == "asc_event_bus_default_queue" && $3 > 0 { found = 1 } END { exit !found }' <<< "$QUEUES" || \
      { echo "::error::asc_event_bus_default_queue has no consumer in the stack."; FAILED=1; }
  fi
  awk '$1 ~ /_dlx$/ && $2 > 0 { printf "::warning::%s holds %d dead-lettered message(s).\n", $1, $2 }' <<< "$QUEUES"

  {
    echo "<details$([ "$FAILED" = 0 ] || echo " open")><summary><code>$(summary_title "Switch to ${MODE}") — $([ "$FAILED" = 0 ] && echo passed || echo FAILED)</code></summary>"
    echo
    echo '```'
    echo "name messages consumers"
    echo "$QUEUES"
    echo '```'
    echo
    echo "</details>"
    echo
  } | summary_append
  return "$FAILED"
}

case "$COMMAND" in
  test-install)     test_install "$2" ;;
  check-services)   check_services "$2" ;;
  status)           print_status ;;
  logs)             print_logs ;;
  smoke-test)       shift; smoke_test "$@" ;;
  restart)          restart_services "$2" ;;
  log-audit)        log_audit ;;
  summary)          write_summary ;;
  install-previous) install_previous ;;
  update-install)   update_install "$2" ;;
  verify-update)    verify_update ;;
  switch-mode)      switch_mode "$2" ;;
  verify-switch)    verify_switch "$2" ;;
  *)                echo "Unknown command: $COMMAND"; exit 1 ;;
esac
