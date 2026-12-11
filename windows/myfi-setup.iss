; Inno Setup script for the myfi Windows installer.
;
; Built by bundleme.sh (Inno Setup's ISCC.exe under Wine), which passes:
;   /DMyfiVersion=<version>   AppVersion from src/umain.pas
;   /DMyfiArch=win64|win32    which build this installer is for
;   /DMyfiBin=<folder>        bin\<target>, holding myfi.exe
;   /DMyfiRoot=<folder>       the top of the repository: LICENSE, README.md,
;                             myfi.ico
; and /O, /F for the output folder and file name.
;
; Installs for the current user by default (no administrator rights needed);
; the first page offers installing for all users instead. myfi keeps its
; settings in %LOCALAPPDATA%\myfi, which uninstalling leaves alone.

#ifndef MyfiVersion
  #error MyfiVersion is not defined (run this through bundleme.sh)
#endif
#ifndef MyfiArch
  #define MyfiArch "win64"
#endif
#ifndef MyfiBin
  #error MyfiBin is not defined (run this through bundleme.sh)
#endif
#ifndef MyfiRoot
  #error MyfiRoot is not defined (run this through bundleme.sh)
#endif

[Setup]
; Never change AppId: it is how a newer installer finds the older install.
AppId={{259F8A82-AF8C-426F-B160-14EB3A4EAEDC}
AppName=myfi
AppVersion={#MyfiVersion}
AppVerName=myfi {#MyfiVersion}
AppPublisher=Mark A Paley Software
VersionInfoVersion={#MyfiVersion}
VersionInfoProductName=myfi
VersionInfoDescription=myfi setup
DefaultDirName={autopf}\myfi
DefaultGroupName=myfi
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
LicenseFile={#MyfiRoot}\LICENSE
SetupIconFile={#MyfiRoot}\myfi.ico
UninstallDisplayIcon={app}\myfi.exe
UninstallDisplayName=myfi {#MyfiVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
#if MyfiArch == "win64"
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#MyfiBin}\myfi.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyfiRoot}\LICENSE"; DestDir: "{app}\docs"; DestName: "LICENSE.txt"
Source: "{#MyfiRoot}\README.md"; DestDir: "{app}\docs"

[Icons]
Name: "{autoprograms}\myfi"; Filename: "{app}\myfi.exe"
Name: "{autodesktop}\myfi"; Filename: "{app}\myfi.exe"; Tasks: desktopicon; Check: NoShortcutOnOtherDesktop

[Run]
Filename: "{app}\myfi.exe"; Description: "{cm:LaunchProgram,myfi}"; Flags: nowait postinstall skipifsilent

[Code]
{ The desktop shortcut goes on the desktop of this kind of install: the
  user's own, or the one every user shares (installing for everyone).
  Windows shows the two desktops as one, so a myfi shortcut already on the
  other one (made by myfi itself, or by an install of the other kind) would
  show twice; then none is made. One on the same desktop is simply
  replaced. }
function NoShortcutOnOtherDesktop: Boolean;
var
  Other: string;
begin
  if IsAdminInstallMode then
    Other := ExpandConstant('{userdesktop}')
  else
    Other := ExpandConstant('{commondesktop}');
  Result := not FileExists(AddBackslash(Other) + 'myfi.lnk');
end;
