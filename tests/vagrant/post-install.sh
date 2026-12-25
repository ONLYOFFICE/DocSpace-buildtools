#!/bin/bash

set -e

export TERM=xterm-256color
LISTENERS_BEFORE_INSTALL="/var/tmp/oci-listeners-before-install"

get_colors() {
    export LINE_SEPARATOR="-----------------------------------------"
    export COLOR_BLUE=$'\e[34m' COLOR_GREEN=$'\e[32m' COLOR_RED=$'\e[31m' COLOR_RESET=$'\e[0m' COLOR_YELLOW=$'\e[33m'
}

healthcheck_systemd_services() {
  mapfile -t SERVICES_SYSTEMD < <(awk '/SERVICE_NAME=\(/{flag=1; next} /\)/{flag=0} flag' "build.sh" | sed -E 's/^[[:space:]]*|[[:space:]]*$//g; s/^/apps-/; s/$/.service/')
  SERVICES_SYSTEMD+=("ds-converter.service" "ds-docservice.service" "ds-metrics.service")
  service_exists "nginx.service" && SERVICES_SYSTEMD+=("nginx.service")

  local FAILED=0
  for service in "${SERVICES_SYSTEMD[@]}"; do
    [[ "$service" == *migration* ]] && continue;
    [[ "$service" =~ ^apps-(chat|meet-.*)\.service$ ]] && ! service_exists "$service" && continue # Optional packages, the installer does not install them
    if systemctl is-active --quiet "${service}"; then
      echo "${COLOR_GREEN}[OK] Service ${service} is running${COLOR_RESET}"
    else
      echo "${COLOR_RED}[FAILED] Service ${service} is not running${COLOR_RESET}"
      echo "::error::Service ${service} is not running"
      FAILED=1
    fi
  done

  return "$FAILED"
}

healthcheck_dead_systemd_services() {
  mapfile -t SERVICES_SYSTEMD_DEAD < <(
    {
      find /etc/systemd/system -type l -name 'apps-*.service' ! -exec test -e {} \; -print
      systemctl list-units --type=service --all --no-legend | awk '$1 ~ /^apps-.*\.service$/ && $2 == "not-found" {print $1}'
    } | sort -u
  )

  if [ "${#SERVICES_SYSTEMD_DEAD[@]}" -gt 0 ]; then
    echo "${COLOR_RED}[FAILED] Dead systemd services found:${COLOR_RESET}"
    printf '%s\n' "${SERVICES_SYSTEMD_DEAD[@]}"
    echo "::error::Dead systemd services found"
    return 1
  fi

  echo "${COLOR_GREEN}[OK] No dead systemd services found${COLOR_RESET}"
}

healthcheck_api() {
  for _ in $(seq 1 60); do
    if curl -fs --max-time 3 -o /dev/null "http://localhost/api/2.0/settings"; then
      echo "${COLOR_GREEN}[OK] ONLYOFFICE Apps API is ready${COLOR_RESET}"
      return 0
    fi
    sleep 1
  done

  echo "${COLOR_RED}[FAILED] ONLYOFFICE Apps API failed to become ready${COLOR_RESET}"
  echo "::error::ONLYOFFICE Apps API failed to become ready"
  return 1
}

check_external_ports() {
  LISTENERS=$(ss -H -lntp)
  LISTENERS=$(awk '$4 !~ /^(127\.|\[::1\]:|\[::ffff:127\.|::1:)/ && $4 !~ /:(22|80|443)$/' <<< "$LISTENERS")
  # Listeners of the OS image or the runner, saved by snapshot-listeners before the install, are not the product's
  if [[ -s "$LISTENERS_BEFORE_INSTALL" ]]; then
    LISTENERS=$(awk 'NR == FNR { before[$1]; next } !($4 in before)' "$LISTENERS_BEFORE_INSTALL" - <<< "$LISTENERS")
  else
    echo "${COLOR_YELLOW}[WARN] No ${LISTENERS_BEFORE_INSTALL} (snapshot-listeners did not run before the install), OS listeners are reported too${COLOR_RESET}"
  fi
  # passimd (fwupd cache sharing on Fedora) can start in the middle of the install
  LISTENERS=$(grep -v '"passimd"' <<< "$LISTENERS" || true)

  if [[ -n "$LISTENERS" ]]; then
    echo "${COLOR_YELLOW}[WARN] Unexpected external TCP listeners:${COLOR_RESET}"
    printf '%s\n' "$LISTENERS"
    echo "::warning title=External ports::Unexpected TCP listeners"
  else
    echo "${COLOR_GREEN}[OK] No unexpected external TCP listeners found${COLOR_RESET}"
  fi
}

service_exists() {
  systemctl list-unit-files "$1" --no-legend 2>/dev/null | grep -q .
}

dependency_logs() {
  local SERVICE
  local OPENSEARCH_INSTALL_LOG="/var/log/opensearch/install_demo_configuration.log"
  local SERVICES=(
    opensearch.service
    opensearch-dashboards.service
    mysqld.service
    mysql.service
    mariadb.service
    rabbitmq-server.service
    redis.service
    redis-server.service
    valkey.service
    openresty.service
    fluent-bit.service
  )

  echo "$LINE_SEPARATOR"
  echo "${COLOR_BLUE}DEPENDENCY DIAGNOSTICS${COLOR_RESET}"
  echo "$LINE_SEPARATOR"

  # Package installation can fail before the service starts.
  if [ -f "$OPENSEARCH_INSTALL_LOG" ]; then
    echo "$LINE_SEPARATOR"
    echo "${COLOR_GREEN}OpenSearch installation log: $OPENSEARCH_INSTALL_LOG${COLOR_RESET}"
    echo "$LINE_SEPARATOR"
    tail -n 200 "$OPENSEARCH_INSTALL_LOG" || true
  fi

  for SERVICE in "${SERVICES[@]}"; do
    service_exists "$SERVICE" || continue

    echo "$LINE_SEPARATOR"
    echo "${COLOR_GREEN}Status for systemd service: $SERVICE${COLOR_RESET}"
    echo "$LINE_SEPARATOR"
    systemctl status "$SERVICE" -l --no-pager || true

    echo "$LINE_SEPARATOR"
    echo "${COLOR_GREEN}Journal for systemd service: $SERVICE${COLOR_RESET}"
    echo "$LINE_SEPARATOR"
    journalctl -u "$SERVICE" -b -n 50 --no-pager || true
  done
}

