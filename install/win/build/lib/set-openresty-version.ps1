# Writes the OpenResty version into OpenResty.aip and the OpenResty prerequisite rows of Apps.aip and Apps.Prerequisites.aip.
# Each version gets its own ProductCode: an MSI with the ProductCode of the installed one is not installed as an upgrade (Apps 4.0.2 update failed with 1603).
# -CheckOnly changes nothing and fails when a project is not at the version (stage package checks what stage download wrote).
param(
  [Parameter(Mandatory = $true)][string]$Version,
  [string]$InstallerDir = '',
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in a parameter default; the projects are in install\win\installer
if (-not $InstallerDir) { $InstallerDir = Join-Path (Split-Path (Split-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) -Parent) -Parent) 'installer' }
if ($Version -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Invalid OpenResty version '$Version'" }

# Name-based (SHA-1, RFC 4122 version 5) GUID of the version in the namespace of the OpenResty UpgradeCode, so a version always gets the same ProductCode
function Get-VersionProductCode([string]$Namespace, [string]$Name) {
  $NamespaceBytes = ([guid]$Namespace).ToByteArray()
  # Guid.ToByteArray() keeps the first three fields little-endian, RFC 4122 hashes them big-endian
  [Array]::Reverse($NamespaceBytes, 0, 4); [Array]::Reverse($NamespaceBytes, 4, 2); [Array]::Reverse($NamespaceBytes, 6, 2)
  $Hash = [Security.Cryptography.SHA1]::Create().ComputeHash([byte[]]($NamespaceBytes + [Text.Encoding]::UTF8.GetBytes($Name)))
  [byte[]]$Bytes = $Hash[0..15]
  $Bytes[6] = ($Bytes[6] -band 0x0F) -bor 0x50
  $Bytes[8] = ($Bytes[8] -band 0x3F) -bor 0x80
  [Array]::Reverse($Bytes, 0, 4); [Array]::Reverse($Bytes, 4, 2); [Array]::Reverse($Bytes, 6, 2)
  return ([guid]::new($Bytes)).ToString().ToUpperInvariant()
}

function Update-Project([string]$Name, [scriptblock]$Change) {
  $Path = Join-Path $InstallerDir $Name
  $Text = [IO.File]::ReadAllText($Path)
  $NewText = & $Change $Text
  # The project must stay valid XML for Advanced Installer
  (New-Object Xml.XmlDocument).LoadXml($NewText)
  if ($NewText -eq $Text) { return }
  if ($CheckOnly) { throw "$Name is not at OpenResty $Version (version or ProductCode); stage download writes it with build\lib\set-openresty-version.ps1" }
  [IO.File]::WriteAllText($Path, $NewText, (New-Object Text.UTF8Encoding($false)))
}

# Replaces the four-part version in every OpenResty row of a project and checks the expected number of rows
function Set-PrereqVersion([string]$Text, [string]$Project, [int]$ExpectedRows) {
  # Search rows name the prerequisite after their own key: <ROW SearchKey="..." Prereq="OpenResty" ...>; older projects spell the key OPENRESTY
  $RowPattern = '<ROW [^\r\n>]*?\b(?:PrereqKey|Prereq|Feature)="(?i:OpenResty)"[^\r\n]*'
  $Rows = [regex]::Matches($Text, $RowPattern).Count
  if ($Rows -ne $ExpectedRows) { throw "$Project has $Rows OpenResty rows, expected $ExpectedRows" }
  # The version follows a letter ("OpenResty v1.29.2.1") and precedes an extension ("OpenResty-1.29.2.1.msi"), so \b-style boundaries do not fit
  return [regex]::Replace($Text, $RowPattern, { param($Row) [regex]::Replace($Row.Value, '(?<![\d.])\d+\.\d+\.\d+\.\d+(?!\.?\d)', $Version) })
}

Update-Project 'OpenResty.aip' {
  param($Text)
  $UpgradeCode = [regex]::Match($Text, '<ROW Property="UpgradeCode" Value="\{([0-9A-F-]{36})\}"/>').Groups[1].Value
  if (-not $UpgradeCode) { throw 'OpenResty.aip has no UpgradeCode' }
  $ProductCode = Get-VersionProductCode $UpgradeCode "OpenResty $Version"
  $Patterns = @{ '(<ROW Property="ProductVersion" Value=")[^"]*' = $Version; '(<ROW Property="ProductCode" Value="1033:\{)[0-9A-F-]{36}' = $ProductCode }
  foreach ($Pattern in $Patterns.Keys) {
    if ([regex]::Matches($Text, $Pattern).Count -ne 1) { throw "OpenResty.aip: no single match for $Pattern" }
    $Text = [regex]::Replace($Text, $Pattern, '${1}' + $Patterns[$Pattern])
  }
  $script:ProductCode = $ProductCode
  $Text
}
Update-Project 'Apps.aip' { param($Text) Set-PrereqVersion $Text 'Apps.aip' 2 }
Update-Project 'Apps.Prerequisites.aip' { param($Text) Set-PrereqVersion $Text 'Apps.Prerequisites.aip' 3 }
Write-Host "OpenResty $Version (ProductCode {$script:ProductCode}) in OpenResty.aip, Apps.aip and Apps.Prerequisites.aip$(if ($CheckOnly) { ': checked' })"
