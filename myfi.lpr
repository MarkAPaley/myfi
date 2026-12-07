program myfi;

{ myfi - my file manager. A personal, dual-pane, Detail-view file browser
  for Ubuntu, built with Lazarus / Free Pascal. }

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  uUtils, uHash, uSettings, uFileItems, uEmptyDirs, uJobs, uBookmarks,
  uDialogs, uArchive, uProperties, uFilePane, uMain;

{$R *.res}

begin
  RequireDerivedFormResource := False;
  Application.Title := 'myfi';
  Application.Scaled := False;   // layout is computed from font metrics
  Application.Initialize;
  Settings := TMyfiSettings.Create;
  try
    Settings.Load;
    Application.CreateForm(TMainForm, MainForm);
    Application.Run;
  finally
    FreeAndNil(Settings);
  end;
end.
