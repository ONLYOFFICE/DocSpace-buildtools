%define         _binaries_in_noarch_packages_terminate_build   0
%define         _build_id_links none
%define         __os_install_post /usr/lib/rpm/brp-compress %{nil}
%define         _binary_payload w6T0.xzdio


%global         product apps
%global         package_sysname onlyoffice
%global         product_name ONLYOFFICE Apps
%global         package_name %{package_sysname}-%{product}
%global         buildpath %{_var}/www/%{package_sysname}/%{product}
%global         legacy_product docspace

Name:           %{package_name}
Summary:        Business productivity tools
Group:          Applications/Internet
Version:        %{version}
Release:        %{release}

AutoReqProv:    no

BuildArch:      noarch
URL:            http://onlyoffice.com
Vendor:         Ascensio System SIA
Packager:       %{packager}
License:        AGPL-3.0-only AND CC-BY-SA-4.0

Source0:        %{product}.rpmlintrc
Source1:        https://codeload.github.com/ONLYOFFICE/%{legacy_product}-buildtools/tar.gz/master#/buildtools.tar.gz
Source2:        https://codeload.github.com/ONLYOFFICE/%{legacy_product}-client/tar.gz/master#/client.tar.gz
Source3:        https://codeload.github.com/ONLYOFFICE/%{legacy_product}-server/tar.gz/master#/server.tar.gz
Source4:        https://codeload.github.com/ONLYOFFICE/document-templates/tar.gz/main/community-server#/DocStore.tar.gz
Source5:        https://codeload.github.com/ONLYOFFICE/ASC.Web.Campaigns/tar.gz/master#/campaigns.tar.gz
Source6:        https://codeload.github.com/ONLYOFFICE/%{legacy_product}-plugins/tar.gz/master#/plugins.tar.gz
Source7:        https://codeload.github.com/ONLYOFFICE/document-formats/tar.gz/master#/document-formats.tar.gz
Source8:        https://codeload.github.com/ONLYOFFICE/%{legacy_product}-mcp/tar.gz/main#/mcp.tar.gz
Source9:        chat.tar.gz
Source10:       meet.tar.gz

BuildRequires:  (nodejs(engine) >= %{node_version}.0 with /usr/bin/node)
BuildRequires:  yarn
BuildRequires:  dotnet-sdk-%{dotnet_version}
BuildRequires:  unzip
BuildRequires:  python3
BuildRequires:  rsync

Requires:       %name-ai = %version-%release
Requires:       %name-ai-worker = %version-%release
Requires:       %name-mcp = %version-%release
Requires:       %name-api = %version-%release
Requires:       %name-api-system = %version-%release
Requires:       %name-backup = %version-%release
Requires:       %name-backup-worker = %version-%release
Requires:       %name-clear-events = %version-%release
Requires:       %name-doceditor = %version-%release
Requires:       %name-files = %version-%release
Requires:       %name-files-worker = %version-%release
Requires:       %name-healthchecks = %version-%release
Requires:       %name-login = %version-%release
Requires:       %name-management = %version-%release
Requires:       %name-migration-runner = %version-%release
Requires:       %name-notify = %version-%release
Requires:       %name-people-server = %version-%release
Requires:       %name-proxy = %version-%release
Requires:       %name-plugins = %version-%release
Requires:       %name-ai-chat = %version-%release
Requires:       %name-ssoauth = %version-%release
Requires:       %name-telegram = %version-%release
Requires:       %name-identity-authorization = %version-%release
Requires:       %name-identity-api = %version-%release
Requires:       %name-studio = %version-%release
Requires:       %name-studio-notify = %version-%release
Requires:       %name-sdk = %version-%release
Requires:       %name-dotnet-store = %version-%release
Requires:       %name-node-modules = %version-%release
Requires:       openssl

Conflicts:      %name-radicale

Provides:       %{legacy_product} = %{version}-%{release}
Obsoletes:      %{legacy_product} < %{version}-%{release}

%description
%{product_name} is a new way to collaborate on documents with teams,
clients, partners, etc., based on the concept of rooms - special spaces with
predefined permissions.

%include package.spec

