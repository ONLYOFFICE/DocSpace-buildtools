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

package_sysname="onlyoffice"
DS_COMMON_NAME="onlyoffice"
product="apps"
legacy_product="docspace"
product_name="${package_sysname^^} Apps"
package="${package_sysname}-${product}"
INSTALLATION_TYPE="enterprise"
MAKESWAP="true"
RES_APP_INSTALLED="is already installed"
RES_CHECK_PORTS="Please make sure that the ports are free."
RES_INSTALL_SUCCESS="Thank you for installing ${product_name}."
RES_QUESTIONS="In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"
INSTALL_FLUENT_BIT="true"

require_value() {
    [ -n "${2-}" ] || { echo "Error: Missing value for ${1}" >&2; exit 1; }
}

while [ "$1" != "" ]; do
    case "$1" in
        -h | '-?' | --help ) ;;
        # Only whether a value is present goes to the check, a secret value would show in the xtrace output
        -* ) require_value "$1" "${2:+set}" ;;
    esac

	case $1 in
        -u | --update )                     [ -n "$2" ] && UPDATE=$2 && shift ;;
        -uni | --uninstall )                [ -n "$2" ] && UNINSTALL=$2 && shift ;;
        -je | --jwtenabled )                [ -n "$2" ] && DS_JWT_ENABLED=$2 && shift ;;
        -jh | --jwtheader )                 [ -n "$2" ] && DS_JWT_HEADER=$2 && shift ;;
        -js | --jwtsecret )                 [ -n "$2" ] && DS_JWT_SECRET=$2 && shift ;;
        -gb | --gitbranch )                 [ -n "$2" ] && GIT_BRANCH=$2 && shift ;;
        -ifb | --installfluentbit )         [ -n "$2" ] && INSTALL_FLUENT_BIT=$2 && shift ;;
        -av | --appsversion | -dsv | --docspaceversion ) [ -n "$2" ] && PRODUCT_VERSION=$2 && shift ;;
        -du | --dashboardsusername )        [ -n "$2" ] && export DASHBOARDS_USERNAME=$2 && shift ;;
        -dp | --dashboardspassword )        [ -n "$2" ] && export DASHBOARDS_PASSWORD=$2 && shift ;;
        -ls | --localscripts )              [ -n "$2" ] && LOCAL_SCRIPTS=$2 && shift ;;
        -skiphc | --skiphardwarecheck )     [ -n "$2" ] && SKIP_HARDWARE_CHECK=$2 && shift ;;
        -it | --installationtype | --installation_type ) [ -n "$2" ] && INSTALLATION_TYPE="${2,,}" && shift ;;
        -ms | --makeswap )                  [ -n "$2" ] && MAKESWAP=$2 && shift ;;
        -h | '-?' | --help )
            echo "  Usage $0 [PARAMETER] [[PARAMETER], ...]"
            echo "    Parameters:"
            echo "      -it, --installationtype           installation type (community|developer|enterprise)"
            echo "      -u, --update                      use to update existing components (true|false)"
            echo "      -uni, --uninstall                 uninstall existing installation (true|false)"
            echo "      -je, --jwtenabled                 specifies whether JWT validation is enabled (true|false)"
            echo "      -jh, --jwtheader                  defines the HTTP header that will be used to send the JWT"
            echo "      -js, --jwtsecret                  defines the secret key to validate the JWT in the request"
            echo "      -ifb, --installfluentbit          install or update fluent-bit (true|false)"
            echo "      -du, --dashboardsusername         username for authorization in /dashboards/"
            echo "      -dp, --dashboardspassword         password for authorization in /dashboards/"
            echo "      -ls, --localscripts               use 'true' to run local scripts (true|false)"
            echo "      -skiphc, --skiphardwarecheck      use to skip hardware check (true|false)"
            echo "      -ms, --makeswap                   make swap file (true|false)"
            echo "      -?, -h, --help                    this help"
            echo
            exit 0
        ;;
    esac
    shift
done

UPDATE="${UPDATE:-false}"
LOCAL_SCRIPTS="${LOCAL_SCRIPTS:-false}"
SKIP_HARDWARE_CHECK="${SKIP_HARDWARE_CHECK:-false}"

case "${INSTALLATION_TYPE}" in
    community | developer | enterprise ) ;;
    * ) echo "Error: Invalid --installationtype '${INSTALLATION_TYPE}'. Valid values: community, developer, enterprise." >&2; exit 1 ;;
esac

validate_bool() {
    case "$2" in
        true | false ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false." >&2; exit 1 ;;
    esac
}

validate_bool --update "$UPDATE"
validate_bool --localscripts "$LOCAL_SCRIPTS"
validate_bool --skiphardwarecheck "$SKIP_HARDWARE_CHECK"
validate_bool --makeswap "$MAKESWAP"
validate_bool --installfluentbit "$INSTALL_FLUENT_BIT"
[ -n "$UNINSTALL" ] && validate_bool --uninstall "$UNINSTALL"
[ -n "$DS_JWT_ENABLED" ] && validate_bool --jwtenabled "$DS_JWT_ENABLED"

