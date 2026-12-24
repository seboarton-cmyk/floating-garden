# Packs the app built by build.ps1 into Melody-Meadow-Store.msix, the file to upload to
# the Microsoft Store. It is not signed, because Microsoft signs it after checking it.
# Usage: windows-app\build-store.ps1 <out-dir from build.ps1>
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$Out = (Resolve-Path $Out).Path
$pack = "$Out\store"

# version.txt 202612241225 becomes 2026.1224.1225.0. The Store wants the last part to be 0.
$v = (Get-Content "$PSScriptRoot\..\version.txt" -Raw).Trim()
if ($v -notmatch '^\d{12}$') { throw "version.txt should be 12 digits, not '$v'" }
$version = '{0}.{1}.{2}.0' -f [int]$v.Substring(0, 4), [int]$v.Substring(4, 4), [int]$v.Substring(8, 4)

$bin = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $bin) { throw 'Install the Windows SDK first' }
$sdk = $bin.DirectoryName

if (Test-Path $pack) { Remove-Item $pack -Recurse -Force }
Copy-Item "$Out\app" $pack -Recurse
Copy-Item "$PSScriptRoot\store\images" $pack -Recurse
Remove-Item "$pack\update-url.txt"          # Store games may only be updated by the Store
Remove-Item "$pack\runtimes\win-x86", "$pack\runtimes\win-arm64" -Recurse -ErrorAction SilentlyContinue

$id = Get-Content "$PSScriptRoot\store\identity.json" -Raw | ConvertFrom-Json
$xml = Get-Content "$PSScriptRoot\store\AppxManifest.xml" -Raw
foreach ($p in $id.PSObject.Properties) { $xml = $xml.Replace("{$($p.Name)}", [Security.SecurityElement]::Escape($p.Value)) }
$xml = $xml.Replace('{Version}', $version)
Set-Content "$pack\AppxManifest.xml" $xml -Encoding utf8

# The index that lets Windows pick the right icon size.
& "$sdk\makepri.exe" createconfig /cf "$Out\priconfig.xml" /dq en-US /pv 10.0.0 /o | Out-Null
if ($LASTEXITCODE) { throw 'makepri createconfig failed' }
# Keep every icon size in the one package instead of splitting them into extra packages.
$cfg = [xml](Get-Content "$Out\priconfig.xml" -Raw)
$cfg.SelectNodes('//packaging') | ForEach-Object { $_.ParentNode.RemoveChild($_) | Out-Null }
$cfg.Save("$Out\priconfig.xml")
& "$sdk\makepri.exe" new /pr $pack /cf "$Out\priconfig.xml" /mn "$pack\AppxManifest.xml" /of "$pack\resources.pri" /o | Out-Null
if ($LASTEXITCODE) { throw 'makepri new failed' }

& "$sdk\makeappx.exe" pack /d $pack /p "$Out\Melody-Meadow-Store.msix" /h SHA256 /o
if ($LASTEXITCODE) { throw 'The Store package did not build' }
if ($id.Publisher -eq 'CN=NOT-SET-YET') { Write-Warning 'identity.json still has stand-in names. The Store will only take the package once they match Partner Center.' }
"Store version $version"
