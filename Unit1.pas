unit Unit1;

{ Leafpad - a small Notepad++-style editor for Delphi FMX.
  Everything (menu, new tabs, memos) is created in code, so the .fmx only needs
  what you already have: StyleBook1, TabControl1 > TabItem1 > Memo1, MainMenu1 > MenuItem1. }

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes, System.Variants,
  FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Dialogs,
  FMX.Controls.Presentation, FMX.StdCtrls, FMX.Memo.Types, FMX.ScrollBox,
  FMX.Memo, FMX.TabControl, FMX.Menus, System.Win.Registry, Winapi.Windows, Winapi.ShlObj;

type
  { One "leaf" = one tab + its memo + its file state }
  TLeaf = class
    Tab: TTabItem;
    Memo: TMemo;
    FileName: string;      // '' = never saved
    DefaultName: string;   // 'Leaf_1', 'Leaf_2', ...
    Modified: Boolean;
    function DisplayName: string;
  end;

  TForm1 = class(TForm)
    TabControl1: TTabControl;
    TabItem1: TTabItem;
    Memo1: TMemo;
    MainMenu1: TMainMenu;
    MenuItem1: TMenuItem;
    StyleBook1: TStyleBook;
  private
    FCounter: Integer;
    FFontSize: Single;
    FWordWrap: Boolean;
    FLoading: Boolean;
    FWrapItem: TMenuItem;

    procedure miRegister(Sender: TObject);
    function AddItem(AParent: TFmxObject; const AText, AShortCut: string;
      AHandler: TNotifyEvent): TMenuItem;
    procedure BuildMenu;

    function SetupLeaf(ATab: TTabItem; AMemo: TMemo): TLeaf;
    function NewLeaf: TLeaf;
    function CurrentLeaf: TLeaf;
    function LeafOf(AIndex: Integer): TLeaf;
    function FindLeaf(const AFile: string): TLeaf;
    procedure UpdateTitle(ALeaf: TLeaf);

    procedure OpenFile(const AFile: string);
    function SaveLeaf(ALeaf: TLeaf; ASaveAs: Boolean): Boolean;
    function ConfirmSave(ALeaf: TLeaf): Boolean;
    procedure CloseLeaf(ALeaf: TLeaf);

    procedure ApplyFont;
    procedure ApplyWrap;

    // event handlers (all assigned in code)
    procedure MemoChange(Sender: TObject);
    procedure TabChange(Sender: TObject);
    procedure miNew(Sender: TObject);
    procedure miOpen(Sender: TObject);
    procedure miSave(Sender: TObject);
    procedure miSaveAs(Sender: TObject);
    procedure miSaveAll(Sender: TObject);
    procedure miCloseTab(Sender: TObject);
    procedure miExit(Sender: TObject);
    procedure miUndo(Sender: TObject);
    procedure miCut(Sender: TObject);
    procedure miCopy(Sender: TObject);
    procedure miPaste(Sender: TObject);
    procedure miSelectAll(Sender: TObject);
    procedure miWrap(Sender: TObject);
    procedure miZoomIn(Sender: TObject);
    procedure miZoomOut(Sender: TObject);
    procedure miZoomReset(Sender: TObject);
  public
    procedure AfterConstruction; override;
    destructor Destroy; override;
    function CloseQuery: Boolean; override;
    procedure MouseWheel(Shift: TShiftState; WheelDelta: Integer;
      var Handled: Boolean); override;
  end;

var
  Form1: TForm1;

implementation

{$R *.fmx}

type
  TMemoAccess = class(TMemo);

const
  DEFAULT_FONT_SIZE = 16;   // change this to whatever looks right
  FILE_FILTER1 = '...';      // keep your existing lineconst
  FILE_FILTER = 'Text files (*.txt)|*.txt|Pascal (*.pas;*.dpr)|*.pas;*.dpr|All files (*.*)|*.*';

{ TLeaf }

function TLeaf.DisplayName: string;
begin
  if FileName <> '' then
    Result := ExtractFileName(FileName)
  else
    Result := DefaultName;
end;



{ ---------- startup / shutdown ---------- }

