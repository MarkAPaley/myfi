unit uWait;

{ The hourglass while the main thread is busy.

  BeginWait shows it at once: on GTK a new pointer otherwise reaches the
  screen only when the main loop next runs, which is after the work is done.
  It does this without handling events, so a click made meanwhile cannot
  start something else halfway through.

  Calls nest: the pointer goes back only at the outermost EndWait, to what
  it was before the first BeginWait. Always pair them with try/finally. }

{$mode objfpc}{$H+}

interface

uses
  Controls;

procedure BeginWait;
procedure EndWait;

{ Paints AControl now, while the hourglass is up (a status line, say). }
procedure PaintNow(AControl: TControl);

implementation

uses
  Forms {$IFDEF LCLGTK2}, gdk2{$ENDIF};

var
  Depth: Integer = 0;
  Saved: TCursor = crDefault;

procedure Flush;
begin
  {$IFDEF LCLGTK2}
  gdk_flush;
  {$ENDIF}
end;

procedure BeginWait;
begin
  if Depth = 0 then
  begin
    Saved := Screen.Cursor;
    Screen.Cursor := crHourGlass;
    Flush;
  end;
  Inc(Depth);
end;

procedure EndWait;
begin
  if Depth = 0 then Exit;
  Dec(Depth);
  if Depth = 0 then
    Screen.Cursor := Saved;
end;

procedure PaintNow(AControl: TControl);
begin
  AControl.Repaint;
  Flush;
end;

end.
