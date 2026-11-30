$AllProtocols = [System.Net.SecurityProtocolType]::Tls -bor `
                [System.Net.SecurityProtocolType]::Tls11 -bor `
                [System.Net.SecurityProtocolType]::Tls12

[System.Net.ServicePointManager]::SecurityProtocol = $AllProtocols

# The progress bar makes Invoke-WebRequest in Windows PowerShell 5.1 many times slower on large files
$ProgressPreference = 'SilentlyContinue'

# Function 'DownloadComponents' downloads some components that need on build satge
#
# It gets two parameters list of maps and download path
#
# The map consists of: download_allways ($true/$false) - should this component should download every time
#                  name - name of the dowmloaded component
#                  link - component download link

# Returns the size the server reports for a download, or nothing when it does not report one
function GetRemoteSize([string]$Url) {
  try {
    $Response = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 60
    $Length = 0L
    if ([long]::TryParse("$($Response.Headers['Content-Length'])", [ref]$Length) -and $Length -gt 0) { return $Length }
  } catch { }
}

function DownloadComponents {

  param ( $prereq_list, $path )

  [void](New-Item -ItemType Directory -Force -Path $path)
    
  ForEach ( $item in $prereq_list ) {
    $url = $item.link
    $output = $path + $item.name
    $partial = "$output.partial"

    try
    {
      $download = $item.download_allways -or -not [System.IO.File]::Exists($output)
      if (-not $download) {
        # A build stopped during a download leaves a partial file, so a file whose size differs from the server's is downloaded again
        $RemoteSize = GetRemoteSize $url
        $LocalSize = (Get-Item -LiteralPath $output).Length
        if ($RemoteSize -and $RemoteSize -ne $LocalSize) {
          [system.console]::WriteLine("$($item.name) has $LocalSize bytes instead of $RemoteSize")
          $download = $true
        }
      }
      if ($download) {
        [system.console]::WriteLine("Downloading $url")
        # The file gets its name only when complete, so an interrupted download is never taken for a finished one
        try { Invoke-WebRequest -Uri $url -OutFile $partial }
        catch {
          Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
          throw
        }
        # A failed rename keeps the complete .partial file and is reported below with its reason
        Move-Item -LiteralPath $partial -Destination $output -Force -ErrorAction Stop
      }
    } catch {
      Write-Host "[ERROR] Can not download" $item.name "by link" $url ":" $_.Exception.Message
      if ($item.name -like 'onlyoffice-documentserver*.exe') {
        throw
      }
    }
  }
}

switch ( $env:DOCUMENT_SERVER_VERSION_EE )
{
  latest { $DOCUMENT_SERVER_EE_LINK = "https://download.onlyoffice.com/install/documentserver/windows/onlyoffice-documentserver-ee.exe" }
  custom { $DOCUMENT_SERVER_EE_LINK = $env:DOCUMENT_SERVER_EE_CUSTOM_LINK.Replace(",", "") }
}

switch ( $env:DOCUMENT_SERVER_VERSION_CE )
{
  latest { $DOCUMENT_SERVER_CE_LINK = "https://download.onlyoffice.com/install/documentserver/windows/onlyoffice-documentserver.exe" }
  custom { $DOCUMENT_SERVER_CE_LINK = $env:DOCUMENT_SERVER_CE_CUSTOM_LINK.Replace(",", "") }
}

switch ( $env:DOCUMENT_SERVER_VERSION_DE )
{
  latest { $DOCUMENT_SERVER_DE_LINK = "https://download.onlyoffice.com/install/documentserver/windows/onlyoffice-documentserver-de.exe" }
  custom { $DOCUMENT_SERVER_DE_LINK = $env:DOCUMENT_SERVER_DE_CUSTOM_LINK.Replace(",", "") }
}

$psql_version = '14.0'

$path_prereq = "${pwd}\buildtools\install\win\"

$opensearchstack_path = "${pwd}\buildtools\install\win\OpenSearchStack\"

$opensearch_version = '3.5.0'

$opensearchdashboards_version = '3.5.0'

# OpenResty is built from source on the build server (build-openresty.ps1); change the version here or set OPENRESTY_VERSION, and the next build makes the new package
$openresty_version = if ($env:OPENRESTY_VERSION) { $env:OPENRESTY_VERSION.Trim() } else { '1.31.9.1' }

$fluentbit_version = '3.2.4'

$opensearchstack_components = @(

  @{
    download_allways = $false;
    name = "opensearch-dashboards-${opensearchdashboards_version}-windows-x64.zip";
    link = "https://artifacts.opensearch.org/releases/bundle/opensearch-dashboards/${opensearchdashboards_version}/opensearch-dashboards-${opensearchdashboards_version}-windows-x64.zip";
  }

  @{
    download_allways = $false;
    name = "fluent-bit-${fluentbit_version}-win64.zip";
    link = "https://packages.fluentbit.io/windows/fluent-bit-${fluentbit_version}-win64.zip";
  }
)

