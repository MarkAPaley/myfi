unit uMenuItems;

{ Menu items with room around their text.

  On Windows the LCL draws every menu item itself and makes each row only
  one pixel taller than its text, so the highlight bar hugs the caption
  and looks clipped at the bottom. NewMenuItem gives each row a few more
  pixels (scaled to the screen's DPI), closer to Windows' own menus. The
  other widgetsets draw native menus and are left alone. }

{$mode objfpc}{$H+}

interface

uses
  Classes, Menus;

{ A menu item owned by AOwner, with the taller rows on Windows. }
function NewMenuItem(AOwner: TComponent): TMenuItem;

implementation

{$IFDEF WINDOWS}
uses
  Graphics, Forms, LCLType;

type
  TMenuPadder = class
    procedure MeasureItem(Sender: TObject; ACanvas: TCanvas;
      var AWidth, AHeight: Integer);
  end;

var
  Padder: TMenuPadder;

procedure TMenuPadder.MeasureItem(Sender: TObject; ACanvas: TCanvas;
  var AWidth, AHeight: Integer);
begin
  // Separators keep their own height.
  if not TMenuItem(Sender).IsLine then
    Inc(AHeight, MulDiv(4, Screen.PixelsPerInch, 96));
end;
{$ENDIF}

function NewMenuItem(AOwner: TComponent): TMenuItem;
begin
  Result := TMenuItem.Create(AOwner);
  {$IFDEF WINDOWS}
  Result.OnMeasureItem := @Padder.MeasureItem;
  {$ENDIF}
end;

{$IFDEF WINDOWS}
initialization
  Padder := TMenuPadder.Create;

finalization
  Padder.Free;
{$ENDIF}
end.
