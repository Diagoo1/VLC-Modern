unit EmbeddedArt;

// Reads the cover picture embedded in a local audio file (ID3v2 APIC/PIC in MP3,
// FLAC PICTURE block, MP4/M4A 'covr') and caches it as an image file.
// LibVLC 3 only reports such covers as "attachment://..." which can't be loaded,
// so the audio card and the mini player use this instead. Reads at most 16 MB of
// the file header, never touches network paths (callers gate that).

interface

function ExtractEmbeddedArt(const MediaFile: string): string; // '' when none

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Math, System.Hash, System.IOUtils;

const
  MAX_SCAN = 16 * 1024 * 1024;

function BE32(const B: TBytes; P: Integer): Cardinal;
begin
  Result := (Cardinal(B[P]) shl 24) or (Cardinal(B[P + 1]) shl 16) or (Cardinal(B[P + 2]) shl 8) or B[P + 3];
end;

function SyncSafe(const B: TBytes; P: Integer): Cardinal;
begin
  Result := ((B[P] and $7F) shl 21) or ((B[P + 1] and $7F) shl 14) or ((B[P + 2] and $7F) shl 7) or (B[P + 3] and $7F);
end;

function ImageExt(const B: TBytes; P, Len: Integer): string;
begin
  Result := '';
  if Len < 8 then Exit;
  if (B[P] = $FF) and (B[P + 1] = $D8) then Result := '.jpg'
  else if (B[P] = $89) and (B[P + 1] = Ord('P')) and (B[P + 2] = Ord('N')) and (B[P + 3] = Ord('G')) then Result := '.png'
  else if (B[P] = Ord('G')) and (B[P + 1] = Ord('I')) and (B[P + 2] = Ord('F')) then Result := '.gif'
  else if (B[P] = Ord('B')) and (B[P + 1] = Ord('M')) then Result := '.bmp';
end;

