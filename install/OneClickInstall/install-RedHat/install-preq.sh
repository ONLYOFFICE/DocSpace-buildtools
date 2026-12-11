#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2026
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

# Imports an rpm signing key only when the key file holds just the pinned primary key
import_pinned_rpm_key() {
	local KEY_URL="$1" KEY_FINGERPRINT="$2" KEY_FILE EXIT_CODE=0
	command -v gpg >/dev/null 2>&1 || ${package_manager} -y install gnupg2
	KEY_FILE="$(mktemp)"
	if ! { [ -n "${KEY_FINGERPRINT}" ] && curl -fsSL "${KEY_URL}" -o "${KEY_FILE}" \
		&& [ "$(gpg --show-keys --with-colons "${KEY_FILE}" 2>/dev/null | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | xargs)" = "${KEY_FINGERPRINT}" ] \
		&& rpm --import "${KEY_FILE}"; }; then
		echo "ERROR: the signing key ${KEY_URL} could not be downloaded or is not the expected one" >&2
		EXIT_CODE=1
	fi
	rm -f "${KEY_FILE}"
	return "${EXIT_CODE}"
}

# Runs the given install command on a package downloaded from a URL, only when the package carries a valid signature of an imported key
install_signed_rpm() {
	local PACKAGE_URL="$1" PACKAGE_DIR PACKAGE_FILE EXIT_CODE=0
	shift
	PACKAGE_DIR="$(mktemp -d)"
	PACKAGE_FILE="${PACKAGE_DIR}/${PACKAGE_URL##*/}"
	if curl -fsSL "${PACKAGE_URL}" -o "${PACKAGE_FILE}" && rpmkeys -D "_pkgverify_level all" --checksig "${PACKAGE_FILE}" >/dev/null; then
		"$@" "${PACKAGE_FILE}" || EXIT_CODE=$?
	else
		echo "ERROR: ${PACKAGE_URL} could not be downloaded or is not signed with a trusted key" >&2
		EXIT_CODE=1
	fi
	rm -rf "${PACKAGE_DIR}"
	return "${EXIT_CODE}"
}

