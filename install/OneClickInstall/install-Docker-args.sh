#!/usr/bin/env bash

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


PACKAGE_SYSNAME="onlyoffice"
PRODUCT="apps"
PRODUCT_NAME="${PACKAGE_SYSNAME^^} Apps"
HELP_TARGET="install-Docker.sh"
OFFLINE_IMAGE_LOAD="false"
INSTALLATION_TYPE="enterprise"

require_value() {
    [ -n "${2-}" ] || { echo "Error: Missing value for ${1%%=*}" >&2; exit 1; }
}

while [ "$1" != "" ]; do
    case "$1" in
        -h | '-?' | --help ) ;;
        # Only whether a value is present goes to the check, a secret value would show in the xtrace output
        -* ) require_value "$1" "${2:+set}" ;;
    esac

    case "$1" in
        -u       | --update              ) [ -n "$2" ] && UPDATE=$2                                                               && shift ;;
        -bk      | --backup              ) [ -n "$2" ] && BACKUP_BEFORE_UPDATE=$2                                                  && shift ;;
        -reg     | --registry            ) [ -n "$2" ] && REGISTRY_URL=$2                                                         && shift ;;
        -un      | --username            ) [ -n "$2" ] && USERNAME=$2                                                             && shift ;;
        -p       | --password            ) [ -n "$2" ] && PASSWORD=$2                                                             && shift ;;
        -ia      | --installapps         | -ids | --installdocspace ) [ -n "$2" ] && INSTALL_PRODUCT=$2                           && shift ;;
        -idocs   | --installdocs         ) [ -n "$2" ] && INSTALL_DOCUMENT_SERVER=$2                                              && shift ;;
        -imeet   | --installmeet         ) [ -n "$2" ] && INSTALL_MEET=$2                                                         && shift ;;
        -ichat   | --installchat         ) [ -n "$2" ] && INSTALL_CHAT=$2                                                         && shift ;;
        -meetp   | --meetport            ) [ -n "$2" ] && MEET_PORT=$2                                                            && shift ;;
        -meetip  | --meetpublicip        ) [ -n "$2" ] && MEET_PUBLIC_IP=$2                                                       && shift ;;
        -meetrec | --meetrecording       ) [ -n "$2" ] && MEET_RECORDING=$2                                                       && shift ;;
        -meettr  | --meettranscripts     ) [ -n "$2" ] && MEET_TRANSCRIPTS=$2                                                     && shift ;;
        -imysql  | --installmysql        ) [ -n "$2" ] && INSTALL_MYSQL_SERVER=$2                                                 && shift ;;
        -irbt    | --installrabbitmq     ) [ -n "$2" ] && INSTALL_RABBITMQ=$2 && INSTALL_RABBITMQ_SET="true"                      && shift ;;
        -irds    | --installredis        ) [ -n "$2" ] && INSTALL_REDIS=$2 && INSTALL_REDIS_SET="true"                           && shift ;;
        -ht      | --helptarget          ) [ -n "$2" ] && HELP_TARGET=$2                                                          && shift ;;
        -mysqld  | --mysqldatabase       ) [ -n "$2" ] && MYSQL_DATABASE=$2                                                       && shift ;;
        -mysqlrp | --mysqlrootpassword   ) [ -n "$2" ] && MYSQL_ROOT_PASSWORD=$2                                                  && shift ;;
        -mysqlu  | --mysqluser           ) [ -n "$2" ] && MYSQL_USER=$2                                                           && shift ;;
        -mysqlh  | --mysqlhost           ) [ -n "$2" ] && MYSQL_HOST=$2                                                           && shift ;;
        -mysqlport| --mysqlport          ) [ -n "$2" ] && MYSQL_PORT=$2                                                           && shift ;;
        -mysqlp  | --mysqlpassword       ) [ -n "$2" ] && MYSQL_PASSWORD=$2                                                       && shift ;;
        -espr    | --elasticprotocol     ) [ -n "$2" ] && ELK_SCHEME=$2                                                           && shift ;;
        -esh     | --elastichost         ) [ -n "$2" ] && ELK_HOST=$2                                                             && shift ;;
        -esp     | --elasticport         ) [ -n "$2" ] && ELK_PORT=$2                                                             && shift ;;
        -skiphc  | --skiphardwarecheck   ) [ -n "$2" ] && SKIP_HARDWARE_CHECK=$2                                                  && shift ;;
        -dm      | --deployment-mode     ) [ -n "$2" ] && DEPLOYMENT_MODE="${2,,}" && DEPLOYMENT_MODE_SET="true"                  && shift ;;
        -ep      | --externalport        ) [ -n "$2" ] && EXTERNAL_PORT=$2 && EXTERNAL_PORT_SET=true                              && shift ;;
        -eph     | --externalporthttps   ) [ -n "$2" ] && EXTERNAL_PORT_HTTPS=$2 && EXTERNAL_PORT_HTTPS_SET=true                  && shift ;;
        -ah      | --appshost            | -dsh | --docspacehost    ) [ -n "$2" ] && APP_URL_PORTAL=$2                            && shift ;;
        -mk      | --machinekey          ) [ -n "$2" ] && APP_CORE_MACHINEKEY=$2                                                  && shift ;;
        -env     | --environment         ) [ -n "$2" ] && ENV_EXTENSION=$2                                                        && shift ;;
        -s       | --status              ) [ -n "$2" ] && STATUS=$2                                                               && shift ;;
        -av      | --appsversion         | -dsv | --docspaceversion ) [ -n "$2" ] && DOCKER_TAG=$2                                && shift ;;
        -gb      | --gitbranch           ) [ -n "$2" ] && PARAMETERS="$PARAMETERS $1" && GIT_BRANCH=$2                            && shift ;;
        -docsi   | --docsimage           ) [ -n "$2" ] && DOCUMENT_SERVER_IMAGE_NAME=$2                                           && shift ;;
        -docsv   | --docsversion         ) [ -n "$2" ] && DOCUMENT_SERVER_VERSION=$2                                              && shift ;;
        -docsurl | --docsurl             ) [ -n "$2" ] && DOCUMENT_SERVER_URL_EXTERNAL=$2                                         && shift ;;
        -dbm     | --databasemigration   ) [ -n "$2" ] && DATABASE_MIGRATION=$2                                                   && shift ;;
        -jh      | --jwtheader           ) [ -n "$2" ] && DOCUMENT_SERVER_JWT_HEADER=$2                                           && shift ;;
        -js      | --jwtsecret           ) [ -n "$2" ] && DOCUMENT_SERVER_JWT_SECRET=$2                                           && shift ;;
        -it      | --installationtype | --installation_type ) [ -n "$2" ] && INSTALLATION_TYPE="${2,,}"                           && shift ;;
        -ms      | --makeswap            ) [ -n "$2" ] && MAKESWAP=$2                                                             && shift ;;
        -ies     | --installelastic      ) [ -n "$2" ] && INSTALL_ELASTICSEARCH=$2                                                && shift ;;
        -ifb     | --installfluentbit    ) [ -n "$2" ] && INSTALL_FLUENT_BIT=$2                                                   && shift ;;
        -rdsh    | --redishost           ) [ -n "$2" ] && REDIS_HOST=$2                                                           && shift ;;
        -rdsp    | --redisport           ) [ -n "$2" ] && REDIS_PORT=$2                                                           && shift ;;
        -rdsu    | --redisusername       ) [ -n "$2" ] && REDIS_USER_NAME=$2                                                      && shift ;;
        -rdspass | --redispassword       ) [ -n "$2" ] && REDIS_PASSWORD=$2                                                       && shift ;;
        -rbpr    | --rabbitmqprotocol    ) [ -n "$2" ] && RABBIT_PROTOCOL=$2                                                      && shift ;;
        -rbth    | --rabbitmqhost        ) [ -n "$2" ] && RABBIT_HOST=$2                                                          && shift ;;
        -rbtp    | --rabbitmqport        ) [ -n "$2" ] && RABBIT_PORT=$2                                                          && shift ;;
        -rbtu    | --rabbitmqusername    ) [ -n "$2" ] && RABBIT_USER_NAME=$2                                                     && shift ;;
        -rbtpass | --rabbitmqpassword    ) [ -n "$2" ] && RABBIT_PASSWORD=$2                                                      && shift ;;
        -rbtvh   | --rabbitmqvirtualhost ) [ -n "$2" ] && RABBIT_VIRTUAL_HOST=$2                                                  && shift ;;
        -led     | --letsencryptdomain | --certdomain ) [ -n "$2" ] && LETS_ENCRYPT_DOMAIN=$2                                     && shift ;;
        -lem     | --letsencryptmail     ) [ -n "$2" ] && LETS_ENCRYPT_MAIL=$2                                                    && shift ;;
        -du      | --dashboardsusername  ) [ -n "$2" ] && DASHBOARDS_USERNAME=$2                                                  && shift ;;
        -dp      | --dashboardspassword  ) [ -n "$2" ] && DASHBOARDS_PASSWORD=$2                                                  && shift ;;
        -noni    | --noninteractive      ) [ -n "$2" ] && NON_INTERACTIVE=$2                                                      && shift ;;
        -uni     | --uninstall           ) [ -n "$2" ] && UNINSTALL=$2 && { [ "$UNINSTALL" != "true" ] || OFFLINE_IMAGE_LOAD="true"; } && shift ;;
        -off     | --offline             ) [ -n "$2" ] && OFFLINE_INSTALLATION=$2                                                 && shift ;;
        -eh      | --extrahosts          ) [ -n "$2" ] && EXTRA_HOSTS=$2                                                          && shift ;;
        -ls      | --localscripts        ) [ -n "$2" ] && LOCAL_SCRIPTS=$2                                                        && shift ;;
        -vd      | --volumesdir          ) [ -n "$2" ] && VOLUMES_DIR="$2"                                                        && shift ;;
        -cf      | --certfile            ) [ -n "$2" ] && CERTIFICATE_PATH="$2"                                                   && shift ;;
        -ckf     | --certkeyfile         ) [ -n "$2" ] && CERTIFICATE_KEY_PATH="$2"                                               && shift ;;
        -co      | --configoverride      ) [ -n "$2" ] && CONFIG_OVERRIDE="$2"                                                    && shift ;;
        -h | '-?' | --help )
            help_opt() { printf "    %-22s %-14s %s\n" "$@"; }
            help_note() { printf "%42s%s\n" "" "$1"; }

            echo
            echo "DOCKER REGISTRY AUTH:"
            help_opt "--registry"            "<URL>"          "Docker registry URL (e.g., https://myregistry.com:5000)"
            help_opt "--username"            "<username>"     "Username for Docker registry login"
            help_opt "--password"            "<password>"     "Password for Docker registry"

            echo
            echo "INSTALL / UPGRADE MODE:"
            help_opt "--installationtype"    "<edition>"      "Edition to install: community, developer, enterprise (default: enterprise)"
            help_opt "--update"              "<true|false>"   "true to upgrade existing components"
            help_opt "--backup"              "<true|false>"   "true to also dump the bundled MySQL and Postgres databases before an update (the configuration is always saved)"
            help_opt "--uninstall"           "<true|false>"   "true to remove existing ${PRODUCT_NAME} (containers, volumes, configs)"
            help_opt "--noninteractive"      "<true|false>"   "true to auto-confirm prompts (default: false)"

            echo
            echo "GENERAL OPTIONS:"
            help_opt "--skiphardwarecheck"   "<true|false>"   "Skip hardware checks (RAM, disk, CPU; default: false)"
            help_opt "--offline"             "<true|false>"   "Offline mode: use local images only (requires pre-pulled images)"
            help_opt "--makeswap"            "<true|false>"   "Create swap file (default: true)"
            help_opt "--extrahosts"          "<DOMAIN:IP>"    "Specify extra hostname resolution"
            help_opt "--volumesdir"          "<path>"         "Host dir for Docker volumes (default: /var/lib/docker/volumes)"

            echo
            echo "${PRODUCT_NAME^^} OPTIONS:"
            help_opt "--deployment-mode"     "<mode>"         "Deployment topology (default: standalone)"
            help_note "  standalone     single all-in-one container"
            help_note "  stack          services grouped by runtime"
            help_note "  microservices  a container per group of services"
            help_note "Switch an existing install: --update true --deployment-mode <mode>"
            help_opt "--installapps"         "<true|false>"   "Install/update ${PRODUCT_NAME} (default: true)"
            help_opt "--appsversion"         "<version>"      "${PRODUCT_NAME} version tag (e.g., 4.0.0)"
            help_opt "--appshost"            "<hostname>"     "Hostname or IP for ${PRODUCT_NAME} (default: localhost)"
            help_opt "--externalport"        "<port>"         "External port for ${PRODUCT_NAME} HTTP (default: 80)"
            help_opt "--externalporthttps"   "<port>"         "External port for ${PRODUCT_NAME} HTTPS (default: 443)"
            help_opt "--machinekey"          "<key>"          "core.machinekey for encryption (default: random key)"

            echo
            echo "DOCUMENT SERVER OPTIONS:"
            help_opt "--installdocs"         "<true|false>"   "Install/update Document Server (default: true)"
            help_opt "--docsimage"           "<image_name>"   "Docker image for Document Server (e.g., onlyoffice/documentserver)"
            help_opt "--docsversion"         "<version>"      "Document Server version tag (e.g., 8.2.3.1)"
            help_opt "--docsurl"             "<URL>"          "URL for Document Server (e.g., http://docs.example.com:8083)"
            help_opt "--jwtheader"           "<header_name>"  "HTTP header for JWT tokens (e.g., AuthorizationJwt)"
            help_opt "--jwtsecret"           "<secret>"       "JWT secret key (default: random key)"

            echo
            echo "MEETINGS AND CHAT (the portal needs HTTPS for meetings):"
            help_opt "--installmeet"         "<true|false>"   "Install/update the portals' meetings under /meet/ (default: true in standalone, false in the other modes; an update keeps the choice)"
            help_opt "--meetport"            "<port>"         "UDP port of the meetings' media, open in the firewall (default: 10000)"
            help_opt "--meetpublicip"        "<ip[,ip]>"      "Public address(es) of the meetings' media behind NAT (default: found through STUN)"
            help_opt "--meetrecording"       "<true|false>"   "Record meetings on the server into their rooms; one at a time, about 2 CPUs and 2-4 GB (default: false, an update keeps it)"
            help_opt "--meettranscripts"     "<true|remote|false>" "Turn videos into text with own models: here (up to 2 CPUs and 4 GB) or on other machines (default: true, an update keeps it)"
            help_opt "--installchat"         "<true|false>"   "Install/update the portals' team chat under /chat/ (default: true in standalone, false in the other modes; an update keeps the choice)"

            echo
            echo "DEPENDENCY SERVICES:"
            echo "  RabbitMQ (not used in standalone mode):"
            help_opt "--installrabbitmq"     "<true|false>"   "true to deploy RabbitMQ container (default: true)"
            help_opt "--rabbitmqprotocol"    "<protocol>"     "Protocol for RabbitMQ (default: amqp)"
            help_opt "--rabbitmqhost"        "<host>"         "Host/IP of RabbitMQ (default: localhost)"
            help_opt "--rabbitmqport"        "<port>"         "RabbitMQ port (default: 5672)"
            help_opt "--rabbitmqusername"    "<username>"     "RabbitMQ username"
            help_opt "--rabbitmqpassword"    "<password>"     "RabbitMQ password"
            help_opt "--rabbitmqvirtualhost" "<vhost>"        "RabbitMQ virtual host (default \"/\")"
            echo
            echo "  Redis (not used in standalone mode):"
            help_opt "--installredis"        "<true|false>"   "true to deploy Redis container (default: true)"
            help_opt "--redishost"           "<host>"         "Host/IP of Redis (default: localhost)"
            help_opt "--redisport"           "<port>"         "Redis port (default: 6379)"
            help_opt "--redisusername"       "<username>"     "Redis username (if required)"
            help_opt "--redispassword"       "<password>"     "Redis password (if required)"
            echo
            echo "  MySQL:"
            help_opt "--installmysql"        "<true|false>"   "true to deploy MySQL container (default: true)"
            help_opt "--mysqlrootpassword"   "<password>"     "Root password for MySQL"
            help_opt "--mysqldatabase"       "<db_name>"      "Database name for ${PRODUCT_NAME} (e.g., ${PRODUCT})"
            help_opt "--mysqluser"           "<username>"     "DB user for ${PRODUCT_NAME}"
            help_opt "--mysqlpassword"       "<password>"     "Password for ${PRODUCT_NAME} DB user"
            help_opt "--mysqlhost"           "<host>"         "Host/IP of MySQL (default: localhost)"
            help_opt "--mysqlport"           "<port>"         "MySQL port (default: 3306)"
            echo
            echo "  OpenSearch:"
            help_opt "--installelastic"      "<true|false>"   "true to deploy OpenSearch container (default: true)"
            help_opt "--elasticprotocol"     "<http|https>"   "Protocol for OpenSearch (default: http)"
            help_opt "--elastichost"         "<host>"         "Host/IP of OpenSearch (default: localhost)"
            help_opt "--elasticport"         "<port>"         "OpenSearch port (default: 9200)"
            echo
            echo "  Fluent-Bit:"
            help_opt "--installfluentbit"    "<true|false>"   "true to deploy Fluent-Bit for log aggregation (default: true)"
            echo
            echo "  OpenSearch Dashboards:"
            help_opt "--dashboardsusername"  "<username>"     "Username for OpenSearch Dashboards UI"
            help_opt "--dashboardspassword"  "<password>"     "Password for Dashboards UI"

            echo
            echo "LET'S ENCRYPT:"
            help_opt "--letsencryptdomain"   "<domain>"       "Domain(s) for Let's Encrypt (example.com / *.example.com / s1.example.com,s2.example.com)"
            help_opt "--letsencryptmail"     "<email>"        "Admin email for Let's Encrypt (e.g., admin@example.com)"

            echo
            echo "SSL / HTTPS:"
            help_opt "--certdomain"          "<domain>"       "Domain for the certificate below (same setting as --letsencryptdomain)"
            help_opt "--certfile"            "<path>"         "Path to SSL cert (.pem, .pfx, .der, .cer, PKCS#7)"
            help_opt "--certkeyfile"         "<path>"         "Path to SSL key (used with --certfile)"

            echo
            echo "CONFIGURATION:"
            help_opt "--configoverride"      "<path>"         "Host file or directory mounted as appsettings.<edition>.json into the ${PRODUCT_NAME} containers"

            echo
            echo "DEPRECATED (still accepted, use the ${PRODUCT_NAME} options above instead):"
            echo "  --installdocspace, --docspaceversion, --docspacehost"
            exit 0
        ;;
        * ) echo "Unknown parameter ${1%%=*}" 1>&2; exit 1 ;;
    esac
    shift
