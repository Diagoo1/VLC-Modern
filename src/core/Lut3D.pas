unit Lut3D;

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Math;

type
  TLutRGB = record
    R, G, B: Single;
  end;

  TLut3DProfile = record
    Title: string;
    Size: Integer;
    EntryCount: Integer;
    Contrast: Single;
    Brightness: Single;
    Gamma: Single;
    Saturation: Single;
    Hue: Single;
    LatticeRGBA: TArray<Single>;
    class function LoadFromCube(const AFilePath: string; out AProfile: TLut3DProfile; out AError: string): Boolean; static;
  end;

implementation

class function TLut3DProfile.LoadFromCube(const AFilePath: string; out AProfile: TLut3DProfile; out AError: string): Boolean;
var
  Input: TFileStream; Reader: TStreamReader;
  I, N, Count, ExpectedCount, MidIdx, RIdx, GIdx, BIdx: Integer;
  DomainMinSeen, DomainMaxSeen: Boolean;
  Line, UpperLine: string;
  Parts: TArray<string>;
  Entries: TArray<TLutRGB>;
  FS: TFormatSettings;
  ValR, ValG, ValB: Single;
  BlackLuma, WhiteLuma, MidLuma, PrimSat,AvgPrimSat: Single;
  RedCorner, GreenCorner, BlueCorner: TLutRGB;