PRESERVE_DOCS=false
DOCS_RPM_OPTIONS=()
APPS_ERASING_OPTIONS=(--allowerasing)
if [ -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.apps.bak" ] \
	|| [ -f "/etc/${package_sysname}/documentserver/nginx/ds.conf.ssl.bak" ]; then
	PRESERVE_DOCS=true
	APPS_ERASING_OPTIONS=()
	# Only what Docs runs on now is excluded, so packages Apps installed itself (Node.js, MySQL, ffmpeg) are still upgraded
	if DOCS_RUNTIME_LIST=$(docs_runtime_packages) && [ -n "${DOCS_RUNTIME_LIST}" ]; then
		mapfile -t DOCS_RUNTIME_PACKAGES <<< "${DOCS_RUNTIME_LIST}"
	else
		echo "Warning: the packages Docs runs on could not be determined, so every installed Docs-related server and its dependencies are kept." >&2
		mapfile -t DOCS_RUNTIME_PACKAGES < <(rpm -qa --qf '%{NAME}\n' \
			| grep -E "^${package_sysname}-documentserver(-de|-ee)?$|^(nginx|mysql|postgresql|redis|valkey|rabbitmq|erlang)(-|$)")
		if [ "${#DOCS_RUNTIME_PACKAGES[@]}" -eq 0 ]; then
			echo "Cannot preserve Docs dependencies: no matching installed packages found. Check the saved Docs state before retrying." >&2
			exit 1
		fi
		# DNF 4 and 5 use different options for resolving installed dependencies.
		if dnf repoquery --help | grep -q -- --providers-of; then
			DOCS_RUNTIME_DEPENDENCIES=$(dnf -q --disablerepo='*' repoquery --installed \
				--providers-of=requires --recursive --qf '%{name}' "${DOCS_RUNTIME_PACKAGES[@]}")
		else
			DOCS_RUNTIME_DEPENDENCIES=$(dnf -q --disablerepo='*' repoquery --installed \
				--requires --resolve --recursive --qf '%{name}' "${DOCS_RUNTIME_PACKAGES[@]}")
		fi
		mapfile -t DOCS_RUNTIME_PACKAGES < <(printf '%s\n' "${DOCS_RUNTIME_PACKAGES[@]}" "${DOCS_RUNTIME_DEPENDENCIES}" | awk 'NF' | sort -u)
	fi
	echo "Docs packages kept at their installed versions: ${DOCS_RUNTIME_PACKAGES[*]}"
	for PACKAGE_NAME in "${DOCS_RUNTIME_PACKAGES[@]}"; do
		DOCS_RPM_OPTIONS+=("--exclude=${PACKAGE_NAME}")
	done
	rpm -q redis >/dev/null 2>&1 && REDIS_PACKAGE=redis || true
	rpm -q valkey >/dev/null 2>&1 && REDIS_PACKAGE=valkey || true
fi

# Clean yum cache.
${package_manager} clean all

if [ "${PRESERVE_DOCS}" = false ] || ! rpm -q yum-utils >/dev/null 2>&1; then
	${package_manager} "${DOCS_RPM_OPTIONS[@]}" -y install yum-utils
fi

if [ -n "$PRODUCT_VERSION" ] && ! ${package_manager} --showduplicates list "$package" | awk '{print $2}' | grep -Eq "^${PRODUCT_VERSION}([.-]|$)"; then
  echo "Requested ${product_name} version ${PRODUCT_VERSION} not found in repository."; exit 1
fi

if rpm -qa | grep 'mariadb.*config' | grep -v 'connector' >/dev/null 2>&1; then
   echo "$RES_MARIADB" && exit 1
fi

# Add EPEL repo.
EPEL_URL="https://dl.fedoraproject.org/pub/epel/"
# Fingerprints of the EPEL signing keys by major release, from ${EPEL_URL}RPM-GPG-KEY-EPEL-<release>
declare -A EPEL_KEY_FINGERPRINTS=([8]="94E279EB8D8F25B21810ADF121EA45AB2F86D6A1" [9]="FF8AD1344597106ECE813B918A3872BF3228467C" [10]="7D8D15CBFC4E62688591FB2633D98517E37ED158")
if [ "$DIST" != "fedora" ] && ! rpm -q epel-release >/dev/null 2>&1; then
	{ import_pinned_rpm_key "${EPEL_URL}RPM-GPG-KEY-EPEL-${REV}" "${EPEL_KEY_FINGERPRINTS[$REV]}" \
		&& install_signed_rpm "${EPEL_URL}epel-release-latest-${REV}.noarch.rpm" rpm -ivh; } || true
fi
# crypto-policies with the rpm-sequoia back-end (EL 9.7+) trusts SHA-1 package signatures in every policy, so only an older EL9 still weakens the host-wide policy
if [ "$REV" = "9" ] && ! grep -qs '^sha1.collision_resistance = "always"' /etc/crypto-policies/back-ends/rpm-sequoia.config; then
	update-crypto-policies --set DEFAULT:SHA1
fi
[ "$DIST" = "centos" ] && TESTING_REPO="--enablerepo=$( [ "$REV" -ge "9" ] && echo "crb" || echo "powertools" )"
if [ "$DIST" = "redhat" ] && [ "$REV" -ge 9 ]; then 
	LADSPA_PACKAGE_VERSION=$(curl -fsSL "${EPEL_URL}/10/Everything/${ARCH}/Packages/l/" | grep -oP 'ladspa-[0-9].*?\.rpm' | sort -V | tail -n 1)
	[ -n "${LADSPA_PACKAGE_VERSION}" ] || { echo "ERROR: ladspa package not found for ${ARCH}" >&2; exit 1; }
	if [ "${PRESERVE_DOCS}" = false ] || ! rpm -q ladspa >/dev/null 2>&1; then
		import_pinned_rpm_key "${EPEL_URL}RPM-GPG-KEY-EPEL-10" "${EPEL_KEY_FINGERPRINTS[10]}" || exit 1
		install_signed_rpm "${EPEL_URL}10/Everything/${ARCH}/Packages/l/${LADSPA_PACKAGE_VERSION}" ${package_manager} "${DOCS_RPM_OPTIONS[@]}" install -y || exit 1
	fi
fi

# Add RabbitMQ and Erlang repos.
if [ "$DIST" != "fedora" ] && { [ "${PRESERVE_DOCS}" = false ] || ! rpm -q rabbitmq-server >/dev/null 2>&1; }; then
	os=${RABBIT_DIST_NAME} dist="${RABBIT_DIST_VER}" run_remote_bash "https://packagecloud.io/install/repositories/rabbitmq/rabbitmq-server/script.rpm.sh"
	enable_rabbitmq_feature_flags
	if [ "$ARCH" = "aarch64" ]; then
		ERLANG_MAJOR=$(dnf repoquery -q --disablerepo='*' --enablerepo='rabbitmq_rabbitmq-server' --requires --latest-limit=1 rabbitmq-server | awk '/^erlang >= / {split($3,v,"."); print v[1]; exit}')
		# An empty major would let the URL pattern below match any Erlang release
		[ -n "${ERLANG_MAJOR}" ] || { echo "ERROR: the Erlang version required by rabbitmq-server could not be determined" >&2; exit 1; }
		# The release list is several MB: keep it in a file so that an xtrace log does not print it
		ERLANG_RELEASES_FILE=$(mktemp) || { echo "ERROR: a temporary file for the Erlang release list could not be created" >&2; exit 1; }
		curl -fsSL --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 "https://api.github.com/repos/rabbitmq/erlang-rpm/releases?per_page=100" -o "${ERLANG_RELEASES_FILE}" || { rm -f "${ERLANG_RELEASES_FILE}"; echo "ERROR: the Erlang release list could not be downloaded from the GitHub API" >&2; exit 1; }
		ERLANG_RPM_URL=$(grep -oP "https://github.com/rabbitmq/erlang-rpm/releases/download/v${ERLANG_MAJOR}\.[^\"]*/erlang-${ERLANG_MAJOR}\.[0-9.]+-1\.el${REV}\.${ARCH}\.rpm" "${ERLANG_RELEASES_FILE}" | head -n 1)
		rm -f "${ERLANG_RELEASES_FILE}"
		[ -n "${ERLANG_RPM_URL}" ] || { echo "ERROR: erlang package not found for ${ARCH}" >&2; exit 1; }
		${package_manager} "${DOCS_RPM_OPTIONS[@]}" -y install "${ERLANG_RPM_URL}"
	else
		os="${ERLANG_DIST_NAME}" dist="${ERLANG_DIST_VER}" run_remote_bash "https://packagecloud.io/install/repositories/rabbitmq/erlang/script.rpm.sh"
	fi
fi

# Add Node.js repo, also when Docs is preserved: an installed older nodejs has to be upgraded to the version Apps requires.
NODE_VERSION="24"
run_remote_bash "https://rpm.nodesource.com/setup_${NODE_VERSION}.x"

# Distro modularity exists only on EL8/EL9; on EL10 and Fedora there are no modules.
PRESERVE_DOCS_MYSQL=false
if [ "${PRESERVE_DOCS}" = true ] && { rpm -q mysql-server >/dev/null 2>&1 || rpm -q mysql-community-server >/dev/null 2>&1; }; then
	PRESERVE_DOCS_MYSQL=true
fi
{ [ "$DIST" = "fedora" ] || [ "$REV" -ge 10 ]; } && WEAK_OPT="--setopt=install_weak_deps=False"
if [ "${PRESERVE_DOCS_MYSQL}" = false ]; then
	if [ "$DIST" != "fedora" ] && [ "$REV" -lt 10 ]; then
		dnf "${DOCS_RPM_OPTIONS[@]}" remove -y @mysql; dnf module -y reset mysql; dnf module -y disable mysql
	fi

	# Add MySQL repo.
	MYSQL_LTS_MAJOR="8.4"
	MYSQL_LTS_REPO="mysql-${MYSQL_LTS_MAJOR}-lts-community"
	MYSQL_REPO_VERSION="$(curl -fsSL https://repo.mysql.com | grep -oP "mysql84-community-release-${MYSQL_DISTR_NAME}${MYSQL_REPO_REV}-\K.*" | grep -o '^[^.]*' | sort -n | tail -n1)"
	MYSQL_REPO_PACKAGE="mysql84-community-release-${MYSQL_DISTR_NAME}${MYSQL_REPO_REV}-${MYSQL_REPO_VERSION}.noarch.rpm"
	# The release package is installed only with a valid signature of the MySQL key, which is pinned by its checksum
	# RPM-GPG-KEY-mysql-2025 is the 2023 key (BCA43417C3B485DD128EC6D4B7B3B788A8D3785C) with its expiry moved to 2027-10-23; the -2023 file expired in 2025 and Sequoia-based rpm (EL10, Fedora) rejects it
	MYSQL_KEY_SHA256="a4bcd9f16a53cc763f87b9955dbcdced33c7aa90296b157eb6ceef0f156f4327"
	MYSQL_REPO_TMP=$(mktemp -d)
	curl -fsSL -o "${MYSQL_REPO_TMP}/RPM-GPG-KEY-mysql-2025" https://repo.mysql.com/RPM-GPG-KEY-mysql-2025 \
		&& echo "${MYSQL_KEY_SHA256}  ${MYSQL_REPO_TMP}/RPM-GPG-KEY-mysql-2025" | sha256sum -c - >/dev/null \
		&& rpm --import "${MYSQL_REPO_TMP}/RPM-GPG-KEY-mysql-2025" \
		|| { rm -rf "${MYSQL_REPO_TMP}"; echo "ERROR: the MySQL signing key could not be downloaded or does not match its checksum" >&2; exit 1; }
	if curl -fsSL -o "${MYSQL_REPO_TMP}/${MYSQL_REPO_PACKAGE}" "https://repo.mysql.com/${MYSQL_REPO_PACKAGE}"; then
		rpmkeys -D "_pkgverify_level all" --checksig "${MYSQL_REPO_TMP}/${MYSQL_REPO_PACKAGE}" >/dev/null \
			|| { rm -rf "${MYSQL_REPO_TMP}"; echo "ERROR: ${MYSQL_REPO_PACKAGE} is not signed with the MySQL key" >&2; exit 1; }
		yum "${DOCS_RPM_OPTIONS[@]}" install -y "${MYSQL_REPO_TMP}/${MYSQL_REPO_PACKAGE}" || true
	else
		# Not fatal: an already installed release package still provides the repository checked below
		echo "WARNING: ${MYSQL_REPO_PACKAGE} could not be downloaded from repo.mysql.com" >&2
	fi
	rm -rf "${MYSQL_REPO_TMP}"
	yum-config-manager --disable 'mysql*' >/dev/null 2>&1 || true
	yum-config-manager --enable "${MYSQL_LTS_REPO}" >/dev/null 2>&1 || { echo "ERROR: failed to enable ${MYSQL_LTS_REPO} repo" >&2; exit 1; }
	[ "$DIST" = "fedora" ] && sed -i "s/\$releasever/${MYSQL_REPO_REV}/g" /etc/yum.repos.d/mysql-community*.repo
	MYSQL_CANDIDATE="$(dnf repoquery -q --available --repo="${MYSQL_LTS_REPO}" --queryformat='%{version}\n' mysql-community-server 2>/dev/null | grep -E '^[0-9]' | sort -V | tail -n1)"
	[[ -n "${MYSQL_CANDIDATE}" && "${MYSQL_CANDIDATE}" == ${MYSQL_LTS_MAJOR}.* ]] || { echo "ERROR: mysql-community-server ${MYSQL_LTS_MAJOR}.x not available for ${DIST}${REV}, found: '${MYSQL_CANDIDATE}'" >&2; exit 1; }
	# Databases kept from a removed MySQL ignore a new root password, so install-app.sh connects to them like to an installed MySQL
	rpm -q mysql-community-server >/dev/null 2>&1 || [ -d /var/lib/mysql/mysql ] || MYSQL_FIRST_TIME_INSTALL="true"
fi

# Add OpenSearch repo.
curl -fsSL https://artifacts.opensearch.org/releases/bundle/opensearch/3.x/opensearch-3.x.repo -o /etc/yum.repos.d/opensearch-3.x.repo
OPENSEARCH_VERSION="3.5.0"
export OPENSEARCH_JAVA_HOME="${OPENSEARCH_JAVA_HOME:-/usr/share/opensearch/jdk}"
# Only the package scripts need it (the security plugin is removed afterwards); the fixed prefix satisfies the password policy
export OPENSEARCH_INITIAL_ADMIN_PASSWORD="Aa1!$(cat /dev/urandom | tr -dc A-Za-z0-9 | head -c 16)"

# Add OpenSearch Dashboards repo.
if [ ${INSTALL_FLUENT_BIT} == "true" ]; then
	curl -fsSL https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/3.x/opensearch-dashboards-3.x.repo -o /etc/yum.repos.d/opensearch-dashboards-3.x.repo
	DASHBOARDS_VERSION="3.5.0"
fi

# Add nginx repo; Fedora doesn't need it.
if [ "$DIST" != "fedora" ] && [ "${PRESERVE_DOCS}" = false ]; then
cat > /etc/yum.repos.d/nginx.repo <<END
[nginx-stable]
name=nginx stable repo
baseurl=https://nginx.org/packages/centos/$REV/\$basearch/
gpgcheck=1
enabled=1
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true
END
fi

OPENRESTY_REPO_FILE=$( [[ "$REV" -ge 9 && "$DIST" != "fedora" ]] && echo "openresty2.repo" || echo "openresty.repo" )
curl -fsSL -o /etc/yum.repos.d/openresty.repo "https://openresty.org/package/${OPENRESTY_DISTR_NAME}/${OPENRESTY_REPO_FILE}"
[ -n "${OPENRESTY_REV}" ] && sed -i "s/\$releasever/$OPENRESTY_REV/g" /etc/yum.repos.d/openresty.repo
# Temporarily disable GPG checks; OpenResty key may fail on CentOS 10.
[ "$DIST" = "centos" ] && [ "$REV" -ge 10 ] && sed -i 's/^gpgcheck=.*/gpgcheck=0/' /etc/yum.repos.d/openresty.repo

if [ "${DIST}" = "redhat" ] && [ "${REV}" = "8" ]; then
  CRB_REPO=$(dnf -q repolist all | awk "/^codeready-builder-for-rhel-8-${ARCH}-rpms/ {print \$1; exit} /^codeready-builder-for-rhel-8-rhui-rpms/ {print \$1; exit}")
  [ -n "${CRB_REPO}" ] && subscription-manager repos --enable="${CRB_REPO}" || true
  CRB_REPO=${CRB_REPO:+--enablerepo=${CRB_REPO}}
  import_pinned_rpm_key "https://download1.rpmfusion.org/free/el/RPM-GPG-KEY-rpmfusion-free-el-${REV}" "837935CD19E123AA7F8A8E69979F0C69158B3811" || exit 1
  install_signed_rpm "https://download1.rpmfusion.org/free/el/rpmfusion-free-release-${REV}.noarch.rpm" ${package_manager} "${DOCS_RPM_OPTIONS[@]}" -y install || exit 1
fi

if [ "$DIST" = "fedora" ] && [ "$REV" -ge 44 ]; then
cat > /etc/yum.repos.d/adoptium.repo <<END
[Adoptium]
name=Adoptium
baseurl=https://packages.adoptium.net/artifactory/rpm/fedora/$REV/\$basearch
enabled=1
gpgcheck=1
gpgkey=https://packages.adoptium.net/artifactory/api/gpg/key/public
END
fi

JAVA_VERSION=25
JAVA_PKG=$([ "$DIST" = "fedora" ] && [ "$REV" -ge 44 ] && echo "jre-${JAVA_VERSION}-headless" || echo "java-${JAVA_VERSION}-openjdk-headless")
DOTNET_VERSION="11.0"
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
PREREQUISITE_PACKAGES=(
	python3 nodejs "aspnetcore-runtime-${DOTNET_VERSION}" "opensearch-${OPENSEARCH_VERSION}"
	mysql-community-server rabbitmq-server "${REDIS_PACKAGE}" SDL2 expect "${JAVA_PKG}"
)
[ "$DIST" = fedora ] || PREREQUISITE_PACKAGES+=(epel-release)
if [ "${PRESERVE_DOCS}" = true ]; then
	# Excluded installed dependencies cannot also be explicit install targets; nodejs is never excluded and stays, so it is upgraded as on Debian.
	for I in "${!PREREQUISITE_PACKAGES[@]}"; do
		if { [ "${PREREQUISITE_PACKAGES[I]}" != nodejs ] && rpm -q "${PREREQUISITE_PACKAGES[I]}" >/dev/null 2>&1; } \
			|| { [ "${PREREQUISITE_PACKAGES[I]}" = mysql-community-server ] && [ "${PRESERVE_DOCS_MYSQL}" = true ]; }; then
			unset 'PREREQUISITE_PACKAGES[I]'
		fi
	done
fi
if [ "${#PREREQUISITE_PACKAGES[@]}" -gt 0 ]; then
	${package_manager} "${DOCS_RPM_OPTIONS[@]}" ${WEAK_OPT} -y install "${PREREQUISITE_PACKAGES[@]}" \
		--enablerepo=opensearch-3.x ${DNF_NOGPG} ${CRB_REPO}
fi
# These packages can upgrade OpenSSL past the installed OpenSSH; repair it now so a failure below does not leave the host without SSH
repair_openssh_after_openssl_upgrade

# Set Java ${JAVA_VERSION} as the default version
JAVA_PATH=$(find /usr/lib/jvm/ -name "java" -path "*java-${JAVA_VERSION}*" | head -1)
alternatives --install /usr/bin/java java "$JAVA_PATH" 100 && alternatives --set java "$JAVA_PATH"

# Add repo and install Fluent Bit.
if [ "${INSTALL_FLUENT_BIT}" == "true" ]; then 
	[ "$DIST" != "fedora" ] && FLUENT_BIT_INSTALL_YUM_PARAMETERS="${DOCS_RPM_OPTIONS[*]}" \
		run_remote_bash "https://raw.githubusercontent.com/fluent/fluent-bit/master/install.sh" || yum "${DOCS_RPM_OPTIONS[@]}" -y install fluent-bit
	${package_manager} "${DOCS_RPM_OPTIONS[@]}" -y install opensearch-dashboards-"${DASHBOARDS_VERSION}" --enablerepo=opensearch-dashboards-3.x ${DNF_NOGPG}
fi

if ! command -v semanage &> /dev/null; then
	yum "${DOCS_RPM_OPTIONS[@]}" install -y policycoreutils-python || yum "${DOCS_RPM_OPTIONS[@]}" install -y policycoreutils-python-utils
fi 

if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled && [ "$(getenforce 2>/dev/null)" = "Enforcing" ]; then
	if [ "${ALLOW_HTTPD_T_PERMISSIVE:-false}" = "true" ]; then
		semanage permissive -a httpd_t
	else
		echo "Warning: SELinux is enforcing. Not making httpd_t permissive automatically; set ALLOW_HTTPD_T_PERMISSIVE=true only if AVC logs show it is required." >&2
	fi
fi

package_services="rabbitmq-server ${REDIS_PACKAGE} mysqld"

# PostgreSQL is needed only when installing Docs, not when reusing it.
if [ "$INSTALLATION_TYPE" != "community" ] && [ "${PRESERVE_DOCS}" = false ]; then
	{ yum check-update postgresql; PSQLExitCode=$?; } || true
	${package_manager} -y install postgresql postgresql-server
	if [[ $PSQLExitCode -eq $UPDATE_AVAILABLE_CODE ]]; then
		yum -y install postgresql-upgrade
		postgresql-setup --upgrade || true
	fi
	postgresql-setup --initdb || true

	sed -E -i "s/(host\s+(all|replication)\s+all\s+(127\.0\.0\.1\/32|\:\:1\/128)\s+)(ident|trust|md5)/\1scram-sha-256/" /var/lib/pgsql/data/pg_hba.conf
	sed -i "s/^#\?password_encryption = .*/password_encryption = 'scram-sha-256'/" /var/lib/pgsql/data/postgresql.conf

	package_services+=" postgresql"
fi

# The packages installed after the prerequisites may have upgraded OpenSSL as well
repair_openssh_after_openssl_upgrade