# Pause apt auto-updates to avoid dpkg lock contention.
APT_UNITS_TO_RESTORE=()
for _apt_unit in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do
    systemctl is-active --quiet "${_apt_unit}" && APT_UNITS_TO_RESTORE+=("${_apt_unit}")
done
systemctl stop apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
finish_debian_install() {
    [ -z "${DOCS_APT_PREFERENCES:-}" ] || rm -f -- "${DOCS_APT_PREFERENCES}"
    [ ${#APT_UNITS_TO_RESTORE[@]} -eq 0 ] || systemctl start "${APT_UNITS_TO_RESTORE[@]}" >/dev/null 2>&1 || true
}
trap finish_debian_install EXIT

if fuser /var/lib/dpkg/lock-frontend &>/dev/null; then
  echo "Waiting for /var/lib/dpkg/lock-frontend to be released (up to 60 seconds)..."
  # apt-get's DPkg::Lock::Timeout below handles slow lock release.
  timeout 60 bash -c 'while fuser /var/lib/dpkg/lock-frontend &>/dev/null; do sleep 1; done' || true
fi

# Suppress interactive apt/needrestart prompts.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
# Debian 13 hosts set up earlier read OpenResty through its bookworm dist and old SHA-1 key, which apt refuses from 2027-02-01; install-preq.sh adds the trixie dist back
if grep -qs '^VERSION_CODENAME=trixie$' /etc/os-release && grep -qs ' bookworm ' /etc/apt/sources.list.d/openresty.list; then
    rm -f /etc/apt/sources.list.d/openresty.list
fi
apt-get update -y --allow-releaseinfo-change -o DPkg::Lock::Timeout=60
# apt-get install also configures a package a failed installation left half-configured and stops on it again, so it runs only for missing tools and the uninstall still works
MISSING_TOOLS=()
for TOOL_PACKAGE in sudo curl dirmngr debian-archive-keyring; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "${TOOL_PACKAGE}" 2>/dev/null)" = installed ] || MISSING_TOOLS+=("${TOOL_PACKAGE}")
done
[ "${#MISSING_TOOLS[@]}" -eq 0 ] || apt-get install --no-upgrade -yq -o DPkg::Lock::Timeout=60 "${MISSING_TOOLS[@]}"

DOWNLOAD_URL_PREFIX="https://download.onlyoffice.com/${product}"
[ -n "$GIT_BRANCH" ] && DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/ONLYOFFICE/${legacy_product}-buildtools/${GIT_BRANCH}/install/OneClickInstall"

source_remote_script() {
    local SCRIPT_BODY

    SCRIPT_BODY=$(curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL_PREFIX}/$1") || { echo "Error: failed to download $1" >&2; return 1; }
    bash -n <<< "${SCRIPT_BODY}" || { echo "Error: downloaded $1 is not a valid script" >&2; return 1; }
    source <(printf '%s\n' "${SCRIPT_BODY}")
}

if [ "${UNINSTALL}" == "true" ]; then
    if [ "${LOCAL_SCRIPTS}" == "true" ]; then
        source common/swap.sh
        source install-Debian/uninstall.sh
    else
        source_remote_script common/swap.sh
        source_remote_script install-Debian/uninstall.sh
    fi
    exit 0
fi

# Check hardware, architecture and OS support before the host is modified.
if [ "${LOCAL_SCRIPTS}" == "true" ]; then
	source install-Debian/tools.sh
else
	source_remote_script install-Debian/tools.sh
fi

# Add ONLYOFFICE repo.
echo "deb [signed-by=/usr/share/keyrings/onlyoffice.gpg] https://download.onlyoffice.com/repo/debian squeeze main" | tee /etc/apt/sources.list.d/onlyoffice.list
curl -fsSL https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE | gpg --batch --yes --dearmor -o /usr/share/keyrings/onlyoffice.gpg

declare -x LANG="en_US.UTF-8"
declare -x LANGUAGE="en_US:en"
declare -x LC_ALL="en_US.UTF-8"

if [ "${LOCAL_SCRIPTS}" == "true" ]; then
	source common/check-ports.sh
	source common/swap.sh
	source common/preserve-docs.sh
else
	source_remote_script common/check-ports.sh
	source_remote_script common/swap.sh
	source_remote_script common/preserve-docs.sh
fi

prepare_docs_install
if [ "$UPDATE" != "true" ] || [ "${PRODUCT_INSTALLED}" = false ] || [ "${RESUME_DOCS_INSTALL}" = true ]; then
	get_required_ports
	prepare_docs_nginx
	check_ports
	# Product configuration may adjust the Docs binding after these checks.
	DOCS_RECONFIGURED=true
fi

if [ "${LOCAL_SCRIPTS}" == "true" ]; then
	source install-Debian/install-preq.sh
	source install-Debian/install-app.sh
else
	source_remote_script install-Debian/install-preq.sh
	source_remote_script install-Debian/install-app.sh
fi