begin
  Result := False;
  AError := '';
  AProfile := Default(TLut3DProfile);
  AProfile.Contrast := 1.0;
  AProfile.Brightness := 1.0;
  AProfile.Gamma := 1.0;
  AProfile.Saturation := 1.0;
  AProfile.Hue := 0.0;

  if not TFile.Exists(AFilePath) then
  begin
    AError := '3D LUT file not found';
    Exit;
  end;

  FS := TFormatSettings.Invariant;
  Input := nil; Reader := nil;
  try
  try
    Input := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyWrite);
    if (Input.Size <= 0) or (Input.Size > 16 * 1024 * 1024) then
    begin AError := '3D LUT must be at most 16 MiB'; Exit; end;
    Reader := TStreamReader.Create(Input, TEncoding.UTF8, True, 8192);
    N := 0; Count := 0; ExpectedCount := 0;
    DomainMinSeen := False; DomainMaxSeen := False;
    while not Reader.EndOfStream do
    begin
      Line := Trim(Reader.ReadLine);
      if Length(Line) > 1024 then
      begin AError := '3D LUT contains an oversized line'; Exit; end;
      if (Line = '') or Line.StartsWith('#') then Continue;
      // Inline comments have no meaning inside TITLE, which is handled first.
      UpperLine := UpperCase(Line);
      if UpperLine.StartsWith('TITLE ') then
      begin
        if (Count <> 0) or (AProfile.Title <> '') then
        begin AError := 'Repeated or misplaced LUT title'; Exit; end;
        AProfile.Title := Trim(Copy(Line, 6, MaxInt)).DeQuotedString('"');
        if Length(AProfile.Title) > 256 then
        begin AError := '3D LUT title is too long'; Exit; end;
        Continue;
      end;
      I := Pos('#', Line);
      if I > 0 then Line := Trim(Copy(Line, 1, I - 1));
      Parts := Line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
      if Length(Parts) = 0 then Continue;
      if SameText(Parts[0], 'LUT_3D_SIZE') then
      begin
        if (N <> 0) or (Length(Parts) <> 2) or not TryStrToInt(Parts[1], N) or
           (N < 2) or (N > 65) then
        begin AError := 'LUT_3D_SIZE must occur once and be between 2 and 65'; Exit; end;
        AProfile.Size := N;
        ExpectedCount := N * N * N;
        // Allocate exactly once; no O(n²) sequence of per-entry reallocations.
        SetLength(Entries, ExpectedCount);
        SetLength(AProfile.LatticeRGBA, ExpectedCount * 4);
        Continue;
      end;
      if SameText(Parts[0], 'LUT_1D_SIZE') then
      begin AError := 'Combined 1D/3D LUTs are not supported by the SDR effect path'; Exit; end;
      if SameText(Parts[0], 'DOMAIN_MIN') or SameText(Parts[0], 'DOMAIN_MAX') then
      begin
        if (Count <> 0) or (Length(Parts) <> 4) or
           not TryStrToFloat(Parts[1], ValR, FS) or
           not TryStrToFloat(Parts[2], ValG, FS) or
           not TryStrToFloat(Parts[3], ValB, FS) or
           IsNan(ValR) or IsInfinite(ValR) or IsNan(ValG) or IsInfinite(ValG) or
           IsNan(ValB) or IsInfinite(ValB) then
        begin AError := 'Invalid LUT input domain'; Exit; end;
        if SameText(Parts[0], 'DOMAIN_MIN') then
        begin
          if DomainMinSeen or (ValR <> 0) or (ValG <> 0) or (ValB <> 0) then
          begin AError := 'SDR LUT input domain must start at 0,0,0'; Exit; end;
          DomainMinSeen := True;
        end
        else
        begin
          if DomainMaxSeen or (ValR <> 1) or (ValG <> 1) or (ValB <> 1) then
          begin AError := 'SDR LUT input domain must end at 1,1,1'; Exit; end;
          DomainMaxSeen := True;
        end;
        Continue;
      end;
      if (N = 0) or (Count >= ExpectedCount) or (Length(Parts) <> 3) or
         not TryStrToFloat(Parts[0], ValR, FS) or
         not TryStrToFloat(Parts[1], ValG, FS) or
         not TryStrToFloat(Parts[2], ValB, FS) or
         IsNan(ValR) or IsInfinite(ValR) or IsNan(ValG) or IsInfinite(ValG) or
         IsNan(ValB) or IsInfinite(ValB) then
      begin AError := 'Invalid, excess or unsupported 3D LUT data'; Exit; end;
      if (ValR < 0) or (ValR > 1) or (ValG < 0) or (ValG > 1) or (ValB < 0) or (ValB > 1) then
      begin AError := 'This SDR LUT path requires output values between 0 and 1'; Exit; end;
      Entries[Count].R := ValR; Entries[Count].G := ValG; Entries[Count].B := ValB;
      AProfile.LatticeRGBA[Count * 4 + 0] := ValR;
      AProfile.LatticeRGBA[Count * 4 + 1] := ValG;
      AProfile.LatticeRGBA[Count * 4 + 2] := ValB;
      AProfile.LatticeRGBA[Count * 4 + 3] := 1;
      Inc(Count);
    end;
    if (N < 2) or (Count <> ExpectedCount) then
    begin AError := Format('Incomplete .cube data: expected %d entries, found %d', [ExpectedCount, Count]); Exit; end;
    AProfile.EntryCount := Count;
    if AProfile.Title = '' then
      AProfile.Title := TPath.GetFileNameWithoutExtension(AFilePath);

    // .cube indexing: R changes fastest, then G, then B: idx = r + N * (g + N * b)
    BlackLuma := 0.2126 * Entries[0].R + 0.7152 * Entries[0].G + 0.0722 * Entries[0].B;
    WhiteLuma := 0.2126 * Entries[ExpectedCount - 1].R + 0.7152 * Entries[ExpectedCount - 1].G + 0.0722 * Entries[ExpectedCount - 1].B;
    MidIdx := (N div 2) + N * ((N div 2) + N * (N div 2));
    MidLuma := 0.2126 * Entries[MidIdx].R + 0.7152 * Entries[MidIdx].G + 0.0722 * Entries[MidIdx].B;

    // Contrast from black-to-white span, Brightness from black lift + white peak
    AProfile.Contrast := EnsureRange(WhiteLuma - BlackLuma, 0.4, 1.8);
    AProfile.Brightness := EnsureRange(1.0 + (BlackLuma * 0.5) + ((WhiteLuma - 1.0) * 0.3), 0.5, 1.5);

    // Gamma curve from midtone response
    if (MidLuma > 0.05) and (MidLuma < 0.95) then
      AProfile.Gamma := EnsureRange(Ln(0.5) / Ln(MidLuma), 0.5, 2.0)
    else
      AProfile.Gamma := 1.0;

    // Saturation from primary R, G, B corner chroma spread
    RIdx := (N - 1);
    GIdx := N * (N - 1);
    BIdx := N * N * (N - 1);
    RedCorner := Entries[RIdx];
    GreenCorner := Entries[GIdx];
    BlueCorner := Entries[BIdx];

    PrimSat :=
      (MaxValue([RedCorner.R, RedCorner.G, RedCorner.B]) - MinValue([RedCorner.R, RedCorner.G, RedCorner.B])) +
      (MaxValue([GreenCorner.R, GreenCorner.G, GreenCorner.B]) - MinValue([GreenCorner.R, GreenCorner.G, GreenCorner.B])) +
      (MaxValue([BlueCorner.R, BlueCorner.G, BlueCorner.B]) - MinValue([BlueCorner.R, BlueCorner.G, BlueCorner.B]));
    AvgPrimSat := PrimSat / 3.0;
    AProfile.Saturation := EnsureRange(AvgPrimSat, 0.0, 2.2);

    // Subtle warm/cool hue shift from mid-gray tint
    AProfile.Hue := EnsureRange((Entries[MidIdx].R - Entries[MidIdx].B) * 35.0, -45.0, 45.0);

    Result := True;
  except
    AError := 'The 3D LUT could not be read';
    Result := False;
  end;
  finally
    Reader.Free;
    Input.Free;
    if not Result then AProfile := Default(TLut3DProfile);
  end;
end;

end.
