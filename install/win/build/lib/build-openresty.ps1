# Builds the OpenResty Windows package from source with MSYS2 unless openresty-<version>.zip is already in the dependency folder.
# OpenResty stopped publishing win64 packages after 1.29.2.1, so the build server keeps its own archive and rebuilds it only when the version changes.
param(
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$OutputDir,
  [string]$Msys2Root = $(if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' })
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($Version -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Invalid OpenResty version '$Version'" }
$OutputDir = (New-Item -ItemType Directory -Force -Path $OutputDir).FullName
$Archive = Join-Path $OutputDir "openresty-$Version.zip"
if (Test-Path -LiteralPath $Archive) {
  # A package made before the licenses folder was added is built again, so the installer always ships the license texts
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $Existing = [IO.Compression.ZipFile]::OpenRead($Archive)
  try { $HasLicenses = [bool]($Existing.Entries | Where-Object { $_.FullName -like "openresty-$Version-win64/licenses/*" } | Select-Object -First 1) }
  finally { $Existing.Dispose() }
  if ($HasLicenses) {
    Write-Host "OpenResty ${Version}: using $Archive"
    return
  }
  Write-Host "OpenResty ${Version}: $Archive has no licenses folder, building it again"
  Remove-Item -LiteralPath $Archive -Force
}

$Bash = Join-Path $Msys2Root 'usr\bin\bash.exe'
if (-not (Test-Path -LiteralPath $Bash)) {
  throw "OpenResty $Version has to be built, but MSYS2 is not found in $Msys2Root (set MSYS2_ROOT). Install MSYS2 and run: pacman -S --needed base-devel mingw-w64-x86_64-toolchain perl patch make wget"
}

$WorkDir = Join-Path $OutputDir 'openresty-build'
# The source tree has a file named aux, a reserved name that Remove-Item cannot delete; rd with a \\?\ path can
function Remove-WorkDir { if ($WorkDir -like '*\openresty-build' -and (Test-Path -LiteralPath $WorkDir)) { cmd /c "rd /s /q `"\\?\$WorkDir`"" } }
Remove-WorkDir
[void](New-Item -ItemType Directory -Path $WorkDir)

# The source archive is checked against the SHA-256 that GitHub publishes for the same release asset
$SourceName = "openresty-$Version.tar.gz"
$Source = Join-Path $WorkDir $SourceName
Write-Host "Downloading https://openresty.org/download/$SourceName"
Invoke-WebRequest -Uri "https://openresty.org/download/$SourceName" -OutFile $Source -UseBasicParsing
$Headers = @{ 'User-Agent' = 'onlyoffice-apps-build'; 'Accept' = 'application/vnd.github+json' }
if ($env:GITHUB_TOKEN) { $Headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
# The only GitHub API call, made only when a version is built; GITHUB_TOKEN lifts the limit on anonymous requests
$Release = $null
foreach ($Attempt in 1..3) {
  try {
    $Release = Invoke-RestMethod -Uri "https://api.github.com/repos/openresty/openresty/releases/tags/v$Version" -Headers $Headers -UseBasicParsing
    break
  } catch {
    # A wrong version has no release: retrying cannot help, unlike a rate limit or a network error
    if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { throw "OpenResty has no GitHub release v$Version" }
    if ($Attempt -eq 3) { throw "Unable to read the SHA-256 of $SourceName from the GitHub release v$Version ($($_.Exception.Message)); if GitHub limits anonymous requests, set GITHUB_TOKEN on the build agent" }
    Start-Sleep -Seconds (15 * $Attempt)
  }
}
$Digest = ($Release.assets | Where-Object { $_.name -eq $SourceName } | Select-Object -First 1).digest
if ($Digest -notmatch '^sha256:([0-9a-f]{64})$') { throw "GitHub release v$Version has no SHA-256 for $SourceName" }
$Actual = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash.ToLowerInvariant()
if ($Actual -ne $Matches[1]) { throw "$SourceName has SHA-256 $Actual, GitHub publishes $($Matches[1])" }
Write-Host "$SourceName SHA-256 matches the GitHub release: $Actual"

# util/build-win32.sh of the release downloads OpenSSL, zlib and PCRE2, builds into the source folder and installs there (--prefix= is empty)
$env:MSYSTEM = 'MINGW64'
$env:CHERE_INVOKING = '1'
Push-Location $WorkDir
# MSYS2 tools print progress to stderr, which Windows PowerShell 5.1 turns into terminating errors under Stop
$ErrorActionPreference = 'Continue'
try {
  & $Bash -lc "tar -xzf '$SourceName' && cd 'openresty-$Version' && bash util/build-win32.sh"
  $ExitCode = $LASTEXITCODE
  if ($ExitCode -ne 0) {
    # Relies on the step order of build-win32.sh 1.31.9.1: configure writes this Makefile and only make and make install follow it, so without it a serial make cannot help
    if (-not (Test-Path -LiteralPath (Join-Path $WorkDir "openresty-$Version\Makefile"))) { throw "util/build-win32.sh failed with exit code $ExitCode" }
    # build-win32.sh runs make -j12, and the parallel OpenSSL sub-makes can fail to rename their Makefile on Windows (Permission denied)
    Write-Host "util/build-win32.sh failed with exit code $ExitCode; finishing the same tree with make -j1"
    & $Bash -lc "cd 'openresty-$Version' && make -j1"
    if ($LASTEXITCODE -ne 0) { throw "util/build-win32.sh failed with exit code $ExitCode, and make -j1 after it with exit code $LASTEXITCODE" }
    & $Bash -lc "cd 'openresty-$Version' && make install"
    if ($LASTEXITCODE -ne 0) { throw "util/build-win32.sh failed with exit code $ExitCode, and make install after make -j1 with exit code $LASTEXITCODE" }
  }
} finally {
  Pop-Location
  $ErrorActionPreference = 'Stop'
}

# Same layout as the former openresty.org win64 package (util/package-win32.sh), without the Perl resty CLI that Apps does not use
$Built = Join-Path $WorkDir "openresty-$Version"
$Package = Join-Path $WorkDir "openresty-$Version-win64"
[void](New-Item -ItemType Directory -Path $Package)
foreach ($Item in 'nginx.exe', 'luajit.exe', 'lua51.dll', 'lua', 'include', 'lualib', 'html', 'conf', 'logs', 'pod', 'COPYRIGHT') {
  Copy-Item -LiteralPath (Join-Path $Built $Item) -Destination $Package -Recurse -Force
}
Copy-Item -LiteralPath (Join-Path $Built 'README-windows.txt') -Destination (Join-Path $Package 'README.txt')
# License texts of the components built into nginx.exe and lualib; OpenResty's own COPYRIGHT is in the package root
$Licenses = Join-Path $Package 'licenses'
[void](New-Item -ItemType Directory -Path $Licenses)
$LicenseSources = [ordered]@{
  'OpenSSL-LICENSE.txt'   = 'objs\lib\openssl-*\LICENSE.txt'
  'PCRE2-LICENCE.md'      = 'objs\lib\pcre2-*\LICENCE.md'
  'zlib-LICENSE.txt'      = 'objs\lib\zlib-*\LICENSE'
  'LuaJIT-COPYRIGHT.txt'  = 'bundle\LuaJIT-*\COPYRIGHT'
  'lua-cjson-LICENSE.txt' = 'bundle\lua-cjson-*\LICENSE'
}
foreach ($Name in $LicenseSources.Keys) {
  $Found = @(Get-ChildItem -Path (Join-Path $Built $LicenseSources[$Name]) -File -ErrorAction SilentlyContinue)
  if ($Found.Count -ne 1) { throw "Expected one $($LicenseSources[$Name]) in the OpenResty build, found $($Found.Count)" }
  Copy-Item -LiteralPath $Found[0].FullName -Destination (Join-Path $Licenses $Name)
}
foreach ($Required in 'nginx.exe', 'lua51.dll', 'lualib\cjson.so', 'lualib\resty\core.lua', 'lualib\resty\redis.lua', 'conf\mime.types', 'licenses\OpenSSL-LICENSE.txt') {
  if (-not (Test-Path -LiteralPath (Join-Path $Package $Required))) { throw "The OpenResty build has no $Required" }
}
# nginx -V writes to stderr; cmd joins it to stdout without PowerShell error records
$NginxInfo = (cmd /c "`"$(Join-Path $Package 'nginx.exe')`" -V 2>&1" | Out-String)
Write-Host $NginxInfo
if ($NginxInfo -notmatch "openresty/$([regex]::Escape($Version))\b") { throw "nginx.exe does not report openresty/$Version" }

# The archive gets its name only when complete, and archives of other versions are removed
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$Partial = "$Archive.partial"
if (Test-Path -LiteralPath $Partial) { Remove-Item -LiteralPath $Partial -Force }
# ZipFile.CreateFromDirectory of .NET Framework writes backslashes into entry names, so entries are added one by one with forward slashes
$Root = Split-Path -Parent $Package
$Zip = [IO.Compression.ZipFile]::Open($Partial, [IO.Compression.ZipArchiveMode]::Create)
try {
  foreach ($Entry in Get-ChildItem -LiteralPath $Package -Recurse -Force) {
    $Name = $Entry.FullName.Substring($Root.Length + 1).Replace('\', '/')
    if (-not $Entry.PSIsContainer) {
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($Zip, $Entry.FullName, $Name, [IO.Compression.CompressionLevel]::Optimal)
    } elseif (-not (Get-ChildItem -LiteralPath $Entry.FullName -Force | Select-Object -First 1)) {
      [void]$Zip.CreateEntry("$Name/")
    }
  }
} finally {
  $Zip.Dispose()
}
Move-Item -LiteralPath $Partial -Destination $Archive -Force
Get-ChildItem -LiteralPath $OutputDir -Filter 'openresty-*.zip' | Where-Object { $_.FullName -ne $Archive } | Remove-Item -Force
Remove-WorkDir
Write-Host "OpenResty ${Version}: built $Archive"
