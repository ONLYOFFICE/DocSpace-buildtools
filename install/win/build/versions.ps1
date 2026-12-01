# Versions of the components the Windows build downloads and packs. Change them here, then in the places package.ps1 checks
# (Test-ComponentVersions): the file names in Apps.aip, Apps.Prerequisites.aip and OpenSearchStack.aip and the index folder in utils.ps1.
# OpenResty is the exception: stage download builds it from source and writes its version into the projects itself.
@{
    OpenSearch           = '3.5.0'      # OpenSearch.aip, OpenSearch-<version>.exe in Apps*.aip, Data\Index\v<version> in utils.ps1
    OpenSearchDashboards = '3.5.0'      # opensearch-dashboards-<version>-windows-x64.zip in OpenSearchStack.aip
    # OPENRESTY_VERSION overrides it for one build; lib\set-openresty-version.ps1 sets OpenResty.aip (version, ProductCode) and the Apps*.aip rows
    OpenResty            = $(if ($env:OPENRESTY_VERSION) { $env:OPENRESTY_VERSION.Trim() } else { '1.31.9.1' })
    FluentBit            = '3.2.4'      # fluent-bit-<version>-win64.zip in OpenSearchStack.aip
}