// Locate the picture bytes; returns False when the file has none.
function FindPicture(const B: TBytes; out Start, Len: Integer): Boolean;

  function SkipText(P, Limit: Integer; Wide: Boolean): Integer; // past a 0-terminated string
  begin
    Result := P;
    if Wide then
    begin
      while (Result + 1 < Limit) and not ((B[Result] = 0) and (B[Result + 1] = 0)) do Inc(Result, 2);
      Inc(Result, 2);
    end
    else
    begin
      while (Result < Limit) and (B[Result] <> 0) do Inc(Result);
      Inc(Result);
    end;
  end;

  function FromID3: Boolean;
  begin
    Result := False;
    if (Length(B) < 10) or (B[0] <> Ord('I')) or (B[1] <> Ord('D')) or (B[2] <> Ord('3')) then Exit;
    var Ver := B[3];
    var TagEnd := Integer(Min(Int64(10) + SyncSafe(B, 6), Int64(Length(B))));
    var P := 10;
    if (Ver >= 3) and ((B[5] and $40) <> 0) and (P + 4 <= TagEnd) then // extended header
      if Ver = 4 then Inc(P, SyncSafe(B, P)) else Inc(P, 4 + Integer(BE32(B, P)));
    var Best := -1; var BestLen := 0;
    while P + 10 <= TagEnd do
    begin
      var Id, Size, HdrLen: Integer;
      if Ver = 2 then
      begin
        if B[P] = 0 then Break;
        Id := (B[P] shl 16) or (B[P + 1] shl 8) or B[P + 2];
        Size := (B[P + 3] shl 16) or (B[P + 4] shl 8) or B[P + 5];
        HdrLen := 6;
      end
      else
      begin
        if B[P] = 0 then Break;
        Id := Integer(BE32(B, P));
        if Ver = 4 then Size := SyncSafe(B, P + 4) else Size := Integer(BE32(B, P + 4));
        HdrLen := 10;
      end;
      var Body := P + HdrLen;
      if (Size <= 0) or (Body + Size > TagEnd) then Break;
      var IsPic := ((Ver = 2) and (Id = $504943)) or ((Ver >= 3) and (Cardinal(Id) = $41504943)); // PIC / APIC
      if IsPic then
      begin
        var Q := Body;
        var Enc := B[Q]; Inc(Q);
        if Ver = 2 then Inc(Q, 3) else Q := SkipText(Q, Body + Size, False); // format / MIME
        var PicType := B[Q]; Inc(Q);
        Q := SkipText(Q, Body + Size, Enc in [1, 2]);
        var L := Body + Size - Q;
        if (L > 0) and (ImageExt(B, Q, L) <> '') and ((Best < 0) or (PicType = 3)) then
        begin
          Best := Q; BestLen := L; // front cover (type 3) wins
          if PicType = 3 then Break;
        end;
      end;
      P := Body + Size;
    end;
    if Best >= 0 then begin Start := Best; Len := BestLen; Result := True; end;
  end;

  function FromFLAC: Boolean;
  begin
    Result := False;
    var P := 0;
    if (Length(B) > 10) and (B[0] = Ord('I')) and (B[1] = Ord('D')) and (B[2] = Ord('3')) then P := 10 + Integer(SyncSafe(B, 6));
    if (P + 4 > Length(B)) or (B[P] <> Ord('f')) or (B[P + 1] <> Ord('L')) or (B[P + 2] <> Ord('a')) or (B[P + 3] <> Ord('C')) then Exit;
    Inc(P, 4);
    while P + 4 <= Length(B) do
    begin
      var Last := (B[P] and $80) <> 0;
      var Typ := B[P] and $7F;
      var Size := (B[P + 1] shl 16) or (B[P + 2] shl 8) or B[P + 3];
      var Body := P + 4;
      if Body + Size > Length(B) then Exit;
      if Typ = 6 then
      begin
        var Q := Body + 4;
        Q := Q + 4 + Integer(BE32(B, Q));   // MIME
        Q := Q + 4 + Integer(BE32(B, Q));   // description
        Inc(Q, 16);                          // width, height, depth, colours
        var L := Integer(BE32(B, Q)); Inc(Q, 4);
        if (L > 0) and (Q + L <= Body + Size) and (ImageExt(B, Q, L) <> '') then
        begin Start := Q; Len := L; Exit(True); end;
      end;
      if Last then Exit;
      P := Body + Size;
    end;
  end;

  function FromMP4(P, Limit: Integer): Boolean; // walks moov/udta/meta/ilst/covr/data
  begin
    Result := False;
    while P + 8 <= Limit do
    begin
      var Size := Int64(BE32(B, P));
      var Typ := BE32(B, P + 4);
      var Hdr := 8;
      if Size = 1 then Exit; // 64-bit atoms only for mdat; nothing we need lives there
      if Size = 0 then Size := Limit - P;
      if (Size < 8) or (P + Size > Limit) then Exit;
      var Body := P + Hdr;
      case Typ of
        $6D6F6F76, $75647461, $696C7374: // moov udta ilst
          if FromMP4(Body, P + Integer(Size)) then Exit(True);
        $6D657461: // meta (full box: 4 bytes version/flags)
          if FromMP4(Body + 4, P + Integer(Size)) then Exit(True);
        $636F7672: // covr -> data
          if (Body + 16 <= P + Size) and (BE32(B, Body + 4) = $64617461) then
          begin
            var L := Integer(BE32(B, Body)) - 16;
            if (L > 0) and (ImageExt(B, Body + 16, L) <> '') then
            begin Start := Body + 16; Len := L; Exit(True); end;
          end;
      end;
      P := P + Integer(Size);
    end;
  end;

begin
  Start := 0; Len := 0;
  try
    Result := FromID3 or FromFLAC or FromMP4(0, Length(B));
  except
    Result := False; // malformed tags: just no cover
  end;
end;

function ExtractEmbeddedArt(const MediaFile: string): string;
begin
  Result := '';
  try
    if not FileExists(MediaFile) then Exit;
    var Dir := TPath.Combine(TPath.GetTempPath, 'VLCModern\art');
    var Key := THashMD5.GetHashString(LowerCase(MediaFile) + '|' + IntToStr(TFile.GetSize(MediaFile)) + '|' +
      FloatToStr(TFile.GetLastWriteTime(MediaFile)));
    for var Ext in ['.jpg', '.png', '.gif', '.bmp'] do
      if FileExists(TPath.Combine(Dir, Key + Ext)) then Exit(TPath.Combine(Dir, Key + Ext));
    if FileExists(TPath.Combine(Dir, Key + '.none')) then Exit;
    var B: TBytes;
    var FS := TFileStream.Create(MediaFile, fmOpenRead or fmShareDenyNone);
    try
      SetLength(B, Integer(Min(FS.Size, Int64(MAX_SCAN))));
      if Length(B) > 0 then FS.ReadBuffer(B[0], Length(B));
    finally FS.Free; end;
    ForceDirectories(Dir);
    var S, L: Integer;
    if not FindPicture(B, S, L) then
    begin
      TFile.WriteAllText(TPath.Combine(Dir, Key + '.none'), ''); // remember: no cover
      Exit;
    end;
    Result := TPath.Combine(Dir, Key + ImageExt(B, S, L));
    var Out := TFileStream.Create(Result, fmCreate);
    try Out.WriteBuffer(B[S], L); finally Out.Free; end;
  except
    Result := '';
  end;
end;

end.
