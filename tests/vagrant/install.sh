#!/bin/bash

set -e

# Vagrant and the ARM workflow run this script as root.
while [ "$1" != "" ]; do
	case $1 in
    -ds  | --download-scripts  ) [ -n "$2" ] && DOWNLOAD_SCRIPTS="$2"      && shift ;;
    -arg | --arguments         ) [ -n "$2" ] && ARGUMENTS="$2"             && shift ;;
    -tr  | --test-repo         ) [ -n "$2" ] && TEST_REPO_ENABLE="$2"      && shift ;;
    -pv  | --pin-version       ) [ -n "$2" ] && PIN_VERSION="$2"           && shift ;;
    -v   | --version           ) [ -n "$2" ] && VER="$2"                  && shift ;;
    -am  | --apt-mirror        ) [ -n "$2" ] && APT_MIRROR="$2"           && shift ;;
  esac
  shift
done

export TERM=xterm-256color

get_colors() {
    export LINE_SEPARATOR="-----------------------------------------"
    export COLOR_BLUE=$'\e[34m' COLOR_GREEN=$'\e[32m' COLOR_RED=$'\e[31m' COLOR_RESET=$'\e[0m' COLOR_YELLOW=$'\e[33m'
}

check_hw() {
    echo "${COLOR_RED} $(free -h) ${COLOR_RESET}"
    echo "${COLOR_RED} $(nproc) ${COLOR_RESET}"
    echo "${COLOR_RED} $(df -h) ${COLOR_RESET}"
}

add-repo-deb() {
  echo "deb [signed-by=/usr/share/keyrings/onlyoffice.gpg] https://nexus.onlyoffice.com/repository/4testing-debian stable main" | \
  tee /etc/apt/sources.list.d/onlyoffice4testing.list
  curl -fsSL https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE | \
  gpg --batch --yes --dearmor -o /usr/share/keyrings/onlyoffice.gpg
}

# The 4testing repositories hold the builds of every branch; a pinned version (4.1.0) leaves only its builds, with a build number (4.1.0.897) only that build
is-build-pinned() {
  [[ "${PIN_VERSION}" =~ ^[0-9]+(\.[0-9]+){3}$ ]]
}

pin-apps-deb() {
  local PACKAGE_VERSION="${PIN_VERSION}.*"
  if is-build-pinned; then PACKAGE_VERSION="${PIN_VERSION}"; fi
  printf 'Package: onlyoffice-apps*\nPin: version %s\nPin-Priority: 1001\n' "${PACKAGE_VERSION}" > /etc/apt/preferences.d/onlyoffice-apps-4testing
}

pin-apps-rpm() {
  local PACKAGE_VERSION="${PIN_VERSION}-*"
  # The build number is the release of the RPM package
  if is-build-pinned; then PACKAGE_VERSION="${PIN_VERSION%.*}-${PIN_VERSION##*.}"; fi
  # The priority wins over a higher version in the release repository, like the 1001 of apt
  printf 'includepkgs=onlyoffice-apps*-%s docspace*\npriority=1\n' "${PACKAGE_VERSION}" >> /etc/yum.repos.d/onlyoffice4testing.repo
}

# Without the pinned build in the 4testing repository another version is installed and the test passes for the wrong packages
check-pinned-build() {
  local INSTALLED_VERSION
  if [[ "$ID" == "ubuntu" || "$ID" == "debian" ]]; then
    INSTALLED_VERSION=$(dpkg-query -W -f='${Version}' onlyoffice-apps)
  else
    INSTALLED_VERSION=$(rpm -q --qf '%{VERSION}.%{RELEASE}' onlyoffice-apps)
  fi
  [ "${INSTALLED_VERSION}" = "${PIN_VERSION}" ] || { echo "::error::Installed Apps ${INSTALLED_VERSION} instead of the build ${PIN_VERSION}"; exit 1; }
  echo "${COLOR_GREEN}[OK] INSTALL: Apps build ${INSTALLED_VERSION}${COLOR_RESET}"
}