procedure TForm1.AfterConstruction;
begin
  inherited;
  FCounter := 1;
  FFontSize := 16;
  FWordWrap := False;

  BuildMenu;
  TabControl1.OnChange := TabChange;

  // adopt the tab + memo you already placed in the designer as the first leaf
  SetupLeaf(TabItem1, Memo1).DefaultName := 'Leaf_1';

    for var  I := 1 to ParamCount do
    if FileExists(ParamStr(I)) then
      OpenFile(ParamStr(I));

  UpdateTitle(CurrentLeaf);
end;

destructor TForm1.Destroy;
var
  I: Integer;
begin
  for I := TabControl1.TabCount - 1 downto 0 do
    LeafOf(I).Free;
  inherited;
end;

function TForm1.CloseQuery: Boolean;
var
  I: Integer;
begin
  Result := inherited CloseQuery;
  if not Result then Exit;
  // ask about every unsaved tab; Cancel on any of them aborts the close
  for I := 0 to TabControl1.TabCount - 1 do
    if not ConfirmSave(LeafOf(I)) then
      Exit(False);
end;

procedure TForm1.miRegister(Sender: TObject);
const
  PROG_ID = 'Leafpad.TextFile';
  EXTS: array[0..10] of string = ('.txt', '.ini', '.log', '.cfg', '.inf',
    '.pas', '.dpr', '.md', '.json', '.xml', '.csv');
var
  Reg: TRegistry;
  Exe, Ext: string;
