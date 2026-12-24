# Installs Melody-Meadow-Store.msix and checks the things that differ from the normal app.
# Made for the build machine: it signs a copy with a throwaway certificate, because
# Windows won't install an unsigned package. The file for the Store is left as it is.
# Usage: windows-app\test-store.ps1 <out-dir from build.ps1>
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$Out = (Resolve-Path $Out).Path
Start-Transcript "$Out\store-test-log.txt" | Out-Null
$id = Get-Content "$PSScriptRoot\store\identity.json" -Raw | ConvertFrom-Json
$sdk = (Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1).DirectoryName
$game = 'http://127.0.0.1:5173'
$normal = "$env:LOCALAPPDATA\Melody Meadow"      # where the normal Windows app keeps its files

function Check($what, $ok) { if ($ok) { "PASS  $what" } else { throw "FAIL  $what" } }
function Wait-Until($seconds, [scriptblock]$test) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { try { if (& $test) { return $true } } catch { }; Start-Sleep -Milliseconds 400 }
    return $false
}
# An app opened from the Start menu gets the user's settings, not this script's.
function Set-Setting($name, $value) { [Environment]::SetEnvironmentVariable($name, $value, 'User') }
function Open-App { Start-Process explorer.exe "shell:AppsFolder\$($pkg.PackageFamilyName)!MelodyMeadow" }
function Get-App { Get-Process 'Melody Meadow' -ErrorAction SilentlyContinue | Select-Object -First 1 }

try {
    '--- Installing ---'
    $cert = New-SelfSignedCertificate -Type Custom -Subject $id.Publisher -KeyUsage DigitalSignature -CertStoreLocation Cert:\CurrentUser\My `
        -TextExtension '2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}'
    Export-Certificate -Cert $cert -FilePath "$Out\test.cer" | Out-Null
    Import-Certificate "$Out\test.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
    Import-Certificate "$Out\test.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Copy-Item "$Out\Melody-Meadow-Store.msix" "$Out\signed-for-test.msix"
    & "$sdk\signtool.exe" sign /fd SHA256 /sha1 $cert.Thumbprint "$Out\signed-for-test.msix"
    if ($LASTEXITCODE) { throw 'signing the test copy failed' }
    Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue
    Add-AppxPackage "$Out\signed-for-test.msix"
    $pkg = Get-AppxPackage $id.Name
    Check 'the Store package installs' ($null -ne $pkg)
    $mine = "$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalState"

    '--- A PC that already has the normal app: its garden, and an update it downloaded ---'
    New-Item -ItemType Directory -Force "$normal\update" | Out-Null
    $t = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    Set-Content "$normal\saves.json" "{`"t`":$t,`"data`":{`"fg-store-test`":`"from the normal app`"}}" -Encoding ascii
    Copy-Item "$PSScriptRoot\..\game.html" "$normal\update\game.html"
    Set-Content "$normal\update\version.txt" '299912312359'
    $before = (Get-FileHash "$normal\saves.json").Hash

    '--- Playing ---'
    $result = "$Out\store-selftest.txt"
    Set-Setting MM_SELFTEST $result
    Open-App
    Check 'it opens' (Wait-Until 30 { Get-App })
    $served = ''
    Check 'it only plays the game inside the package, never a downloaded one' (Wait-Until 40 {
        $script:served = (Invoke-WebRequest "$game/fgver" -TimeoutSec 2).Content.Trim(); $served }) 
    Check "the version is the package's own ($served)" ($served -eq (Get-Content "$PSScriptRoot\..\version.txt" -Raw).Trim())
    Check 'the test game finishes and closes' (Wait-Until 120 { -not (Get-App) })
    $r = Get-Content $result -Raw; $r
    foreach ($want in '"canvas":true', '"ping":204', '"saveGet":true', '"store":true', '"spotifyLogin":"none"', '"spotifyApp":true', 'finished') {
        Check "self test has $want" $r.Contains($want)
    }
    $themes = [regex]::Matches($r, 'theme-(\w+)=(\{.*\})')
    Check 'all 4 themes were played' ($themes.Count -eq 4)
    foreach ($th in $themes) {
        $j = $th.Groups[2].Value | ConvertFrom-Json
        Check "$($th.Groups[1].Value) draws the garden with no errors" ($j.lit -gt 0.2 -and $j.errs.Count -eq 0)
    }
    $save = Get-Content "$mine\saves.json" -Raw | ConvertFrom-Json
    Check 'the garden was saved, and saved again on closing' ($save.data.'fg-close-test' -eq '1')
    Check 'the garden from the normal app came along' ($save.data.'fg-store-test' -eq 'from the normal app')
    Check "the normal app's own save was not touched" ((Get-FileHash "$normal\saves.json").Hash -eq $before)

    '--- Opening it normally ---'
    Set-Setting MM_SELFTEST $null
    Set-Setting MM_UPDATE_URL 'http://127.0.0.1:8765/'
    $asked = "$Out\asked.txt"
    $web = Start-Process python '-m', 'http.server', '8765', '--bind', '127.0.0.1', '--directory', "`"$normal\update`"" -PassThru -WindowStyle Hidden -RedirectStandardError $asked
    Start-Sleep 3
    Open-App
    Check 'it opens again' (Wait-Until 40 { (Invoke-WebRequest "$game/fgver" -TimeoutSec 2).Content.Trim() -eq $served })
    Start-Sleep 8
    Check 'it never looks for updates itself' (-not (Select-String -Path $asked -Pattern 'GET /' -Quiet))
    Stop-Process $web.Id
    $p = Get-App
    $p.CloseMainWindow() | Out-Null
    Check 'it closes by itself when its window is closed' ($p.WaitForExit(15000))

    '--- Uninstalling ---'
    Remove-AppxPackage $pkg.PackageFullName
    Check 'it is removed' (-not (Get-AppxPackage $id.Name))
    Check "the normal app's garden is still there" ((Get-FileHash "$normal\saves.json").Hash -eq $before)
    'ALL CHECKS PASSED'
}
catch { "$_"; exit 1 }
finally {
    Set-Setting MM_SELFTEST $null; Set-Setting MM_UPDATE_URL $null
    '--- The app''s own notes ---'; if ($mine) { Get-Content "$mine\log.txt" -ErrorAction SilentlyContinue }
    Remove-Item "$Out\signed-for-test.msix", "$Out\test.cer" -ErrorAction SilentlyContinue
    Stop-Transcript | Out-Null
}