%prep
rm -rf %{_rpmdir}/%{_arch}/%{name}-* %{_builddir}/*

tar -xf %{SOURCE1} --transform='s,^[^/]\+,buildtools,'       -C %{_builddir} &
tar -xf %{SOURCE2} --transform='s,^[^/]\+,client,'           -C %{_builddir} &
tar -xf %{SOURCE3} --transform='s,^[^/]\+,server,'           -C %{_builddir} &
tar -xf %{SOURCE4} --transform='s,^[^/]\+,DocStore,'         -C %{_builddir} &
tar -xf %{SOURCE5} --transform='s,^[^/]\+,campaigns,'        -C %{_builddir} &
tar -xf %{SOURCE6} --transform='s,^[^/]\+,plugins,'          -C %{_builddir} &
tar -xf %{SOURCE9} --transform='s,^[^/]\+,chat,'             -C %{_builddir} &
tar -xf %{SOURCE10} --transform='s,^[^/]\+,meet,'            -C %{_builddir} &
wait
tar -xf %{SOURCE7} --wildcards --strip-components=1 -C %{_builddir}/buildtools/config/document-formats '*/onlyoffice-docs-formats.json'
tar -xf %{SOURCE8} --transform='s,^[^/]\+,mcp,'              -C %{_builddir}
cp -rf %{SOURCE0} .

%include build.spec

%include install.spec

%include files.spec

%pre common

if [ "$1" -eq 2 ]; then
    systemctl stop '%{product}-*.service' >/dev/null 2>&1 || true
    # (DS v4.1.0) Socket.IO moved into the studio service: the obsoleted socket package leaves its unit enabled
    systemctl disable %{product}-socket.service >/dev/null 2>&1 || true
    systemctl daemon-reload >/dev/null 2>&1 || true
fi

# (DS v4.0.0) take over an installation made before the rename to ONLYOFFICE Apps
if [ -d %{_sysconfdir}/%{package_sysname}/%{legacy_product} ]; then
    systemctl stop '%{legacy_product}-*.service' >/dev/null 2>&1 || true
    [ -d %{_sysconfdir}/%{package_sysname}/%{product} ] || cp -a %{_sysconfdir}/%{package_sysname}/%{legacy_product} %{_sysconfdir}/%{package_sysname}/%{product}
fi

getent group %{package_sysname} >/dev/null || groupadd -r %{package_sysname}
getent passwd %{package_sysname} >/dev/null || useradd -r -g %{package_sysname} -s /usr/sbin/nologin -d %{_sysconfdir}/%{package_sysname}/%{product} %{package_sysname}

%pre proxy

# (DS v3.5.0) fix SSL reset error when updating packages
PROXY_CONF="/etc/openresty/conf.d/onlyoffice-proxy.conf"
if [ -f ${PROXY_CONF} ]; then
    cp -rf ${PROXY_CONF} ${PROXY_CONF}.save
fi

%posttrans

if [ "$1" -ge 2 ]; then
    find /etc/systemd/system -type l -name '%{product}-*.service' ! -exec test -e {} \; -delete
    systemctl daemon-reload >/dev/null 2>&1 || true
fi

%preun

if [ "$1" -eq 0 ]; then
    systemctl list-unit-files | awk '/^%{product}-.*\.service/{print $1}' \
    | xargs -r -I{} sh -c 'systemctl stop "{}" >/dev/null 2>&1 || true; systemctl disable "{}" >/dev/null 2>&1 || true'
    systemctl daemon-reload >/dev/null 2>&1 || true
fi

%preun chat

if [ "$1" -eq 0 ]; then
    systemctl disable --now %{product}-chat.service >/dev/null 2>&1 || true
fi

%preun meet

if [ "$1" -eq 0 ]; then
    systemctl disable --now %{product}-meet-{gate,signal,focus,bridge}.service >/dev/null 2>&1 || true
fi

%postun

if [ "$1" -eq 0 ]; then
    systemctl reset-failed >/dev/null 2>&1 || true
    rm -rf %{buildpath}
fi

%postun chat

if [ "$1" -eq 0 ]; then
    # Its routes are gone only after a reload
    systemctl reload openresty >/dev/null 2>&1 || true
fi

%postun meet

if [ "$1" -eq 0 ]; then
    # Its routes are gone only after a reload
    systemctl reload openresty >/dev/null 2>&1 || true
fi

%include changelog.spec
