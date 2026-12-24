# Builds Melody-Meadow-Setup.exe on a Windows PC with the .NET SDK and Inno Setup 6.
# Usage: windows-app\build.ps1 [out-dir]
param([string]$Out = "$PSScriptRoot\..\build")
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path

dotnet build "$PSScriptRoot\MelodyMeadow.csproj" -c Release -o "$Out\app"
if ($LASTEXITCODE) { throw 'The app did not build' }
Remove-Item "$Out\app\*.xml", "$Out\app\Microsoft.Web.WebView2.Wpf.dll" -ErrorAction SilentlyContinue

# Microsoft's small WebView2 installer, only run on PCs that don't have it yet.
Invoke-WebRequest 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile "$Out\WebView2Setup.exe" -UseBasicParsing
$sig = Get-AuthenticodeSignature "$Out\WebView2Setup.exe"
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw 'The WebView2 installer is not signed by Microsoft' }

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (-not (Test-Path $iscc)) { throw 'Install Inno Setup 6 first: https://jrsoftware.org/isdl.php' }
& $iscc /Q "/DAppFiles=$Out\app" "/DWebView2Setup=$Out\WebView2Setup.exe" "/DOutDir=$Out" "$PSScriptRoot\installer.iss"
if ($LASTEXITCODE) { throw 'The installer did not build' }
Get-Item "$Out\Melody-Meadow-Setup.exe"
