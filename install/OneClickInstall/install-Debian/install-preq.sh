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

cat<<EOF

#######################################
#  INSTALL PREREQUISITES
#######################################

EOF

run_remote_bash() {
	local URL="$1"
	shift
	local SCRIPT_TMP

	SCRIPT_TMP="$(mktemp)"
	curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 60 "${URL}" -o "${SCRIPT_TMP}" || { rm -f "${SCRIPT_TMP}"; return 1; }
	bash -n "${SCRIPT_TMP}" || { rm -f "${SCRIPT_TMP}"; return 1; }
	# RUN_REMOTE_TIMEOUT (seconds) stops a script stalled on a dead mirror, unset means no limit
	${RUN_REMOTE_TIMEOUT:+timeout -k 10 "${RUN_REMOTE_TIMEOUT}"} bash "${SCRIPT_TMP}" "$@"
	local EXIT_CODE=$?
	rm -f "${SCRIPT_TMP}"
	return "${EXIT_CODE}"
}

PRESERVE_DOCS=false
DOCS_APT_OPTIONS=()
if [ -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.bak" ] \
	|| [ -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.ssl.bak" ]; then
	PRESERVE_DOCS=true
	# Restrict this install only; leave holds on Docs dependencies unchanged.
	rm -f -- /etc/apt/preferences.d/00onlyoffice-docs-*.pref
	# Only what Docs runs on now is kept, so packages Apps installed itself (Node.js, MySQL, ffmpeg) are still upgraded
	if DOCS_RUNTIME_LIST=$(docs_runtime_packages) && [ -n "${DOCS_RUNTIME_LIST}" ]; then
		mapfile -t DOCS_RUNTIME_PACKAGES <<< "${DOCS_RUNTIME_LIST}"
	else
		echo "Warning: the packages Docs runs on could not be determined, so every installed Docs-related server and its dependencies are kept." >&2
		mapfile -t DOCS_RUNTIME_PACKAGES < <(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\n' \
			| awk '$1 == "installed" {print $2}' \
			| grep -E "^${package_sysname}-documentserver(-de|-ee)?(:|$)|^percona-server-(server|client|common)(:|$)|^(nginx|mysql|postgresql|redis|valkey|rabbitmq|erlang)(-|:|$)")
		if [ "${#DOCS_RUNTIME_PACKAGES[@]}" -eq 0 ]; then
			echo "Cannot preserve Docs dependencies: no matching installed packages found. Check the saved Docs state before retrying." >&2
			exit 1
		fi
		DOCS_RUNTIME_DEPENDENCIES=$(apt-cache depends --installed --recurse --no-recommends --no-suggests \
			--no-conflicts --no-breaks --no-replaces --no-enhances "${DOCS_RUNTIME_PACKAGES[@]}")
		mapfile -t DOCS_RUNTIME_PACKAGES < <(printf '%s\n' "${DOCS_RUNTIME_PACKAGES[@]}" "${DOCS_RUNTIME_DEPENDENCIES}" \
			| awk '/^[^[:space:]<]/ {print $1}' | sort -u)
	fi
	echo "Docs packages kept at their installed versions: ${DOCS_RUNTIME_PACKAGES[*]}"
	# apt-cache can include uninstalled alternatives; dpkg-query returns 1 for missing packages.
	DOCS_INSTALLED_PACKAGES=$(dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\t${Version}\n' "${DOCS_RUNTIME_PACKAGES[@]}") || [ "$?" -eq 1 ]
	# Remote repository setup scripts run apt too, so use a temporary native pin file.
	DOCS_APT_PREFERENCES=$(mktemp /etc/apt/preferences.d/00onlyoffice-docs-XXXXXX.pref)
	while IFS=$'\t' read -r PACKAGE_STATUS PACKAGE_NAME PACKAGE_VERSION; do
		[ "${PACKAGE_STATUS}" = installed ] || continue
		printf 'Package: %s\nPin: version %s\nPin-Priority: 1001\n\nPackage: %s\nPin: version *\nPin-Priority: -1\n\n' \
			"${PACKAGE_NAME}" "${PACKAGE_VERSION}" "${PACKAGE_NAME}" >> "${DOCS_APT_PREFERENCES}"
	done <<< "${DOCS_INSTALLED_PACKAGES}"
	[ ! -f /etc/apt/preferences ] || cat /etc/apt/preferences >> "${DOCS_APT_PREFERENCES}"
	DOCS_APT_OPTIONS=(-o "Dir::Etc::preferences=${DOCS_APT_PREFERENCES}" --no-remove)
fi
hold_package_version

if [ "$DIST" = "debian" ] && [ "$(apt-cache search ttf-mscorefonts-installer | wc -l)" -eq 0 ]; then
		echo "deb http://deb.debian.org/debian/ $DISTRIB_CODENAME main contrib" >> /etc/apt/sources.list
fi

# Earlier runs moved the SHA-1 cut-off of apt on Debian 13 to 2027-02-01 for the old OpenResty key; its trixie dist below has a newer key, so that copy of the policy goes unless the admin changed it
APT_SEQUOIA_CONFIG="/etc/crypto-policies/back-ends/apt-sequoia.config"
if [ -f "${APT_SEQUOIA_CONFIG}" ] && sed 's/2026-02-01/2027-02-01/' /usr/share/apt/default-sequoia.config 2>/dev/null | cmp -s - "${APT_SEQUOIA_CONFIG}"; then
    rm -f "${APT_SEQUOIA_CONFIG}"
fi

apt-get -y update

if [ -n "$PRODUCT_VERSION" ] && ! apt-cache madison "$package" | awk '{print $3}' | grep -Eq "^${PRODUCT_VERSION}([.-]|$)"; then
  echo "Requested ${product_name} version ${PRODUCT_VERSION} not found in repository."; exit 1
fi

dpkg -l | grep -q "debconf-utils" || apt-get "${DOCS_APT_OPTIONS[@]}" install -yq debconf-utils
command -v locale-gen &>/dev/null || apt-get "${DOCS_APT_OPTIONS[@]}" install -yq locales
locale-gen en_US.UTF-8

# Add OpenSearch repo.
curl -fsSL https://artifacts.opensearch.org/publickeys/opensearch-release.pgp | gpg --dearmor --batch --yes -o /usr/share/keyrings/opensearch-keyring
echo "deb [signed-by=/usr/share/keyrings/opensearch-keyring] https://artifacts.opensearch.org/releases/bundle/opensearch/3.x/apt stable main" > /etc/apt/sources.list.d/opensearch-3.x.list
OPENSEARCH_VERSION="3.5.0"
export OPENSEARCH_JAVA_HOME="${OPENSEARCH_JAVA_HOME:-/usr/share/opensearch/jdk}"
# Only the package scripts need it (the security plugin is removed afterwards); the fixed prefix satisfies the password policy
export OPENSEARCH_INITIAL_ADMIN_PASSWORD="Aa1!$(cat /dev/urandom | tr -dc A-Za-z0-9 | head -c 16)"

# Add OpenSearch Dashboards repo.
if [ "${INSTALL_FLUENT_BIT}" == "true" ]; then
	curl -fsSL https://artifacts.opensearch.org/publickeys/opensearch-release.pgp | gpg --dearmor --batch --yes -o /usr/share/keyrings/opensearch-keyring
	echo "deb [signed-by=/usr/share/keyrings/opensearch-keyring] https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/3.x/apt stable main" > /etc/apt/sources.list.d/opensearch-dashboards-3.x.list
	DASHBOARDS_VERSION="3.5.0"
fi

# Add Node.js repo, also when Docs is preserved: an installed older nodejs has to be upgraded to the version Apps requires.
NODE_VERSION="26"
NODESOURCE_DEADLINE=$((SECONDS + 300))
# Only an active one-line or deb822 entry counts, a commented-out line does not
NODESOURCE_REPO_PATTERN="^[[:space:]]*(deb|URIs:)[[:space:]].*deb\.nodesource\.com/node_${NODE_VERSION}\.x"
# NodeSource exits with 0 even when its apt step fails, so success is judged by the repository it writes
# A stalled apt mirror can hang the NodeSource script forever, so each attempt is time-limited to let the retry run
until grep -rEqs "$NODESOURCE_REPO_PATTERN" /etc/apt/sources.list.d/ \
	|| { RUN_REMOTE_TIMEOUT=180 run_remote_bash "https://deb.nodesource.com/setup_${NODE_VERSION}.x" && grep -rEqs "$NODESOURCE_REPO_PATTERN" /etc/apt/sources.list.d/; }; do
	[ "$SECONDS" -lt "$NODESOURCE_DEADLINE" ] || { echo "Failed to add the NodeSource Node.js ${NODE_VERSION} repository" >&2; exit 1; }
	echo "The NodeSource repository was not added, retrying..."
	sleep 15
done

# Add .NET repo.
if [ "$DIST" = "ubuntu" ]; then
    add-apt-repository -y ppa:dotnet/backports
elif [ "$DIST" = "debian" ]; then
	# The repository package is installed only with a valid debsigs signature of a Microsoft key pinned by fingerprint (the 2025 key and the older release key)
	MICROSOFT_KEY_FINGERPRINTS="AA86F75E427A19DD33346403EE4D7792F748182B BC528686B50D79E339D3721CEB3E94ADBE1229CF"
	MICROSOFT_REPO_TMP="$(mktemp -d)"
	command -v ar >/dev/null 2>&1 || apt-get "${DOCS_APT_OPTIONS[@]}" install -yq binutils
	for MICROSOFT_KEY in microsoft.asc microsoft-2025.asc; do
		curl -fsSL "https://packages.microsoft.com/keys/${MICROSOFT_KEY}" | gpg --batch --dearmor >> "${MICROSOFT_REPO_TMP}/microsoft.gpg"
	done
	[ "$(gpg --show-keys --with-colons "${MICROSOFT_REPO_TMP}/microsoft.gpg" | awk -F: '/^pub:/ {primary=1; next} /^fpr:/ && primary {print $10; primary=0}' | sort | xargs)" = "${MICROSOFT_KEY_FINGERPRINTS}" ] \
		|| { rm -rf "${MICROSOFT_REPO_TMP}"; echo "ERROR: unexpected Microsoft signing keys" >&2; exit 1; }
	curl -fsSL "https://packages.microsoft.com/config/${DIST}/${REV}/packages-microsoft-prod.deb" -o "${MICROSOFT_REPO_TMP}/packages-microsoft-prod.deb"
	# debsigs signs the archive members in their order, without the signature member itself
	( cd "${MICROSOFT_REPO_TMP}" && mkdir -m 700 gnupg && ar x packages-microsoft-prod.deb \
		&& ar t packages-microsoft-prod.deb | grep -v '^_gpg' | xargs cat \
		| GNUPGHOME="${MICROSOFT_REPO_TMP}/gnupg" gpg --batch --no-default-keyring --keyring "${MICROSOFT_REPO_TMP}/microsoft.gpg" --verify _gpgorigin - ) >/dev/null 2>&1 \
		|| { rm -rf "${MICROSOFT_REPO_TMP}"; echo "ERROR: packages-microsoft-prod.deb is not signed with a Microsoft key" >&2; exit 1; }
	echo -e "Package: *\nPin: origin \"packages.microsoft.com\"\nPin-Priority: 1002" | tee /etc/apt/preferences.d/99microsoft-prod.pref
	DEBIAN_FRONTEND=noninteractive dpkg --force-confnew -i "${MICROSOFT_REPO_TMP}/packages-microsoft-prod.deb"
	rm -rf "${MICROSOFT_REPO_TMP}"
fi

MYSQL_SERVER_HOST=${MYSQL_SERVER_HOST:-"localhost"}
MYSQL_SERVER_PORT=${MYSQL_SERVER_PORT:-"3306"}
MYSQL_SERVER_DB_NAME=${MYSQL_SERVER_DB_NAME:-"${package_sysname}"}
MYSQL_SERVER_USER=${MYSQL_SERVER_USER:-"root"}

MYSQL_PACKAGES=(mysql-server mysql-client)
# MySQL keeps the databases of a removed installation and does not apply a new root password to them, so their own root password is needed
mysql_data_kept() {
	[ -d /var/lib/mysql/mysql ] || return 1
	if [ -z "${MYSQL_SERVER_PASS}" ]; then
		echo "ERROR: /var/lib/mysql holds the databases of an earlier MySQL installation, a new root password would not apply to them." >&2
		echo "Pass their root password in the MYSQL_SERVER_PASS environment variable, or move /var/lib/mysql away and run the installer again." >&2
		exit 1
	fi
}
if [ "$DIST" = "debian" ] && [ "$ARCH" = "arm64" ]; then
	# Oracle's Debian repository has no arm64 packages.
	if package_installed percona-server-server; then
		MYSQL_PACKAGES=(percona-server-server percona-server-client)
		export PERCONA_TELEMETRY_DISABLE=1
	elif package_installed mysql-server || package_installed mysql-community-server; then
		MYSQL_PACKAGES=(mysql-server mysql-client)
	else
		if dpkg-query -W -f='${db:Status-Status}\n' 'mariadb-server*' 2>/dev/null | grep -qx installed; then
			echo "ERROR: MariaDB server packages are installed. Automatic replacement with Percona is not supported." >&2
			exit 1
		fi
		MYSQL_PACKAGES=(percona-server-server percona-server-client)
		export PERCONA_TELEMETRY_DISABLE=1
		# The repository package is pinned and verified by checksum; update the version and the sha256 of the file on repo.percona.com together
		PERCONA_REPO_PACKAGE="percona-release_1.0-34.generic_all.deb"
		PERCONA_REPO_SHA256="10a419065480e4cd4ad6d1036e742832203e79ff537461115361ec2f7ff62e36"
		PERCONA_REPO_TMP="$(mktemp -d)"
		curl -fsSL --retry 3 --retry-delay 2 "https://repo.percona.com/apt/${PERCONA_REPO_PACKAGE}" -o "${PERCONA_REPO_TMP}/${PERCONA_REPO_PACKAGE}"
		echo "${PERCONA_REPO_SHA256}  ${PERCONA_REPO_TMP}/${PERCONA_REPO_PACKAGE}" | sha256sum -c - >/dev/null \
			|| { rm -rf "${PERCONA_REPO_TMP}"; echo "ERROR: ${PERCONA_REPO_PACKAGE} does not match the pinned checksum" >&2; exit 1; }
		apt-get "${DOCS_APT_OPTIONS[@]}" install -yq gnupg2 lsb-release ca-certificates "${PERCONA_REPO_TMP}/${PERCONA_REPO_PACKAGE}"
		rm -rf "${PERCONA_REPO_TMP}"
		percona-release enable ps-84-lts release --scheme https

		mysql_data_kept || MYSQL_FIRST_TIME_INSTALL="true"
		MYSQL_SERVER_PASS=${MYSQL_SERVER_PASS:-"$(cat /dev/urandom | tr -dc A-Za-z0-9 | head -c 12)"}
		echo percona-server-server percona-server-server/root-pass password "${MYSQL_SERVER_PASS}" | debconf-set-selections
		echo percona-server-server percona-server-server/re-root-pass password "${MYSQL_SERVER_PASS}" | debconf-set-selections
	fi
else
	# The repository package is pinned and verified by checksum; update the version and the sha256 of the file on repo.mysql.com together
	MYSQL_REPO_VERSION="0.8.40-1"
	MYSQL_REPO_SHA256="41a796dd6ea681aef4675d3b0b27924873d4f9777e524facf7693eabdf232e93"
	MYSQL_PACKAGE_NAME="mysql-apt-config_${MYSQL_REPO_VERSION}_all.deb"
	download_mysql_repo_package() {
		curl -fsSLO "https://repo.mysql.com/${MYSQL_PACKAGE_NAME}"
		echo "${MYSQL_REPO_SHA256}  ${MYSQL_PACKAGE_NAME}" | sha256sum -c - >/dev/null || { rm -f "${MYSQL_PACKAGE_NAME}"; echo "ERROR: ${MYSQL_PACKAGE_NAME} does not match the pinned checksum" >&2; exit 1; }
	}

	if ! dpkg -l | grep -q "mysql-server"; then
		mysql_data_kept || MYSQL_FIRST_TIME_INSTALL="true"
		MYSQL_SERVER_PASS=${MYSQL_SERVER_PASS:-"$(cat /dev/urandom | tr -dc A-Za-z0-9 | head -c 12)"}

		# Set up MySQL 8.4 package (arm64 uses the distro package, the Oracle repo has no arm64 build).
		if [ "$ARCH" = "amd64" ]; then
			download_mysql_repo_package
			echo "mysql-apt-config mysql-apt-config/repo-codename  select  $DISTRIB_CODENAME" | debconf-set-selections
			echo "mysql-apt-config mysql-apt-config/repo-distro  select  $DIST" | debconf-set-selections
			echo "mysql-apt-config mysql-apt-config/select-server  select  mysql-8.4-lts" | debconf-set-selections
			DEBIAN_FRONTEND=noninteractive dpkg -i "${MYSQL_PACKAGE_NAME}"
			rm -f "${MYSQL_PACKAGE_NAME}"
		fi

		echo mysql-community-server mysql-community-server/root-pass password "${MYSQL_SERVER_PASS}" | debconf-set-selections
		echo mysql-community-server mysql-community-server/re-root-pass password "${MYSQL_SERVER_PASS}" | debconf-set-selections
		echo mysql-community-server mysql-server/default-auth-override select "Use Strong Password Encryption (RECOMMENDED)" | debconf-set-selections
		echo mysql-server mysql-server/root_password password "${MYSQL_SERVER_PASS}" | debconf-set-selections
		echo mysql-server mysql-server/root_password_again password "${MYSQL_SERVER_PASS}" | debconf-set-selections

	elif [ "${PRESERVE_DOCS}" = false ] && dpkg -l | grep -q "mysql-apt-config" && dpkg --compare-versions "$(apt-cache policy mysql-apt-config | awk 'NR==2{print $2}')" lt "${MYSQL_REPO_VERSION}"; then
		download_mysql_repo_package
		DEBIAN_FRONTEND=noninteractive dpkg -i "${MYSQL_PACKAGE_NAME}"
		rm -f "${MYSQL_PACKAGE_NAME}"
	fi
fi

# An existing redis.list is refreshed too, so a host that keeps Docs does not go on trusting the revoked key
if [ "$DIST" = "ubuntu" ] && { [ "${PRESERVE_DOCS}" = false ] || ! package_installed redis-server || [ -f /etc/apt/sources.list.d/redis.list ]; }; then
	# Redis replaced its signing key on 2026-12-16 and revoked the old one: check the new key before it replaces the keyring
	REDIS_KEY_TMP="$(mktemp)"
	curl -fsSL https://packages.redis.io/keys/deb | gpg --batch --yes --dearmor -o "${REDIS_KEY_TMP}"
	[ "$(gpg --show-keys --with-colons "${REDIS_KEY_TMP}" | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs)" = "7D18B3118601AE8E7164060C1DAFBC586C45B649" ] \
		|| { rm -f "${REDIS_KEY_TMP}"; echo "ERROR: unexpected Redis signing key" >&2; exit 1; }
	install -m 644 "${REDIS_KEY_TMP}" /usr/share/keyrings/redis.gpg
	rm -f "${REDIS_KEY_TMP}"
	echo "deb [signed-by=/usr/share/keyrings/redis.gpg] https://packages.redis.io/deb ${DISTRIB_CODENAME} main" | tee /etc/apt/sources.list.d/redis.list
	# The re-signed repository also changed its Origin, which a later plain apt-get update refuses; accept it for this repository only
	apt-get -o DPkg::Lock::Timeout=60 -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/redis.list -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 --allow-releaseinfo-change -y update
fi

# The trixie dist is signed with the newer OpenResty key, the other dists still with the old one
if [ "${DISTRIB_CODENAME}" = "trixie" ]; then
	OPENRESTY_KEY="pubkey2.gpg"; OPENRESTY_KEY_FINGERPRINT="4B35DCD2EA45C4E0783135BC8094BE9C9F4696A1"
else
	OPENRESTY_KEY="pubkey.gpg"; OPENRESTY_KEY_FINGERPRINT="E52218E7087897DC6DEA6D6D97DB7443D5EDEB74"
fi
OPENRESTY_KEY_TMP=$(mktemp)
curl -fsSL "https://openresty.org/package/${OPENRESTY_KEY}" | gpg --batch --yes --dearmor -o "${OPENRESTY_KEY_TMP}"
# The repository is trusted only through this key, so a key with any other fingerprint never reaches the keyring
[ "$(gpg --show-keys --with-colons "${OPENRESTY_KEY_TMP}" | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs)" = "${OPENRESTY_KEY_FINGERPRINT}" ] \
	|| { rm -f "${OPENRESTY_KEY_TMP}"; echo "ERROR: unexpected OpenResty signing key" >&2; exit 1; }
install -m 644 "${OPENRESTY_KEY_TMP}" /usr/share/keyrings/openresty.gpg
rm -f "${OPENRESTY_KEY_TMP}"
# Temporary OpenResty codename fallback for Ubuntu 26.04, which has no dist yet.
OPENRESTY_CODENAME="${DISTRIB_CODENAME/resolute/noble}"
OPENRESTY_REPO_PATH="${DIST}"; [ "$ARCH" = "arm64" ] && OPENRESTY_REPO_PATH="arm64/${DIST}"
echo "deb [signed-by=/usr/share/keyrings/openresty.gpg] https://openresty.org/package/${OPENRESTY_REPO_PATH} ${OPENRESTY_CODENAME} $([ "$DIST" = "ubuntu" ] && echo "main" || echo "openresty" )" | tee /etc/apt/sources.list.d/openresty.list

# Add Java repo.
curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public | gpg --batch --yes --dearmor -o /usr/share/keyrings/adoptium.gpg
echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] https://packages.adoptium.net/artifactory/deb $DISTRIB_CODENAME main" | tee /etc/apt/sources.list.d/adoptium.list
chmod 644 /usr/share/keyrings/adoptium.gpg
JAVA_VERSION="25"

# Set up msttcorefonts.
echo ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true | debconf-set-selections

# RabbitMQ gets the loopback-only settings of setup_rabbitmq (install/common/product-configuration, keep in sync) before its package starts it, so it never listens on all interfaces
if [ "${PRESERVE_DOCS}" != true ] && ! package_installed rabbitmq-server; then
	install -d /etc/rabbitmq /etc/systemd/system/epmd.socket.d
	touch /etc/rabbitmq/rabbitmq.conf /etc/rabbitmq/rabbitmq-env.conf
	sed -i '/^[[:space:]]*listeners\.tcp\([.][^=]*\)\?[[:space:]]*=/d; /^[[:space:]]*distribution\.listener\.interface[[:space:]]*=/d' /etc/rabbitmq/rabbitmq.conf
	printf '\nlisteners.tcp.1 = 127.0.0.1:%s\n' "${RABBITMQ_PORT:-5672}" >> /etc/rabbitmq/rabbitmq.conf
	printf '{host, {127,0,0,1}, ["%s"]}.\n{lookup, [file,native]}.\n' "$(hostname -s)" > /etc/rabbitmq/apps_erl_inetrc
	sed -i '/^[[:space:]]*\(export[[:space:]]\+\)\?ERL_\(EPMD_ADDRESS\|INETRC\)=/d; /inet_dist_use_interface/d' /etc/rabbitmq/rabbitmq-env.conf
	printf 'export ERL_EPMD_ADDRESS=127.0.0.1\nexport ERL_INETRC=/etc/rabbitmq/apps_erl_inetrc\nSERVER_ADDITIONAL_ERL_ARGS="${SERVER_ADDITIONAL_ERL_ARGS:-} -kernel inet_dist_use_interface {127,0,0,1}"\n' >> /etc/rabbitmq/rabbitmq-env.conf
	printf '[Socket]\nListenStream=\nListenStream=127.0.0.1:4369\n' > /etc/systemd/system/epmd.socket.d/apps.conf
	systemctl daemon-reload
	# An epmd socket left by an earlier Erlang has to reopen on loopback
	if systemctl is-active --quiet epmd.socket; then
		systemctl stop epmd.service epmd.socket >/dev/null 2>&1 || true
		systemctl start epmd.socket
	fi
fi

# Install packages.
apt-get -y update
# Preserve existing dependency configs when adopting Docs, including during upgrades.
DPKG_CONF_OPTION="--force-confnew"
if [ "${PRESERVE_DOCS}" = true ]; then
	DPKG_CONF_OPTION="--force-confold"
fi
apt-get "${DOCS_APT_OPTIONS[@]}" install -o DPkg::options::="${DPKG_CONF_OPTION}" -yq \
				expect \
				nano \
				nodejs \
				gcc \
				make \
				"${MYSQL_PACKAGES[@]}" \
				redis-server \
				rabbitmq-server \
				temurin-${JAVA_VERSION}-jre \
				ffmpeg 

if [ "$INSTALLATION_TYPE" != "community" ] && [ "${PRESERVE_DOCS}" = false ]; then
	apt-get install -yq postgresql
fi

# Temporary aspnetcore-runtime-11.0 fallback for Ubuntu 24.04.
DOTNET_VERSION="11.0"; DOTNET_PKG="aspnetcore-runtime-${DOTNET_VERSION}"
if ! apt-get "${DOCS_APT_OPTIONS[@]}" install -yq "${DOTNET_PKG}"; then
  run_remote_bash "https://dot.net/v1/dotnet-install.sh" --channel "${DOTNET_VERSION}" --runtime aspnetcore --install-dir /usr/share/dotnet
  ln -sf /usr/share/dotnet/dotnet /usr/bin/dotnet

  DOTNET_RUNTIME_VERSION=$(dotnet --list-runtimes | awk '$1 == "Microsoft.AspNetCore.App" {print $2}' | sort -V | tail -1)
  [ -n "${DOTNET_RUNTIME_VERSION}" ] || { echo "ASP.NET Core runtime installation failed" >&2; exit 1; }

  # A private directory, so no other local user can plant maintainer scripts into the package installed as root
  DOTNET_BUILD_DIR="$(mktemp -d)"; DOTNET_PKGDIR="${DOTNET_BUILD_DIR}/${DOTNET_PKG}"; mkdir -p "${DOTNET_PKGDIR}/DEBIAN"
  printf "Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: local\nDescription: Provides ASP.NET Core %s Runtime\n" \
	"${DOTNET_PKG}" "${DOTNET_RUNTIME_VERSION}" "$(dpkg --print-architecture)" "${DOTNET_VERSION}" > "${DOTNET_PKGDIR}/DEBIAN/control"

  dpkg-deb --build "${DOTNET_PKGDIR}" "${DOTNET_BUILD_DIR}/${DOTNET_PKG}.deb" && dpkg -i "${DOTNET_BUILD_DIR}/${DOTNET_PKG}.deb"
  rm -rf "${DOTNET_BUILD_DIR}"
fi

if ! dpkg -l | grep -q "opensearch"; then
	apt-get "${DOCS_APT_OPTIONS[@]}" install -yq opensearch=${OPENSEARCH_VERSION}
else
	ELASTIC_PLUGIN="/usr/share/opensearch/bin/opensearch-plugin"
	if dpkg --compare-versions "$(dpkg-query -W -f='${Version}\n' opensearch 2>/dev/null || true)" ne "$OPENSEARCH_VERSION"; then
		"${ELASTIC_PLUGIN}" list | grep -q ingest-attachment && "${ELASTIC_PLUGIN}" remove -s ingest-attachment
		systemctl restart opensearch || true
	fi
fi

# Set Java ${JAVA_VERSION} as the default version
JAVA_PATH=$(find /usr/lib/jvm/ -name "java" -path "*temurin-${JAVA_VERSION}*" | head -1)
update-alternatives --install /usr/bin/java java "$JAVA_PATH" 100 && update-alternatives --set java "$JAVA_PATH"

if [ "${INSTALL_FLUENT_BIT}" == "true" ]; then
	curl -fsSL https://packages.fluentbit.io/fluentbit.key | gpg --dearmor > /usr/share/keyrings/fluentbit-keyring.gpg
	echo "deb [signed-by=/usr/share/keyrings/fluentbit-keyring.gpg] https://packages.fluentbit.io/$DIST/$DISTRIB_CODENAME $DISTRIB_CODENAME main" | tee /etc/apt/sources.list.d/fluent-bit.list
	apt-get -y update
	apt-get "${DOCS_APT_OPTIONS[@]}" install -o DPkg::options::="--force-confnew" -yq opensearch-dashboards="${DASHBOARDS_VERSION}" fluent-bit
fi
