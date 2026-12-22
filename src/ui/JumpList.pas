unit JumpList;

// Taskbar jump list (Windows 7+): a "Recent" category with the player's own
// recent local files. URLs and provider streams are never listed (tokens).
// Each entry is a shell link to VLCModern.exe "<file>", so a click reaches the
// running player through the single-instance forwarder. Errors are ignored.

interface

procedure UpdatePlayerJumpList(const Files: array of string; const CategoryTitle: string);

implementation

uses Winapi.Windows, Winapi.ActiveX, Winapi.ShlObj, Winapi.ObjectArray, Winapi.PropSys,
  Winapi.PropKey, System.SysUtils, System.Win.ComObj;

procedure UpdatePlayerJumpList(const Files: array of string; const CategoryTitle: string);
var
  List: ICustomDestinationList;
  Removed: IObjectArray;
  Items: IObjectCollection;
  MaxSlots: UINT;
  Link: IShellLinkW;
  Store: IPropertyStore;
  Title: TPropVariant;
begin
  if not CheckWin32Version(6, 1) then Exit;
  try
    var Init := Succeeded(CoInitializeEx(nil, COINIT_APARTMENTTHREADED));
    try
      List := CreateComObject(CLSID_DestinationList) as ICustomDestinationList;
      if Failed(List.BeginList(MaxSlots, IObjectArray, Removed)) then Exit;
      Items := CreateComObject(CLSID_EnumerableObjectCollection) as IObjectCollection;
      var Count := 0;
      for var Path in Files do
      begin
        if (Count >= Integer(MaxSlots)) or (Count >= 10) then Break;
        if (Path = '') or Path.Contains('://') or Path.StartsWith('\') or not FileExists(Path) then Continue; // no URLs, no network shares (slow)
        Link := CreateComObject(CLSID_ShellLink) as IShellLinkW;
        Link.SetPath(PChar(ParamStr(0)));
        Link.SetArguments(PChar('"' + Path + '"'));
        Link.SetIconLocation(PChar(ParamStr(0)), 0);
        Link.SetDescription(PChar(Path));
        Store := Link as IPropertyStore;
        if Succeeded(InitPropVariantFromString(PChar(ExtractFileName(Path)), Title)) then
        try
          Store.SetValue(PKEY_Title, Title);
          Store.Commit;
        finally PropVariantClear(Title); end;
        Items.AddObject(Link);
        Inc(Count);
      end;
      if Count > 0 then List.AppendCategory(PChar(CategoryTitle), Items as IObjectArray);
      List.CommitList; // an empty commit clears the list (Clear Recent Media)
    finally
      if Init then CoUninitialize;
    end;
  except
    // Jump lists are cosmetic; never disturb playback.
  end;
end;

end.