add-repo-rpm() {
  cat > /etc/yum.repos.d/onlyoffice4testing.repo <<END
[onlyoffice4testing]
name=onlyoffice4testing repo
baseurl=https://nexus.onlyoffice.com/repository/centos-testing/4testing/main/noarch
gpgcheck=1
enabled=1
gpgkey=https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE
END
}

add-repo-deb-docs() {
  echo "deb [trusted=yes] https://s3.eu-west-1.amazonaws.com/repo-doc-onlyoffice-com/repo/debian stable ${VER}" | \
  tee /etc/apt/sources.list.d/onlyoffice-dev.list
}

use-apt-mirror() {
  # The default Ubuntu archive is often slow from CI runners; the runner passes a closer mirror
  local SOURCES
  for SOURCES in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [ -f "$SOURCES" ] || continue
    sed -Ei "s#https?://(([a-z]{2}\.)?archive|security)\.ubuntu\.com/ubuntu/?#${APT_MIRROR%/}/#g" "$SOURCES"
  done
  echo "${COLOR_GREEN}[OK] PREPARE_VM: Ubuntu packages come from ${APT_MIRROR}${COLOR_RESET}"
}

seed-docs-deb() {
  # A Docs package the runner prefetched spares a slow download in the VM; apt checks its hash and downloads it again on a mismatch
  local PACKAGE
  for PACKAGE in /vagrant/prefetch/onlyoffice-documentserver_*.deb; do
    [ -f "$PACKAGE" ] || continue
    if cp -f "$PACKAGE" /var/cache/apt/archives/; then
      echo "${COLOR_GREEN}[OK] PREPARE_VM: $(basename "$PACKAGE") put into the apt cache${COLOR_RESET}"
    else
      echo "${COLOR_YELLOW}PREPARE_VM: could not copy $(basename "$PACKAGE"), apt downloads it${COLOR_RESET}"
    fi
  done
}

add-repo-rpm-docs() {
  curl -fsSL "https://s3.eu-west-1.amazonaws.com/repo-doc-onlyoffice-com/repo/centos/onlyoffice-dev-${VER}.repo" \
    -o "/etc/yum.repos.d/onlyoffice-dev-${VER}.repo"
}

prepare_vm() {
  # Ensure curl and gpg are installed
  if ! command -v curl >/dev/null 2>&1; then
    (command -v apt-get >/dev/null 2>&1 && apt-get update -y && apt-get install -y curl) || (command -v dnf >/dev/null 2>&1 && dnf install -y curl)
  fi
  if ! command -v gpg >/dev/null 2>&1; then
    (command -v apt-get >/dev/null 2>&1 && apt-get update -y && apt-get install -y gnupg) || (command -v dnf >/dev/null 2>&1 && dnf install -y gnupg2)
  fi

  if [ -f /etc/os-release ]; then
    source /etc/os-release
case $ID in
  ubuntu|debian)
      [[ "$ID" == "ubuntu" && -n "${APT_MIRROR}" ]] && use-apt-mirror
      if [[ "${TEST_REPO_ENABLE}" == 'true' ]]; then
        add-repo-deb
        if [ -n "${PIN_VERSION}" ]; then pin-apps-deb; else rm -f /etc/apt/preferences.d/onlyoffice-apps-4testing; fi
        # Without a Docs version the Docs dev repository stays out and the released Docs is installed
        if [ -n "${VER}" ]; then add-repo-deb-docs; else rm -f /etc/apt/sources.list.d/onlyoffice-dev.list; fi
        seed-docs-deb
      else
        rm -f /etc/apt/sources.list.d/onlyoffice4testing.list /etc/apt/preferences.d/onlyoffice-apps-4testing
        rm -f /etc/apt/sources.list.d/onlyoffice-dev.list
      fi
      ;;

  centos|fedora|rhel)
      if [[ "${TEST_REPO_ENABLE}" == 'true' ]]; then
        add-repo-rpm
        if [ -n "${PIN_VERSION}" ]; then pin-apps-rpm; fi
        if [ -n "${VER}" ]; then add-repo-rpm-docs; else rm -f /etc/yum.repos.d/onlyoffice-dev-*.repo; fi
      else
        rm -f /etc/yum.repos.d/onlyoffice4testing.repo
        rm -f /etc/yum.repos.d/onlyoffice-dev-*.repo
      fi

      if [ "$ID" = "rhel" ] && [ "${VERSION_ID%%.*}" = "9" ]; then
          cat <<'EOF' | tee /etc/yum.repos.d/centos-stream-9.repo
