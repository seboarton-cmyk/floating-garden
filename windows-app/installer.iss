; Makes Melody-Meadow-Setup.exe with Inno Setup.
; Installs for the current user only, so Windows doesn't ask for an admin password.
; build.ps1 passes in AppFiles, WebView2Setup and OutDir.
[Setup]
AppId={{7C1B6B0E-3E0C-4B52-9C55-6A6D1F3E2A91}
AppName=Melody Meadow
AppVersion=1.0.0
AppPublisher=Meadowlight Games
DefaultDirName={localappdata}\Programs\Melody Meadow
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
UninstallDisplayIcon={app}\Melody Meadow.exe
SetupIconFile=AppIcon.ico
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
MinVersion=10.0
CloseApplications=yes
OutputDir={#OutDir}
OutputBaseFilename=Melody-Meadow-Setup

[Tasks]
Name: desktopicon; Description: "Put Melody Meadow on my desktop"

[Files]
Source: "{#AppFiles}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "{#WebView2Setup}"; DestDir: "{tmp}"; DestName: "WebView2Setup.exe"; Flags: deleteafterinstall; Check: NeedsWebView2

[Icons]
Name: "{autoprograms}\Melody Meadow"; Filename: "{app}\Melody Meadow.exe"
Name: "{autodesktop}\Melody Meadow"; Filename: "{app}\Melody Meadow.exe"; Tasks: desktopicon

[Run]
Filename: "{tmp}\WebView2Setup.exe"; Parameters: "/silent /install"; StatusMsg: "Getting a part from Microsoft that the game needs..."; Check: NeedsWebView2
Filename: "{app}\Melody Meadow.exe"; Description: "Play Melody Meadow"; Flags: nowait postinstall skipifsilent

[Code]
{ Windows 11 and most Windows 10 PCs already have WebView2. }
function HasVersion(Root: Integer; Key: String): Boolean;
var V: String;
begin
  Result := RegQueryStringValue(Root, Key + '\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', V)
    and (V <> '') and (V <> '0.0.0.0');
end;

function NeedsWebView2: Boolean;
begin
  Result := not (HasVersion(HKLM, 'SOFTWARE\WOW6432Node') or HasVersion(HKLM, 'SOFTWARE') or HasVersion(HKCU, 'Software'));
end;