done

case "${INSTALLATION_TYPE}" in
    community | developer | enterprise ) ;;
    * ) echo "Error: Invalid --installationtype '${INSTALLATION_TYPE}'. Valid values: community, developer, enterprise." >&2; exit 1 ;;
esac

DEPLOYMENT_MODE="${DEPLOYMENT_MODE:-standalone}"

case "${DEPLOYMENT_MODE}" in
    standalone | stack | microservices ) ;;
    * ) echo "Error: Invalid --deployment-mode '${DEPLOYMENT_MODE}'. Valid values: standalone, stack, microservices." >&2; exit 1 ;;
esac

# A saved installer of 4.0 takes this file and the compose files from the server, but starts microservices with notify.yml and healthchecks.yml,
# which are gone: it would migrate the database, fail to replace the containers and still report success. It has no load_part.
if ! declare -F load_part >/dev/null && [ "${UNINSTALL}" != "true" ] && [ "${INSTALL_PRODUCT}" != "false" ]; then
    TARGET_MODE="${DEPLOYMENT_MODE}"
    if [ "${DEPLOYMENT_MODE_SET}" != "true" ] && command -v docker >/dev/null 2>&1 && \
        [ -n "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-api$")" ] && \
        [ -z "$(docker ps -aq -f "name=^${PACKAGE_SYSNAME}-(${PRODUCT}|dotnet-services)$")" ]; then
        TARGET_MODE="microservices"
    fi
    if [ "${TARGET_MODE}" = "microservices" ]; then
        echo "Error: this copy of the installer is too old for the current version, nothing was changed. Download the new one and run it again: ${DOWNLOAD_URL_PREFIX}/apps-install.sh" >&2
        exit 1
    fi
