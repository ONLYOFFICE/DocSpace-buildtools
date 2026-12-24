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
RES_APP_INSTALLED="is already installed"
RES_CHECK_PORTS="Please make sure that the ports are free."
RES_INSTALL_SUCCESS="Thank you for installing ${product_name}."
RES_QUESTIONS="In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"

# These three are not taken from the environment
INSTALLATION_TYPE="enterprise"
MAKESWAP="true"
INSTALL_FLUENT_BIT="true"

while [ "$1" != "" ]; do
    case $1 in
        -h | '-?' | --help ) ;;
        # Only whether a value is present goes to the check, a secret value would show in the xtrace output
        -* ) [ -n "${2:+set}" ] || { echo "Error: Missing value for ${1%%=*}" >&2; exit 1; } ;;
    esac

    case $1 in
        -it | --installationtype | --installation_type ) INSTALLATION_TYPE=${2,,}; shift ;;
        -u | --update ) UPDATE=$2; shift ;;
        -uni | --uninstall ) UNINSTALL=$2; shift ;;
        -je | --jwtenabled ) DS_JWT_ENABLED=$2; shift ;;
        -jh | --jwtheader ) DS_JWT_HEADER=$2; shift ;;
        -js | --jwtsecret ) DS_JWT_SECRET=$2; shift ;;
        -ifb | --installfluentbit ) INSTALL_FLUENT_BIT=$2; shift ;;
        -du | --dashboardsusername ) export DASHBOARDS_USERNAME=$2; shift ;;
        -dp | --dashboardspassword ) export DASHBOARDS_PASSWORD=$2; shift ;;
        -av | --appsversion | -dsv | --docspaceversion ) PRODUCT_VERSION=$2; shift ;;
        -gb | --gitbranch ) GIT_BRANCH=$2; shift ;;
        -ls | --localscripts ) LOCAL_SCRIPTS=$2; shift ;;
        -skiphc | --skiphardwarecheck ) SKIP_HARDWARE_CHECK=$2; shift ;;
        -ms | --makeswap ) MAKESWAP=$2; shift ;;
        -ht | --helptarget ) HELP_TARGET=$2; shift ;;
        -h | '-?' | --help )
            echo "  Usage ${HELP_TARGET:-$0} [PARAMETER] [[PARAMETER], ...]"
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
        # Secrets of the Docker version: the value is skipped even when it looks like a parameter, or the warning about it would print it
        -p | --password | -mk | --machinekey | -mysqlrp | --mysqlrootpassword | -mysqlp | --mysqlpassword | -rdspass | --redispassword | -rbtpass | --rabbitmqpassword )
            echo "Warning: $1 is a parameter of the Docker version, it is ignored" >&2; shift ;;
        # An unknown parameter becomes an error in the next release
        -*=* ) echo "Warning: unknown parameter ${1%%=*} is ignored" >&2 ;;
        # Its value is skipped too, or a secret that starts with - would be printed as one more parameter. The name of the next parameter is not a value
        -* ) echo "Warning: unknown parameter $1 is ignored" >&2; case $2 in [!-]* | *[!a-z_?-]* ) shift ;; esac ;;
    esac
    shift
done

UPDATE="${UPDATE:-false}"
LOCAL_SCRIPTS="${LOCAL_SCRIPTS:-false}"
SKIP_HARDWARE_CHECK="${SKIP_HARDWARE_CHECK:-false}"

DOWNLOAD_URL_PREFIX="https://download.onlyoffice.com/${product}"
[ -n "${GIT_BRANCH}" ] && DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/ONLYOFFICE/${legacy_product}-buildtools/${GIT_BRANCH}/install/OneClickInstall"

# Sources a part of the installer. Exits itself on errors: a call inside || or an if condition would switch off set -e for the whole part
load_part() {
    local PART_BODY

    if [ "${LOCAL_SCRIPTS}" = "true" ]; then
        source "$1"
        return 0
    fi
    PART_BODY=$(curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL_PREFIX}/$1") || { echo "Error: failed to download $1" >&2; exit 1; }
    [ -n "${PART_BODY}" ] || { echo "Error: downloaded $1 is empty" >&2; exit 1; }
    bash -n <<< "${PART_BODY}" || { echo "Error: downloaded $1 is not a valid script" >&2; exit 1; }
    source <(printf '%s\n' "${PART_BODY}")
}

