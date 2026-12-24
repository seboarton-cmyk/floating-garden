# Installs Melody-Meadow-Setup.exe and checks the app the way a player would use it.
# Made for the build machine: it installs and then uninstalls the app.
# Usage: windows-app\test.ps1 <out-dir from build.ps1>
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
Start-Transcript "$Out\test-log.txt" | Out-Null
$exe = "$env:LOCALAPPDATA\Programs\Melody Meadow\Melody Meadow.exe"
$startMenu = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Melody Meadow.lnk"
$repo = Resolve-Path "$PSScriptRoot\.."
$data = "$env:RUNNER_TEMP\mm-data"
$game = 'http://127.0.0.1:5173'

function Check($what, $ok) { if ($ok) { "PASS  $what" } else { throw "FAIL  $what" } }
function Wait-Until($seconds, [scriptblock]$test) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { try { if (& $test) { return $true } } catch { }; Start-Sleep -Milliseconds 400 }
    return $false
}
# The number of the game being served, or nothing while the app is still starting.
function Served { (Invoke-WebRequest "$game/fgver" -TimeoutSec 2).Content.Trim() }
function Close-App($p) {
    $p.Refresh(); $p.CloseMainWindow() | Out-Null
    Check 'the app closes by itself when its window is closed' ($p.WaitForExit(15000))
}
function Screenshot($file) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($img); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $img.Save($file); $g.Dispose(); $img.Dispose()
}

try {
    '--- Installing ---'
    $s = Start-Process "$Out\Melody-Meadow-Setup.exe" '/VERYSILENT', '/SUPPRESSMSGBOXES', "/LOG=$Out\setup.log" -Wait -PassThru
    Check 'the installer finishes' ($s.ExitCode -eq 0)
    Check 'the app is installed' (Test-Path $exe)
    Check 'it is in the Start menu' (Test-Path $startMenu)
    Check 'it is on the desktop' (Test-Path "$([Environment]::GetFolderPath('Desktop'))\Melody Meadow.lnk")

    '--- Playing in every theme ---'
    $env:MM_DATA = $data
    $env:MM_SELFTEST = "$Out\selftest.txt"
    $p = Start-Process $exe -PassThru
    $finished = $p.WaitForExit(120000)
    $r = Get-Content "$Out\selftest.txt" -Raw; $r
    Check 'the test game finishes and closes' $finished
    foreach ($want in '"canvas":true', '"ping":204', '"sp":{"state":"off"}', '"noHeader":403', '"saveGet":true', 'finished') {
        Check "self test has $want" $r.Contains($want)
    }
    $themes = [regex]::Matches($r, 'theme-(\w+)=(\{.*\})')
    Check 'all 4 themes were played' ($themes.Count -eq 4)
    foreach ($t in $themes) {
        $j = $t.Groups[2].Value | ConvertFrom-Json
        Check "$($t.Groups[1].Value) draws the garden with no errors" ($j.lit -gt 0.2 -and $j.errs.Count -eq 0)
    }
    $env:MM_SELFTEST = $null
    $save = Get-Content "$data\saves.json" -Raw | ConvertFrom-Json
    Check 'the garden was saved to a file' ($null -ne ($save.data.PSObject.Properties | Where-Object Name -like 'floating-garden*'))

    Check 'closing the window saves first' ($save.data.'fg-close-test' -eq '1')

    '--- Taking over from the old browser version ---'
    $old = "$env:RUNNER_TEMP\old"; New-Item -ItemType Directory -Force $old | Out-Null
    # A stand-in that holds the port the same way the old version's hidden server does.
    '$l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 5173); $l.Start(); Start-Sleep 300' | Set-Content "$old\start-server.ps1"
    $o = Start-Process powershell.exe '-ExecutionPolicy', 'Bypass', '-File', "`"$old\start-server.ps1`"" -PassThru -WindowStyle Hidden
    Check 'the old server has the port' (Wait-Until 20 { Get-NetTCPConnection -LocalPort 5173 -State Listen -ErrorAction SilentlyContinue })
    $env:MM_UPDATE_URL = 'http://127.0.0.1:9/'   # nothing answers here: the same as being offline
    $p = Start-Process $exe -PassThru
    $built = (Get-Content "$repo\version.txt" -Raw).Trim()
    Check 'the app opens offline and stops the old server' (Wait-Until 40 { (Served) -eq $built })
    Check 'the old server is gone' ($o.WaitForExit(5000))

    '--- One window only, and not a website ---'
    Start-Sleep 5
    $p2 = Start-Process $exe -PassThru
    Check 'opening it again does not start a second copy' ($p2.WaitForExit(10000) -and -not $p.HasExited)
    $page = (Invoke-WebRequest "$game/").Content
    Check 'a browser gets a note instead of the game' ($page.Contains('is an app now') -and $page.Length -lt 2000)
    $p.Refresh(); Check 'the window is called Melody Meadow' ($p.MainWindowTitle -eq 'Melody Meadow')
    Screenshot "$Out\desktop.png"
    Close-App $p

    '--- Updating ---'
    $site = "$env:RUNNER_TEMP\site"; New-Item -ItemType Directory -Force $site | Out-Null
    Copy-Item "$repo\game.html" $site; Add-Content "$site\game.html" '<!-- newer test copy -->'
    Set-Content "$site\version.txt" '299912312359'
    $web = Start-Process python '-m', 'http.server', '8765', '--bind', '127.0.0.1', '--directory', "`"$site`"" -PassThru -WindowStyle Hidden
    Check 'the pretend website is up' (Wait-Until 20 { (Invoke-WebRequest 'http://127.0.0.1:8765/version.txt' -TimeoutSec 2).StatusCode -eq 200 })
    $env:MM_UPDATE_URL = 'http://127.0.0.1:8765/'
    $p = Start-Process $exe -PassThru
    Check 'the new version opens straight away' (Wait-Until 40 { (Served) -eq '299912312359' })
    Check 'the downloaded game is complete' ((Get-FileHash "$site\game.html").Hash -eq (Get-FileHash "$data\update\game.html").Hash)
    Start-Sleep 9   # past the blank-garden check
    Check 'the new version draws, so it is kept' (-not (Test-Path "$data\update\skip.txt"))
    Close-App $p

    '--- A broken update ---'
    Set-Content "$site\game.html" ('<title>Melody Meadow</title><canvas></canvas><script>throw new Error("broken")</script>' + ('<!-- filler -->' * 5000))
    Set-Content "$site\version.txt" '299912312400'
    $p = Start-Process $exe -PassThru
    Check 'the broken version is tried' (Wait-Until 40 { (Served) -eq '299912312400' })
    Check 'the app goes back to its own copy' (Wait-Until 25 { (Served) -eq $built })
    Close-App $p
    Stop-Process $web.Id

    '--- Uninstalling ---'
    $u = Start-Process "$env:LOCALAPPDATA\Programs\Melody Meadow\unins000.exe" '/VERYSILENT', '/SUPPRESSMSGBOXES' -Wait -PassThru
    Check 'the app is removed' (Wait-Until 20 { -not (Test-Path $exe) -and -not (Test-Path $startMenu) })
    Check 'the saves are kept' (Test-Path "$data\saves.json")
    'ALL CHECKS PASSED'
}
catch { "$_"; try { Screenshot "$Out\failed.png" } catch { }; exit 1 }
finally {
    '--- The app''s own notes ---'; Get-Content "$data\log.txt" -ErrorAction SilentlyContinue
    Stop-Transcript | Out-Null
}