fi

validate_bool() {
    [ -z "$2" ] && return 0
    case "$2" in
        true | false ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false." >&2; exit 1 ;;
    esac
}

validate_bool_or_pull() {
    [ -z "$2" ] && return 0
    case "$2" in
        true | false | pull ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false, pull." >&2; exit 1 ;;
    esac
}

validate_bool --update "$UPDATE"
validate_bool --backup "$BACKUP_BEFORE_UPDATE"
validate_bool --uninstall "$UNINSTALL"
validate_bool --noninteractive "$NON_INTERACTIVE"
validate_bool --skiphardwarecheck "$SKIP_HARDWARE_CHECK"
validate_bool --offline "$OFFLINE_INSTALLATION"
validate_bool --makeswap "$MAKESWAP"
validate_bool --localscripts "$LOCAL_SCRIPTS"
validate_bool --databasemigration "$DATABASE_MIGRATION"
validate_bool --meetrecording "$MEET_RECORDING"

validate_bool_or_pull --installdocspace "$INSTALL_PRODUCT"
validate_bool_or_pull --installdocs "$INSTALL_DOCUMENT_SERVER"
validate_bool_or_pull --installmysql "$INSTALL_MYSQL_SERVER"
validate_bool_or_pull --installrabbitmq "$INSTALL_RABBITMQ"
validate_bool_or_pull --installredis "$INSTALL_REDIS"
validate_bool_or_pull --installelastic "$INSTALL_ELASTICSEARCH"
validate_bool_or_pull --installfluentbit "$INSTALL_FLUENT_BIT"
validate_bool_or_pull --installmeet "$INSTALL_MEET"
validate_bool_or_pull --installchat "$INSTALL_CHAT"