[centos9s-baseos]
name=CentOS Stream 9 - BaseOS
baseurl=http://mirror.stream.centos.org/9-stream/BaseOS/x86_64/os/
enabled=1
gpgcheck=0

[centos9s-appstream]
name=CentOS Stream 9 - AppStream
baseurl=http://mirror.stream.centos.org/9-stream/AppStream/x86_64/os/
enabled=1
gpgcheck=0
EOF
      fi

      # Repositories with a mirror list drop a mirror that stays below 100 kB/s for 15 seconds, the dnf default is 1 kB/s
      sed -i -e '/^\(minrate\|timeout\)=/d' -e '/^metalink=/a minrate=100k\ntimeout=15' /etc/yum.repos.d/*.repo
      grep -Hc '^minrate=' /etc/yum.repos.d/*.repo || true
      ;;

  *)
      echo "${COLOR_RED}Failed to determine Linux dist${COLOR_RESET}"; exit 1
      ;;
esac

    if [[ "$ID" == "debian" ]]; then
      if dpkg -s postfix &>/dev/null; then
        apt-get remove -y postfix && echo "${COLOR_GREEN}[OK] PREPARE_VM: Postfix was removed${COLOR_RESET}"
      fi
    fi
  else
      echo "${COLOR_RED}File /etc/os-release doesn't exist${COLOR_RESET}"; exit 1
  fi

  # Some RPM boxes ship firewalld enabled — it blocks the port forwarded to the host
  if command -v firewall-cmd >/dev/null 2>&1; then
    systemctl disable --now firewalld 2>/dev/null || true
  fi

  # Permanently disable apt's background auto-update machinery for the lifetime of this
  # disposable VM - it randomly grabs the dpkg frontend lock (via unattended-upgrades) mid-test
  # and "systemctl stop" alone doesn't kill an already-running unattended-upgrade process
  if command -v apt-get >/dev/null 2>&1; then
    systemctl disable --now apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service 2>/dev/null || true
    systemctl mask apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service 2>/dev/null || true
    pkill -TERM -f '/usr/bin/unattended-upgrade' >/dev/null 2>&1 || true
    sleep 2
    pkill -KILL -f '/usr/bin/unattended-upgrade' >/dev/null 2>&1 || true
  fi

  # Clean up home folder
  rm -rf /home/vagrant/*
  [ -d /tmp/apps ] && mv /tmp/apps/* /home/vagrant

  echo '127.0.0.1 host4test' | tee -a /etc/hosts
  echo "${COLOR_GREEN}[OK] PREPARE_VM: Hostname was setting up${COLOR_RESET}"
}

install_apps() {
  INSTALL_START_TIME=$(date +%s)
  [[ "${DOWNLOAD_SCRIPTS}" == 'true' ]] && curl -fsSLO https://download.onlyoffice.com/apps/apps-install.sh || sed 's/set -e/set -xe/' -i *.sh
  bash apps-install.sh package ${ARGUMENTS} -log false || { echo "Exit code non-zero. Exit with 1."; exit 1; }
  if [[ "${TEST_REPO_ENABLE}" == 'true' ]] && is-build-pinned; then check-pinned-build; fi
  echo "::notice::Installation on "${ID:-unknown} ${VERSION_ID:-}" took $((($(date +%s) - INSTALL_START_TIME) / 60))m"
}

main() {
  get_colors
  
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 1: Preparing VM environment${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  prepare_vm
  
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 2: Checking hardware${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  check_hw
  
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 3: Installing${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  install_apps
}

main
