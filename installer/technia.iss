; Inno Setup script - builds TECHNIA-Setup.exe from the Flutter Windows release.
; Run after:  flutter build windows --release
; Compile with:  iscc installer\technia.iss

#define AppName "TECHNIA"
#ifndef AppVersion
  #define AppVersion "1.0.2"
#endif
#ifndef AppExe
  #define AppExe "technia.exe"
#endif
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={{B7A1F3C2-5D1E-4C7A-9F0B-7EC4A1A00001}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=TECHNIA
DefaultDirName={autopf}\TECHNIA
DefaultGroupName=TECHNIA
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=TECHNIA-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#AppExe}
PrivilegesRequired=admin
CloseApplications=yes
RestartApplications=no
#ifexist "..\windows\runner\resources\app_icon.ico"
SetupIconFile=..\windows\runner\resources\app_icon.ico
#endif

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
#ifexist "redist\vc_redist.x64.exe"
Source: "redist\vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall
#endif

[Icons]
Name: "{group}\TECHNIA"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\TECHNIA"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
#ifexist "redist\vc_redist.x64.exe"
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Installing Microsoft Visual C++ runtime..."; Check: NeedsVCRedist; Flags: waituntilterminated
#endif
; No "skipifsilent": the in-app updater runs this installer silently and the app must reopen by itself.
Filename: "{app}\{#AppExe}"; Description: "Launch TECHNIA"; Flags: nowait postinstall runasoriginaluser

; Customer data lives in %APPDATA%\...\technia.db and is intentionally NOT removed on uninstall.

[Code]
// True when the Visual C++ 2015-2022 x64 runtime is not installed system-wide.
// (The needed DLLs are also copied next to the exe, so this is just a safety net.)
function NeedsVCRedist: Boolean;
var Installed: Cardinal;
begin
  Result := True;
  if RegQueryDWordValue(HKLM64, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) then
    Result := (Installed <> 1);
end;