case "$MEET_TRANSCRIPTS" in
    "" ) ;;
    true | false ) MEET_TRANSCRIBER_REMOTE="false" ;;
    remote ) MEET_TRANSCRIPTS="true" MEET_TRANSCRIBER_REMOTE="true" ;;
    * ) echo "Error: Invalid --meettranscripts '${MEET_TRANSCRIPTS}'. Valid values: true, remote, false." >&2; exit 1 ;;
esac

if [[ "$OSTYPE" == darwin* ]]; then
    { [ -z "${CERTIFICATE_PATH}${CERTIFICATE_KEY_PATH}${LETS_ENCRYPT_DOMAIN}${LETS_ENCRYPT_MAIL}" ] || [ -z "${DEPLOYMENT_MODE}" ] || [ "${DEPLOYMENT_MODE}" = "standalone" ]; } || { echo "Error: HTTPS options (--certfile, --certkeyfile, --letsencryptdomain, --letsencryptmail) are supported on macOS only in the standalone deployment mode." >&2; exit 1; }
fi

if [ -n "$VOLUMES_DIR" ]; then
    [[ "$VOLUMES_DIR" != /* ]] && VOLUMES_DIR="$(cd "$(dirname "$VOLUMES_DIR")" && pwd)/$(basename "$VOLUMES_DIR")"
    [ -d "$VOLUMES_DIR" ] || { echo "Error: Volumes directory not found: ${VOLUMES_DIR}" >&2; exit 1; }
    [[ "${VOLUMES_DIR%/}/" == "${BASE_DIR%/}/"* ]] && { echo "Warning: Please change the volumes directory, as $BASE_DIR will be removed during an update."; exit 1; }
fi

if [ -n "$CONFIG_OVERRIDE" ]; then
    CONFIG_OVERRIDE="$(realpath -m "$CONFIG_OVERRIDE")" || { echo "Error: failed to resolve --configoverride path." >&2; exit 1; }
    [[ "${CONFIG_OVERRIDE%/}/" == "${BASE_DIR%/}/"* ]] && { echo "Warning: Please change the config override path, as $BASE_DIR will be removed during an update."; exit 1; }
fi

if [ -n "$CERTIFICATE_PATH" ]; then
    [[ "$CERTIFICATE_PATH" != /* ]] && CERTIFICATE_PATH="$(cd "$(dirname "$CERTIFICATE_PATH")" && pwd)/$(basename "$CERTIFICATE_PATH")"
    [ -f "$CERTIFICATE_PATH" ] || { echo "Error: Certificate file not found: ${CERTIFICATE_PATH}" >&2; exit 1; }
fi

if [ -n "$CERTIFICATE_KEY_PATH" ]; then
    [[ "$CERTIFICATE_KEY_PATH" != /* ]] && CERTIFICATE_KEY_PATH="$(cd "$(dirname "$CERTIFICATE_KEY_PATH")" && pwd)/$(basename "$CERTIFICATE_KEY_PATH")"
    [ -f "$CERTIFICATE_KEY_PATH" ] || { echo "Error: Certificate key file not found: ${CERTIFICATE_KEY_PATH}" >&2; exit 1; }
fi