$prerequisites = @(
  
  @{  
    download_allways = $false; 
    name = "nuget.exe"; 
    link = "https://dist.nuget.org/win-x86-commandline/latest/nuget.exe";
  }

  @{
    download_allways = $false;
    name = "opensearch-${opensearch_version}.zip";
    link = "https://artifacts.opensearch.org/releases/bundle/opensearch/${opensearch_version}/opensearch-${opensearch_version}-windows-x64.zip";
  }
  
  @{
    download_allways = $false;
    name = "ingest-attachment-${opensearch_version}.zip";
    link = "https://artifacts.opensearch.org/releases/plugins/ingest-attachment/${opensearch_version}/ingest-attachment-${opensearch_version}.zip";
  }

  @{  
    download_allways = $false; 
    name = "WinSW.NET4new.exe"; 
    link = "https://github.com/winsw/winsw/releases/download/v2.11.0/WinSW.NET4.exe";
  }

   @{  
    # Downloading onlyoffice-documentserver-ee for Apps Enterprise
    download_allways = $true; 
    name = "onlyoffice-documentserver-ee.exe"; 
    link = $DOCUMENT_SERVER_EE_LINK
  }

  @{
    # Downloading onlyoffice-documentserver for Apps Community
    download_allways = $true; 
    name = "onlyoffice-documentserver.exe"; 
    link = $DOCUMENT_SERVER_CE_LINK
  }
   
   @{  
    # Downloading onlyoffice-documentserver-de for Apps Developer
    download_allways = $true; 
    name = "onlyoffice-documentserver-de.exe"; 
    link = $DOCUMENT_SERVER_DE_LINK
  }
)

$path_enterprise_prereq = "${pwd}\buildtools\install\win\redist\"
$aip_path = "${pwd}\buildtools\install\win\Apps.aip"

if (Test-Path $aip_path) {
    [xml]$xml = Get-Content -LiteralPath $aip_path -Encoding UTF8
    $re = 'https://[^\s`"''><]+'
    $attrValues = $xml.SelectNodes("//*") | ForEach-Object { $_.Attributes | ForEach-Object { $_.Value } }
    $textValues = $xml.SelectNodes("//*[text()]") | ForEach-Object { $_.InnerText }
    $urls = @($attrValues + $textValues) -match $re | Sort-Object -Unique
    $enterprise_prerequisites = @()
    foreach ($u in $urls) {
        $name = [IO.Path]::GetFileName(([uri]$u).AbsolutePath)
        if (-not $name) { $name = 'download.bin' }
        $enterprise_prerequisites += @{ download_allways = $false; name = $name; link = $u }
  }
}

DownloadComponents $prerequisites $path_prereq

& (Join-Path $PSScriptRoot 'build-openresty.ps1') -Version $openresty_version -OutputDir $path_prereq
& (Join-Path $PSScriptRoot 'set-openresty-version.ps1') -Version $openresty_version

$DocsInstaller = Join-Path $path_prereq 'onlyoffice-documentserver.exe'
$DocsVersion = (Get-Item -LiteralPath $DocsInstaller).VersionInfo.ProductVersion.Trim()
if ($DocsVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') {
  throw "Invalid Docs Community version '$DocsVersion' in $DocsInstaller"
}

$AppsProject = [IO.File]::ReadAllText($aip_path)
$VersionProperty = '(<ROW Property="DS_VERSION" Value=")[^"]*'
$CommunitySearch = '(<ROW SearchKey="ONLYOFFICEDocumentServer_is1"[^\r\n]*? VerMin=")[^"]*'
if ([regex]::Matches($AppsProject, $VersionProperty).Count -ne 1 -or [regex]::Matches($AppsProject, $CommunitySearch).Count -ne 1) {
  throw 'Unable to find the Docs Community version fields in Apps.aip'
}
$AppsProject = [regex]::Replace($AppsProject, $VersionProperty, '${1}' + $DocsVersion)
$AppsProject = [regex]::Replace($AppsProject, $CommunitySearch, '${1}' + $DocsVersion)
$AppsXml = New-Object Xml.XmlDocument
$AppsXml.LoadXml($AppsProject)
[IO.File]::WriteAllText($aip_path, $AppsProject, (New-Object Text.UTF8Encoding($false)))
Write-Host "Docs Community version in Apps.aip: $DocsVersion"
& (Join-Path $PSScriptRoot 'docs-secret-args.ps1') -AipPath $aip_path -DocsDir $path_prereq

DownloadComponents $enterprise_prerequisites $path_enterprise_prereq

DownloadComponents $opensearchstack_components $opensearchstack_path