services_logs() {
  mapfile -t SERVICES_SYSTEMD < <(awk '/SERVICE_NAME=\(/{flag=1; next} /\)/{flag=0} flag' "build.sh" | sed -E 's/^[[:space:]]*|[[:space:]]*$//g; s/^/apps-/; s/$/.service/')
  SERVICES_SYSTEMD+=("ds-converter.service" "ds-docservice.service" "ds-metrics.service")
  service_exists "nginx.service" && SERVICES_SYSTEMD+=("nginx.service")

  echo $LINE_SEPARATOR && echo "${COLOR_YELLOW}Failed systemd units${COLOR_RESET}" && echo $LINE_SEPARATOR
  systemctl --failed --no-pager || true

  for service in "${SERVICES_SYSTEMD[@]}"; do
    echo $LINE_SEPARATOR && echo "${COLOR_GREEN}Check logs for systemd service: $service${COLOR_RESET}" && echo $LINE_SEPARATOR
    journalctl -u "$service" -n 30 || true
  done

  dependency_logs

  local APPS_LOGS_DIR="/var/log/onlyoffice/apps"
  local DOCUMENTSERVER_LOGS_DIR="/var/log/onlyoffice/documentserver"

  for LOGS_DIR in "${APPS_LOGS_DIR}" "${DOCUMENTSERVER_LOGS_DIR}"; do
    echo $LINE_SEPARATOR && echo "${COLOR_YELLOW}Check logs for $(basename "${LOGS_DIR}"| tr '[:lower:]' '[:upper:]') ${COLOR_RESET}" && echo $LINE_SEPARATOR

    [ -d "${LOGS_DIR}" ] || { echo "${COLOR_YELLOW}Logs directory ${LOGS_DIR} not found${COLOR_RESET}"; continue; }

    find "${LOGS_DIR}" -type f -name "*.log" ! -name "*sql*" ! -name "*nginx*" | while read -r FILE; do
      echo $LINE_SEPARATOR && echo "${COLOR_GREEN}Logs from file: ${FILE}${COLOR_RESET}" && echo $LINE_SEPARATOR
      tail -30 "${FILE}" || true
    done
  done
}

uninstall_apps() {
  cd /home/vagrant
  local PLATFORM_SCRIPT="install-Debian.sh" LOCAL_SCRIPTS=false
  [[ -f /etc/redhat-release ]] && PLATFORM_SCRIPT="install-RedHat.sh"
  [[ -f "$PLATFORM_SCRIPT" ]] && LOCAL_SCRIPTS=true

  DEBIAN_FRONTEND=noninteractive bash apps-install.sh package -uni true -log false -ls "$LOCAL_SCRIPTS" <<< $'Y\nY' \
    || { echo "::error::Uninstall failed"; exit 1; }
  echo "${COLOR_GREEN}[OK] Package uninstalled${COLOR_RESET}"
}

dashboards_credentials() {
  # Prints user:password of the /dashboards/ basic auth for the smoke test, nothing when Dashboards is not installed
  local PASSWORD_FILE="/etc/onlyoffice/apps/.private/dashboards-password" USER_NAME
  service_exists "opensearch-dashboards.service" && [ -s "$PASSWORD_FILE" ] || return 0
  USER_NAME=$(cut -d: -f1 /etc/openresty/.htpasswd_dashboards /etc/nginx/.htpasswd_dashboards 2>/dev/null | head -1)
  printf '%s:%s\n' "${USER_NAME:-onlyoffice}" "$(head -1 "$PASSWORD_FILE")"
}

main() {
  get_colors

  case "${1:-logs}" in
    "healthcheck")
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      echo "${COLOR_BLUE}HEALTH CHECK${COLOR_RESET}"
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      local STATUS=0
      healthcheck_systemd_services || STATUS=1
      healthcheck_dead_systemd_services || STATUS=1
      healthcheck_api || STATUS=1
      return "$STATUS"
      ;;
    "uninstall")
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      echo "${COLOR_BLUE}UNINSTALL${COLOR_RESET}"
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      uninstall_apps
      ;;
    "snapshot-listeners")
      # Run before the install, so that external-ports reports only the TCP listeners that appear after it
      ss -H -lnt | awk '{ print $4 }' | sort -u > "$LISTENERS_BEFORE_INSTALL"
      echo "${COLOR_GREEN}[OK] Saved $(wc -l < "$LISTENERS_BEFORE_INSTALL") TCP listeners present before the install${COLOR_RESET}"
      ;;
    "external-ports")
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      echo "${COLOR_BLUE}EXTERNAL PORTS${COLOR_RESET}"
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      check_external_ports
      ;;
    "dashboards-credentials")
      dashboards_credentials
      ;;
    "logs")
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      echo "${COLOR_BLUE}COLLECTING SERVICE LOGS${COLOR_RESET}"
      echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
      services_logs
      ;;
    *)
      echo "Usage: $0 [snapshot-listeners|healthcheck|external-ports|uninstall|logs|dashboards-credentials]"
      exit 1
      ;;
  esac
}

main "$@"