# Suppress interactive apt/needrestart prompts.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

# Debian 13 hosts set up earlier read OpenResty through its bookworm dist and old SHA-1 key, which apt refuses from 2027-02-01; install-preq.sh adds the trixie dist back
if grep -qs '^VERSION_CODENAME=trixie$' /etc/os-release && grep -qs ' bookworm ' /etc/apt/sources.list.d/openresty.list; then
    rm -f /etc/apt/sources.list.d/openresty.list
fi

# The parts of the installer and the repository keys are downloaded with curl
if ! command -v curl >/dev/null 2>&1; then
    # The timeout does not cover the lock of the package lists, which apt-daily can hold on a new host
    until apt-get -y update --allow-releaseinfo-change; do
        [ "${SECONDS}" -lt 60 ] || { echo "Error: the package lists could not be updated" >&2; exit 1; }
        sleep 5
    done
    apt-get -o DPkg::Lock::Timeout=60 install -yq curl
fi

load_part common/lib.sh
load_part common/deb.sh

validate_choice --installationtype "${INSTALLATION_TYPE}" community developer enterprise
validate_bool --update "${UPDATE}"
validate_bool --uninstall "${UNINSTALL:-false}"
validate_bool --localscripts "${LOCAL_SCRIPTS}"
validate_bool --skiphardwarecheck "${SKIP_HARDWARE_CHECK}"
validate_bool --makeswap "${MAKESWAP}"
validate_bool --installfluentbit "${INSTALL_FLUENT_BIT}"
validate_bool --jwtenabled "${DS_JWT_ENABLED:-true}"

# When Apps is added to a host with Docs, finish_docs_install of preserve-docs.sh takes over the EXIT trap and calls this function
finish_debian_install() {
    [ -z "${DOCS_APT_PREFERENCES:-}" ] || rm -f -- "${DOCS_APT_PREFERENCES}"
    resume_apt_timers
}
trap finish_debian_install EXIT

if [ "${UNINSTALL}" = "true" ]; then
    pause_apt_timers
    load_part common/swap.sh
    load_part install-Debian/uninstall.sh
    exit 0
fi

# Check hardware, architecture and OS support before the host is modified.
load_part install-Debian/tools.sh

pause_apt_timers
wait_for_dpkg_lock

apt_get -y update --allow-releaseinfo-change
# apt-get install also configures a package a failed installation left half-configured and stops on it again, so it runs only for missing tools
MISSING_TOOLS=()
for TOOL_PACKAGE in sudo dirmngr debian-archive-keyring; do
    package_installed "${TOOL_PACKAGE}" || MISSING_TOOLS+=("${TOOL_PACKAGE}")
done
[ "${#MISSING_TOOLS[@]}" -eq 0 ] || apt_get install --no-upgrade -yq "${MISSING_TOOLS[@]}"

# Add ONLYOFFICE repo.
echo "deb [signed-by=/usr/share/keyrings/onlyoffice.gpg] https://download.onlyoffice.com/repo/debian squeeze main" | tee /etc/apt/sources.list.d/onlyoffice.list
install_repo_key https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE /usr/share/keyrings/onlyoffice.gpg

export LANG="en_US.UTF-8" LANGUAGE="en_US:en" LC_ALL="en_US.UTF-8"

load_part common/check-ports.sh
load_part common/swap.sh
load_part common/docs-db.sh
load_part common/preserve-docs.sh

prepare_docs_install
if [ "${UPDATE}" != "true" ] || [ "${PRODUCT_INSTALLED}" = "false" ] || [ "${RESUME_DOCS_INSTALL}" = "true" ]; then
    get_required_ports
    prepare_docs_nginx
    check_ports
    # Product configuration may adjust the Docs binding after these checks.
    DOCS_RECONFIGURED=true
fi

load_part install-Debian/install-preq.sh
load_part install-Debian/install-app.sh