begin
  Exe := ParamStr(0);
  Reg := TRegistry.Create(KEY_WRITE);
  try
    Reg.RootKey := HKEY_CURRENT_USER;   // per-user, no admin rights needed

    // our "file type"
    if Reg.OpenKey('Software\Classes\' + PROG_ID, True) then
    begin
      Reg.WriteString('', 'Text file (Leafpad)');
      Reg.CloseKey;
    end;
    if Reg.OpenKey('Software\Classes\' + PROG_ID + '\DefaultIcon', True) then
    begin
      Reg.WriteString('', '"' + Exe + '",0');
      Reg.CloseKey;
    end;
    if Reg.OpenKey('Software\Classes\' + PROG_ID + '\shell\open\command', True) then
    begin
      Reg.WriteString('', '"' + Exe + '" "%1"');
      Reg.CloseKey;
    end;

    // make it show up in "Open with" list
    if Reg.OpenKey('Software\Classes\Applications\' + ExtractFileName(Exe) +
      '\shell\open\command', True) then
    begin
      Reg.WriteString('', '"' + Exe + '" "%1"');
      Reg.CloseKey;
    end;

    // offer it for every extension
    for Ext in EXTS do
      if Reg.OpenKey('Software\Classes\' + Ext + '\OpenWithProgids', True) then
      begin
        Reg.WriteString(PROG_ID, '');
        Reg.CloseKey;
      end;
  finally
    Reg.Free;
  end;

  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nil, nil);
  ShowMessage('Leafpad is now registered for: ' + string.Join(' ', EXTS) +
    sLineBreak + sLineBreak +
    'To make it the default, right-click a file > Open with > Choose another app > ' +
    'Leafpad > Always.');
end;

{ ---------- menu ---------- }

function TForm1.AddItem(AParent: TFmxObject; const AText, AShortCut: string;
  AHandler: TNotifyEvent): TMenuItem;
begin
  Result := TMenuItem.Create(Self);
  Result.Text := AText;
  if AShortCut <> '' then
    Result.ShortCut := TextToShortCut(AShortCut);
  Result.OnClick := AHandler;
  Result.Parent := AParent;
end;

procedure TForm1.BuildMenu;
var
  Edit, View: TMenuItem;
begin
  // File  (re-uses the MenuItem1 you already have)
  MenuItem1.Text := '&File';
  AddItem(MenuItem1, '&New',          'Ctrl+N',       miNew);
  AddItem(MenuItem1, '&Open...',      'Ctrl+O',       miOpen);
  AddItem(MenuItem1, '&Save',         'Ctrl+S',       miSave);
  AddItem(MenuItem1, 'Save &As...',   'Ctrl+Shift+S', miSaveAs);
  AddItem(MenuItem1, 'Save A&ll',     'Ctrl+Alt+S',   miSaveAll);
  AddItem(MenuItem1, '-', '', nil);
  AddItem(MenuItem1, '&Close Tab',    'Ctrl+W',       miCloseTab);
  AddItem(MenuItem1, '-', '', nil);
  AddItem(MenuItem1, '&Register file types...', '', miRegister);
  AddItem(MenuItem1, '-', '', nil);
  AddItem(MenuItem1, 'E&xit', 'Ctrl+Q', miExit);

  // Edit  (Ctrl+Z/X/C/V/A are already handled by the memo itself)
  Edit := AddItem(MainMenu1, '&Edit', '', nil);
 // AddItem(Edit, '&Undo',       '', miUndo);
 // AddItem(Edit, '-', '', nil);
  AddItem(Edit, 'Cu&t',        '', miCut);
  AddItem(Edit, '&Copy',       '', miCopy);
  AddItem(Edit, '&Paste',      '', miPaste);
  AddItem(Edit, 'Select &All', '', miSelectAll);

  // View
  View := AddItem(MainMenu1, '&View', '', nil);
  FWrapItem := AddItem(View, '&Word Wrap', '', miWrap);
  FWrapItem.IsChecked := FWordWrap;
  AddItem(View, '-', '', nil);
  AddItem(View, 'Zoom &In',      '', miZoomIn);
  AddItem(View, 'Zoom &Out',     '', miZoomOut);
  AddItem(View, '&Reset Zoom',   '', miZoomReset);

end;

{ ---------- leaves (tabs) ---------- }

function TForm1.SetupLeaf(ATab: TTabItem; AMemo: TMemo): TLeaf;
begin
  Result := TLeaf.Create;
  Result.Tab := ATab;
  Result.Memo := AMemo;
  ATab.TagObject := Result;
  AMemo.TagObject := Result;

  ATab.AutoSize := True;

  // monospace font, our own size
  AMemo.StyledSettings := AMemo.StyledSettings -
    [TStyledSetting.Family, TStyledSetting.Size];
  AMemo.TextSettings.Font.Family := 'Consolas';
  AMemo.TextSettings.Font.Size := FFontSize;
  AMemo.WordWrap := FWordWrap;
  AMemo.OnChangeTracking := MemoChange;
end;

function TForm1.NewLeaf: TLeaf;
var
  Tab: TTabItem;
  Memo: TMemo;
begin
  Tab := TabControl1.Add;
  Memo := TMemo.Create(Tab);
  Memo.Parent := Tab;
  Memo.Align := TAlignLayout.Client;

  Result := SetupLeaf(Tab, Memo);
  Inc(FCounter);
  Result.DefaultName := 'Leaf_' + IntToStr(FCounter);
  UpdateTitle(Result);

  TabControl1.ActiveTab := Tab;
  if Memo.CanFocus then Memo.SetFocus;
end;

function TForm1.LeafOf(AIndex: Integer): TLeaf;
begin
  Result := TLeaf(TabControl1.Tabs[AIndex].TagObject);
end;

function TForm1.CurrentLeaf: TLeaf;
begin
  if (TabControl1.ActiveTab <> nil) and (TabControl1.ActiveTab.TagObject is TLeaf) then
    Result := TLeaf(TabControl1.ActiveTab.TagObject)
  else
    Result := nil;
end;

function TForm1.FindLeaf(const AFile: string): TLeaf;
var
  I: Integer;
begin
  for I := 0 to TabControl1.TabCount - 1 do
    if SameText(LeafOf(I).FileName, AFile) then
      Exit(LeafOf(I));
  Result := nil;
end;

procedure TForm1.UpdateTitle(ALeaf: TLeaf);
var
  S: string;
begin
  if ALeaf = nil then Exit;
  S := ALeaf.DisplayName;
  if ALeaf.Modified then S := S + ' *';
  ALeaf.Tab.Text := S;

  if ALeaf = CurrentLeaf then
  begin
    if ALeaf.FileName <> '' then
      Caption := ALeaf.FileName
    else
      Caption := ALeaf.DisplayName;
    if ALeaf.Modified then Caption := Caption + ' *';
    Caption := Caption + ' - Leafpad';
  end;
end;

procedure TForm1.MemoChange(Sender: TObject);
var
  L: TLeaf;
begin
  if FLoading then Exit;
  if (Sender is TMemo) and (TMemo(Sender).TagObject is TLeaf) then
  begin
    L := TLeaf(TMemo(Sender).TagObject);
    if not L.Modified then
    begin
      L.Modified := True;
      UpdateTitle(L);
    end;
  end;
end;

procedure TForm1.TabChange(Sender: TObject);
begin
  UpdateTitle(CurrentLeaf);
end;

{ ---------- file operations ---------- }

procedure TForm1.OpenFile(const AFile: string);
var
  L: TLeaf;
begin
  // already open? just jump to it
  L := FindLeaf(AFile);
  if L <> nil then
  begin
    TabControl1.ActiveTab := L.Tab;
    Exit;
  end;

  // re-use the single empty untouched tab instead of piling up tabs
  L := CurrentLeaf;
  if not ((TabControl1.TabCount = 1) and (L <> nil) and (L.FileName = '')
    and (not L.Modified) and (L.Memo.Lines.Count = 0)) then
    L := NewLeaf;

  FLoading := True;
  try
    try
      try
        L.Memo.Lines.LoadFromFile(AFile, TEncoding.UTF8);
      except
        on EEncodingError do   // not valid UTF-8 -> fall back to ANSI
          L.Memo.Lines.LoadFromFile(AFile, TEncoding.ANSI);
      end;
      L.Memo.GoToTextBegin;
      L.FileName := AFile;
      L.Modified := False;
    except
      on E: Exception do
      begin
        ShowMessage('Could not open "' + AFile + '":' + sLineBreak + E.Message);
        if (L.FileName = '') and (TabControl1.TabCount > 1) then
          CloseLeaf(L);
        Exit;
      end;
    end;
  finally
    FLoading := False;
  end;
  TabControl1.ActiveTab := L.Tab;
  UpdateTitle(L);
end;

function TForm1.SaveLeaf(ALeaf: TLeaf; ASaveAs: Boolean): Boolean;
var
  Dlg: TSaveDialog;
  Target: string;
  Enc: TEncoding;
begin
  Result := False;
  Target := ALeaf.FileName;

  if ASaveAs or (Target = '') then
  begin
    Dlg := TSaveDialog.Create(nil);
    try
      Dlg.Filter := FILE_FILTER;
      Dlg.DefaultExt := 'txt';
      Dlg.Options := Dlg.Options + [TOpenOption.ofOverwritePrompt];
      if Target <> '' then
        Dlg.FileName := Target
      else
        Dlg.FileName := ALeaf.DisplayName;
      if not Dlg.Execute then Exit;
      Target := Dlg.FileName;
    finally
      Dlg.Free;
    end;
  end;

  Enc := TUTF8Encoding.Create(False);   // UTF-8 without BOM
  try
    try
      ALeaf.Memo.Lines.SaveToFile(Target, Enc);
    except
      on E: Exception do
      begin
        ShowMessage('Could not save "' + Target + '":' + sLineBreak + E.Message);
        Exit;
      end;
    end;
  finally
    Enc.Free;
  end;

  ALeaf.FileName := Target;
  ALeaf.Modified := False;
  UpdateTitle(ALeaf);
  Result := True;
end;

{ True = OK to go on (saved, discarded or nothing to save); False = user cancelled }
function TForm1.ConfirmSave(ALeaf: TLeaf): Boolean;
begin
  Result := True;
  if not ALeaf.Modified then Exit;

  TabControl1.ActiveTab := ALeaf.Tab;   // show the user which tab we mean
  case MessageDlg('Save changes to "' + ALeaf.DisplayName + '"?',
    TMsgDlgType.mtConfirmation,
    [TMsgDlgBtn.mbYes, TMsgDlgBtn.mbNo, TMsgDlgBtn.mbCancel], 0) of
    mrYes:    Result := SaveLeaf(ALeaf, False);
    mrCancel: Result := False;
  end;
end;

procedure TForm1.CloseLeaf(ALeaf: TLeaf);
var
  Idx: Integer;
begin
  Idx := ALeaf.Tab.Index;
  if TabControl1.TabCount = 1 then
  begin
    // never leave the window without a tab: swap in a fresh empty one
    NewLeaf;
    Idx := ALeaf.Tab.Index;
  end
  else if TabControl1.ActiveTab = ALeaf.Tab then
  begin
    if Idx > 0 then
      TabControl1.ActiveTab := TabControl1.Tabs[Idx - 1]
    else
      TabControl1.ActiveTab := TabControl1.Tabs[Idx + 1];
  end;

  ALeaf.Tab.Free;   // also frees the memo (it is owned by the tab)
  ALeaf.Free;
  UpdateTitle(CurrentLeaf);
end;

{ ---------- font / wrap ---------- }

procedure TForm1.ApplyFont;
var
  I: Integer;
begin
  for I := 0 to TabControl1.TabCount - 1 do
    LeafOf(I).Memo.TextSettings.Font.Size := FFontSize;
end;

procedure TForm1.ApplyWrap;
var
  I: Integer;
begin
  for I := 0 to TabControl1.TabCount - 1 do
    LeafOf(I).Memo.WordWrap := FWordWrap;
end;

procedure TForm1.MouseWheel(Shift: TShiftState; WheelDelta: Integer;
  var Handled: Boolean);
begin
  // Ctrl + mouse wheel = zoom, like Notepad++
  if ssCtrl in Shift then
  begin
    if WheelDelta > 0 then miZoomIn(nil) else miZoomOut(nil);
    Handled := True;
  end
  else
    inherited;
end;

{ ---------- menu handlers ---------- }

procedure TForm1.miNew(Sender: TObject);
begin
  NewLeaf;
end;

procedure TForm1.miOpen(Sender: TObject);
var
  Dlg: TOpenDialog;
  F: string;
begin
  Dlg := TOpenDialog.Create(nil);
  try
    Dlg.Filter := FILE_FILTER;
    Dlg.Options := Dlg.Options + [TOpenOption.ofAllowMultiSelect, TOpenOption.ofFileMustExist];
    if Dlg.Execute then
      for F in Dlg.Files do
        OpenFile(F);
  finally
    Dlg.Free;
  end;
end;

procedure TForm1.miSave(Sender: TObject);
begin
  if CurrentLeaf <> nil then SaveLeaf(CurrentLeaf, False);
end;

procedure TForm1.miSaveAs(Sender: TObject);
begin
  if CurrentLeaf <> nil then SaveLeaf(CurrentLeaf, True);
end;

procedure TForm1.miSaveAll(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to TabControl1.TabCount - 1 do
    if LeafOf(I).Modified then
    begin
      TabControl1.ActiveTab := LeafOf(I).Tab;
      if not SaveLeaf(LeafOf(I), False) then Break;
    end;
end;

procedure TForm1.miCloseTab(Sender: TObject);
var
  L: TLeaf;
begin
  L := CurrentLeaf;
  if (L <> nil) and ConfirmSave(L) then
    CloseLeaf(L);
end;

procedure TForm1.miExit(Sender: TObject);
begin
  Close;   // goes through CloseQuery, so unsaved tabs are asked about
end;

procedure TForm1.miUndo(Sender: TObject);
var
  Key: Word;
  Ch: Char;
begin
  if CurrentLeaf = nil then Exit;
  Key := vkZ;
  Ch := 'z';
  TMemoAccess(CurrentLeaf.Memo).KeyDown(Key, Ch, [ssCtrl]);
end;

procedure TForm1.miCut(Sender: TObject);
begin
  if CurrentLeaf <> nil then CurrentLeaf.Memo.CutToClipboard;
end;

procedure TForm1.miCopy(Sender: TObject);
begin
  if CurrentLeaf <> nil then CurrentLeaf.Memo.CopyToClipboard;
end;

procedure TForm1.miPaste(Sender: TObject);
begin
  if CurrentLeaf <> nil then CurrentLeaf.Memo.PasteFromClipboard;
end;

procedure TForm1.miSelectAll(Sender: TObject);
begin
  if CurrentLeaf <> nil then CurrentLeaf.Memo.SelectAll;
end;

procedure TForm1.miWrap(Sender: TObject);
begin
  FWordWrap := not FWordWrap;
  FWrapItem.IsChecked := FWordWrap;
  ApplyWrap;
end;

procedure TForm1.miZoomIn(Sender: TObject);
begin
  if FFontSize < 72 then FFontSize := FFontSize + 1;
  ApplyFont;
end;

procedure TForm1.miZoomOut(Sender: TObject);
begin
  if FFontSize > 6 then FFontSize := FFontSize - 1;
  ApplyFont;
end;

procedure TForm1.miZoomReset(Sender: TObject);
begin
  FFontSize := 12;
  ApplyFont;
end;

end.
