unit AudioPolicy;

interface

uses System.SysUtils, PlayerSettings, AudioDeviceService;

type
  TAudioDeviceProfile = record
    Kind: TAudioDeviceKind;
    Volume: Integer;
    DelayUS: Int64;
    HasEqualizerBands: Boolean;
    EqualizerPreamp: Single;
    EqualizerBands: TArray<Single>;
    // Only audio members are persisted/applied. Video settings are never copied.
    Audio: TPlayerSettings;
  end;
  TAudioRouteAction = (araNone, araConfirmed, araRequestUnconfirmed, araFallbackToDefault);
  TAudioRouteState = record
  private
    FPreferredID, FObservedID: string;
    FRequestedAt, FMissingSince, FLastMissingGeneration: UInt64;
    FPending, FNoticeSent, FMissing, FFallbackActive, FFallbackAttempted: Boolean;
  public
    procedure Request(const DeviceID: string; NowTick: UInt64);
    function Observe(const Snapshot: TAudioDeviceSnapshot; const ActualID: string;
      ActualKnown, NativeEndpointIDs, Playing: Boolean; NowTick: UInt64): TAudioRouteAction;
    property PreferredID: string read FPreferredID;
    property ObservedID: string read FObservedID;
    property FallbackActive: Boolean read FFallbackActive;
  end;

function CaptureAudioDeviceProfile(const Settings: TPlayerSettings; Volume: Integer;
  DelayUS: Int64; Kind: TAudioDeviceKind): TAudioDeviceProfile;
function LoadAudioDeviceProfile(const DeviceID: string; Kind: TAudioDeviceKind;
  const SettingsPath: string; out Profile: TAudioDeviceProfile): Boolean;
function SaveAudioDeviceProfile(const DeviceID: string; const Profile: TAudioDeviceProfile;
  const SettingsPath: string; SaveCategory: Boolean = False): Boolean;
procedure ApplyAudioDeviceProfile(const Profile: TAudioDeviceProfile; var Settings: TPlayerSettings);
function AudioSettingsEquivalent(const A, B: TPlayerSettings): Boolean;
function IsNativeAudioEndpointID(const DeviceID: string): Boolean;

implementation

uses System.JSON, System.Hash, System.Math, System.Classes, System.StrUtils, SettingsStore;

const MaximumProfiles = 64;

function AudioSettingsEquivalent(const A, B: TPlayerSettings): Boolean;
var Left, Right: TArray<string>;
begin
  Result := False;
  if (A.ChannelMode <> B.ChannelMode) or (A.Equalizer <> B.Equalizer) or
    (A.AudioLanguage <> B.AudioLanguage) then Exit;
  Left := A.AudioOptions; Right := B.AudioOptions;
  if Length(Left) <> Length(Right) then Exit;
  for var I := 0 to High(Left) do if Left[I] <> Right[I] then Exit;
  Result := True;
end;

function ValidDeviceID(const DeviceID: string): Boolean;
begin
  Result := Length(DeviceID) <= 4096;
  if not Result then Exit;
  for var C in DeviceID do if (C < #32) or (C = #127) then Exit(False);
end;

function IsNativeAudioEndpointID(const DeviceID: string): Boolean;
begin
  // Only the mmdevice backend shares Windows endpoint identifiers. Do not
  // compare DirectSound/WaveOut identifiers to Core Audio IDs.
  Result := ValidDeviceID(DeviceID) and StartsText('{0.0.0.', DeviceID) and
    (Pos('}.{', DeviceID) > 0);
end;

function ProfileKey(const DeviceID: string): string;
begin Result := 'AudioProfile.' + THashSHA2.GetHashString(LowerCase(DeviceID)); end;
function CategoryKey(Kind: TAudioDeviceKind): string;
begin Result := 'AudioProfileCategory.' + IntToStr(Ord(Kind)); end;

function CaptureAudioDeviceProfile(const Settings: TPlayerSettings; Volume: Integer;
  DelayUS: Int64; Kind: TAudioDeviceKind): TAudioDeviceProfile;
begin
  Result := Default(TAudioDeviceProfile);
  Result.Kind := Kind;
  Result.Volume := EnsureRange(Volume, 0, 200);
  Result.DelayUS := EnsureRange(DelayUS, Int64(-60000000), Int64(60000000));
  Result.Audio := Settings;
end;

procedure ApplyAudioDeviceProfile(const Profile: TAudioDeviceProfile; var Settings: TPlayerSettings);
begin
  Settings.StartupVolume := EnsureRange(Profile.Volume, 0, 200);
  if (Length(Profile.Audio.AudioLanguage) <= 512) and ValidDeviceID(Profile.Audio.AudioLanguage) then
    Settings.AudioLanguage := Profile.Audio.AudioLanguage;
  Settings.PreservePitch := Profile.Audio.PreservePitch;
  Settings.Normalize := Profile.Audio.Normalize;
  Settings.Compressor := Profile.Audio.Compressor;
  Settings.Spatializer := Profile.Audio.Spatializer;
  Settings.Widener := Profile.Audio.Widener;
  Settings.EqualizerTwoPass := Profile.Audio.EqualizerTwoPass;
  Settings.Equalizer := Profile.Audio.Equalizer;
  Settings.VoiceClarifier := Profile.Audio.VoiceClarifier;
  Settings.NightMode := Profile.Audio.NightMode;
  Settings.HeadphoneSurround := Profile.Audio.HeadphoneSurround;
  Settings.KaraokeMode := Profile.Audio.KaraokeMode;
  Settings.AudioPassthrough := Profile.Audio.AudioPassthrough;
  Settings.ReplayPeakProtection := Profile.Audio.ReplayPeakProtection;
  Settings.ChannelMode := EnsureRange(Profile.Audio.ChannelMode, 0, 5);
  Settings.ReplayGain := EnsureRange(Profile.Audio.ReplayGain, 0, 2);
  Settings.ReplayPreamp := EnsureRange(Profile.Audio.ReplayPreamp, -12, 12);
  Settings.ReplayDefault := EnsureRange(Profile.Audio.ReplayDefault, -12, 12);
  Settings.CompressorValues := Profile.Audio.CompressorValues;
  Settings.SpatializerValues := Profile.Audio.SpatializerValues;
  Settings.WidenerValues := Profile.Audio.WidenerValues;
end;

function EncodeProfile(const Profile: TAudioDeviceProfile; Category: Boolean): string;
var Obj: TJSONObject; Bands: TJSONArray;
  procedure PutBool(const Key: string; Value: Boolean);
  begin Obj.AddPair(Key, TJSONBool.Create(Value)); end;
  procedure PutInt(const Key: string; Value: Int64);
  begin Obj.AddPair(Key, TJSONNumber.Create(Value)); end;
begin
  Obj := TJSONObject.Create;
  try
    PutInt('Schema', 1); PutInt('Kind', Ord(Profile.Kind));
    PutInt('Volume', EnsureRange(Profile.Volume, 0, 200));
    PutInt('DelayUS', EnsureRange(Profile.DelayUS, Int64(-60000000), Int64(60000000)));
    if (Length(Profile.Audio.AudioLanguage) > 512) or not ValidDeviceID(Profile.Audio.AudioLanguage) then
      raise EConvertError.Create('Invalid preferred audio language');
    Obj.AddPair('AudioLanguage', Profile.Audio.AudioLanguage);
    PutBool('HasEqualizerBands', Profile.HasEqualizerBands);
    if Profile.HasEqualizerBands then
    begin
      if (Length(Profile.EqualizerBands) <> 10) or IsNan(Profile.EqualizerPreamp) or
        IsInfinite(Profile.EqualizerPreamp) then raise EConvertError.Create('Invalid equalizer profile');
      for var Gain in Profile.EqualizerBands do
        if IsNan(Gain) or IsInfinite(Gain) then raise EConvertError.Create('Invalid equalizer gain');
      Obj.AddPair('EqualizerPreamp', TJSONNumber.Create(EnsureRange(Profile.EqualizerPreamp, -20.0, 20.0)));
      Bands := TJSONArray.Create;
      Obj.AddPair('EqualizerBands', Bands);
      for var Gain in Profile.EqualizerBands do
        Bands.Add(EnsureRange(Gain, -20.0, 20.0));
    end;
    PutBool('PreservePitch', Profile.Audio.PreservePitch);
    PutBool('Normalize', Profile.Audio.Normalize);
    PutBool('Compressor', Profile.Audio.Compressor);
    PutBool('Spatializer', Profile.Audio.Spatializer);
    PutBool('Widener', Profile.Audio.Widener);
    PutBool('EqualizerTwoPass', Profile.Audio.EqualizerTwoPass);
    PutBool('Equalizer', Profile.Audio.Equalizer);
    PutBool('VoiceClarifier', Profile.Audio.VoiceClarifier);
    PutBool('NightMode', Profile.Audio.NightMode);
    PutBool('HeadphoneSurround', Profile.Audio.HeadphoneSurround);
    PutBool('KaraokeMode', Profile.Audio.KaraokeMode);
    PutBool('AudioPassthrough', Profile.Audio.AudioPassthrough and not Category);
    PutBool('ReplayPeakProtection', Profile.Audio.ReplayPeakProtection);
    PutInt('ChannelMode', EnsureRange(Profile.Audio.ChannelMode, 0, 5));
    PutInt('ReplayGain', EnsureRange(Profile.Audio.ReplayGain, 0, 2));
    PutInt('ReplayPreamp', EnsureRange(Profile.Audio.ReplayPreamp, -12, 12));
    PutInt('ReplayDefault', EnsureRange(Profile.Audio.ReplayDefault, -12, 12));
    for var I := 0 to High(Profile.Audio.CompressorValues) do
      PutInt('Compressor' + IntToStr(I), Profile.Audio.CompressorValues[I]);
    for var I := 0 to High(Profile.Audio.SpatializerValues) do
      PutInt('Spatializer' + IntToStr(I), EnsureRange(Profile.Audio.SpatializerValues[I], 0, 100));
    for var I := 0 to High(Profile.Audio.WidenerValues) do
      PutInt('Widener' + IntToStr(I), EnsureRange(Profile.Audio.WidenerValues[I], 0, 100));
    Result := Obj.ToJSON;
  finally Obj.Free; end;
end;

function DecodeProfile(const Value: string; out Profile: TAudioDeviceProfile): Boolean;
var Parsed, V: TJSONValue; Obj: TJSONObject; Number: Int64; Bands: TJSONArray; Gain: Double;
  function ReadInt(const Key: string; Low, High: Int64): Int64;
  var V: TJSONValue;
  begin
    V := Obj.GetValue(Key);
    if not (V is TJSONNumber) or not TryStrToInt64(V.Value, Result) then
      raise EConvertError.Create('Invalid audio profile number');
    Result := EnsureRange(Result, Low, High);
  end;
  function ReadBool(const Key: string): Boolean;
  var V: TJSONValue;
  begin
    V := Obj.GetValue(Key);
    if not (V is TJSONBool) then raise EConvertError.Create('Invalid audio profile flag');
    Result := SameText(V.Value, 'true');
  end;
begin
  Result := False; Profile := Default(TAudioDeviceProfile);
  if (Value = '') or (Length(Value) > 16384) then Exit;
  Parsed := nil;
  try
    try
      Parsed := TJSONObject.ParseJSONValue(Value, True);
      if not (Parsed is TJSONObject) then Exit;
      Obj := TJSONObject(Parsed);
      if (Obj.GetValue('Schema') = nil) or not TryStrToInt64(Obj.GetValue('Schema').Value, Number) or
        (Number <> 1) then Exit;
      Profile.Kind := TAudioDeviceKind(ReadInt('Kind', Ord(Low(TAudioDeviceKind)), Ord(High(TAudioDeviceKind))));
      Profile.Volume := ReadInt('Volume', 0, 200);
      Profile.DelayUS := ReadInt('DelayUS', -60000000, 60000000);
      V := Obj.GetValue('AudioLanguage');
      if V <> nil then
      begin
        if not (V is TJSONString) or (Length(V.Value) > 512) or not ValidDeviceID(V.Value) then Exit;
        Profile.Audio.AudioLanguage := V.Value;
      end;
      if Obj.GetValue('HasEqualizerBands') <> nil then
        Profile.HasEqualizerBands := ReadBool('HasEqualizerBands');
      if Profile.HasEqualizerBands then
      begin
        V := Obj.GetValue('EqualizerPreamp');
        if not (V is TJSONNumber) or not TryStrToFloat(V.Value, Gain, TFormatSettings.Invariant) or
          IsNan(Gain) or IsInfinite(Gain) then Exit;
        Profile.EqualizerPreamp := EnsureRange(Gain, -20.0, 20.0);
        V := Obj.GetValue('EqualizerBands');
        if not (V is TJSONArray) then Exit;
        Bands := TJSONArray(V);
        if Bands.Count <> 10 then Exit;
        SetLength(Profile.EqualizerBands, 10);
        for var I := 0 to 9 do
        begin
          if not (Bands.Items[I] is TJSONNumber) or
            not TryStrToFloat(Bands.Items[I].Value, Gain, TFormatSettings.Invariant) or
            IsNan(Gain) or IsInfinite(Gain) then Exit;
          Profile.EqualizerBands[I] := EnsureRange(Gain, -20.0, 20.0);
        end;
      end;
      Profile.Audio.PreservePitch := ReadBool('PreservePitch');
      Profile.Audio.Normalize := ReadBool('Normalize');
      Profile.Audio.Compressor := ReadBool('Compressor');
      Profile.Audio.Spatializer := ReadBool('Spatializer');
      Profile.Audio.Widener := ReadBool('Widener');
      Profile.Audio.EqualizerTwoPass := ReadBool('EqualizerTwoPass');
      Profile.Audio.Equalizer := ReadBool('Equalizer');
      Profile.Audio.VoiceClarifier := ReadBool('VoiceClarifier');
      Profile.Audio.NightMode := ReadBool('NightMode');
      Profile.Audio.HeadphoneSurround := ReadBool('HeadphoneSurround');
      Profile.Audio.KaraokeMode := ReadBool('KaraokeMode');
      Profile.Audio.AudioPassthrough := ReadBool('AudioPassthrough');
      Profile.Audio.ReplayPeakProtection := ReadBool('ReplayPeakProtection');
      Profile.Audio.ChannelMode := ReadInt('ChannelMode', 0, 5);
      Profile.Audio.ReplayGain := ReadInt('ReplayGain', 0, 2);
      Profile.Audio.ReplayPreamp := ReadInt('ReplayPreamp', -12, 12);
      Profile.Audio.ReplayDefault := ReadInt('ReplayDefault', -12, 12);
      for var I := 0 to High(Profile.Audio.CompressorValues) do
        Profile.Audio.CompressorValues[I] := ReadInt('Compressor' + IntToStr(I), -1000, 1000);
      for var I := 0 to High(Profile.Audio.SpatializerValues) do
        Profile.Audio.SpatializerValues[I] := ReadInt('Spatializer' + IntToStr(I), 0, 100);
      for var I := 0 to High(Profile.Audio.WidenerValues) do
        Profile.Audio.WidenerValues[I] := ReadInt('Widener' + IntToStr(I), 0, 100);
      Result := True;
    except
      Profile := Default(TAudioDeviceProfile); Result := False;
    end;
  finally
    Parsed.Free;
    if not Result then Profile := Default(TAudioDeviceProfile);
  end;
end;

function LoadAudioDeviceProfile(const DeviceID: string; Kind: TAudioDeviceKind;
  const SettingsPath: string; out Profile: TAudioDeviceProfile): Boolean;
var Store: TAppSettings;
begin
  Result := False; Profile := Default(TAudioDeviceProfile);
  if not ValidDeviceID(DeviceID) then Exit;
  try
    Store := TAppSettings.Create(SettingsPath);
    try
      Result := DecodeProfile(Store.ReadString(ProfileKey(DeviceID), 'Profile', ''), Profile);
      // The dynamic Windows-default route is not a stable receiver identity.
      if DeviceID = '' then Profile.Audio.AudioPassthrough := False;
      if not Result and (Kind <> adUnknown) then
      begin
        Result := DecodeProfile(Store.ReadString(CategoryKey(Kind), 'Profile', ''), Profile);
        // A shared connector category never proves codec/receiver capability.
        // Bitstream preference must be explicitly set for this exact device.
        Profile.Audio.AudioPassthrough := False;
      end;
    finally Store.Free; end;
  except Result := False; end;
end;

function SaveAudioDeviceProfile(const DeviceID: string; const Profile: TAudioDeviceProfile;
  const SettingsPath: string; SaveCategory: Boolean): Boolean;
var Store: TAppSettings; Sections: TStringList; Key: string; Count: Integer;
begin
  Result := False;
  if not ValidDeviceID(DeviceID) then Exit;
  try
    Store := TAppSettings.Create(SettingsPath);
    Sections := TStringList.Create;
    try
      Key := ProfileKey(DeviceID);
      if not Store.ValueExists(Key, 'Profile') then
      begin
        Store.ReadSections(Sections); Count := 0;
        for var Section in Sections do
          if StartsText('AudioProfile.', Section) then Inc(Count);
        if Count >= MaximumProfiles then Exit; // bounded; no silent deletion of preferences
      end;
      Store.WriteString(Key, 'Profile', EncodeProfile(Profile, DeviceID = ''));
      if SaveCategory and (Profile.Kind <> adUnknown) then
        Store.WriteString(CategoryKey(Profile.Kind), 'Profile', EncodeProfile(Profile, True));
      Result := True;
    finally Sections.Free; Store.Free; end;
  except Result := False; end;
end;

procedure TAudioRouteState.Request(const DeviceID: string; NowTick: UInt64);
begin
  if not ValidDeviceID(DeviceID) then Exit;
  FPreferredID := DeviceID; FObservedID := '';
  FRequestedAt := NowTick; FPending := True; FNoticeSent := False;
  FMissing := False; FMissingSince := 0; FLastMissingGeneration := 0;
  FFallbackActive := False; FFallbackAttempted := False;
end;

function TAudioRouteState.Observe(const Snapshot: TAudioDeviceSnapshot; const ActualID: string;
  ActualKnown, NativeEndpointIDs, Playing: Boolean; NowTick: UInt64): TAudioRouteAction;
var ExpectedID: string; Fresh: Boolean;
begin
  Result := araNone;
  if not Playing then Exit;
  Fresh := Snapshot.Ready and not Snapshot.Truncated and
    (NowTick >= Snapshot.ScannedAt) and (NowTick - Snapshot.ScannedAt <= 6000);
  if ActualKnown and ValidDeviceID(ActualID) then FObservedID := ActualID;
  ExpectedID := FPreferredID;
  if FFallbackActive or (ExpectedID = '') then
  begin
    ExpectedID := '';
    if Fresh and NativeEndpointIDs then ExpectedID := Snapshot.DefaultID;
  end;
  if FPending and ActualKnown and (ExpectedID <> '') and SameText(ActualID, ExpectedID) then
  begin
    FPending := False; FNoticeSent := False;
    Result := araConfirmed;
  end;
  // A failed/truncated scan never means that the user's device disappeared.
  if NativeEndpointIDs and Fresh and (FPreferredID <> '') and not FFallbackAttempted then
  begin
    if Snapshot.Contains(FPreferredID) then
    begin FMissing := False; FMissingSince := 0; end
    else if not FMissing then
    begin
      FMissing := True; FMissingSince := NowTick;
      FLastMissingGeneration := Snapshot.Generation;
    end
    else if (Snapshot.Generation <> FLastMissingGeneration) and
      (NowTick >= FMissingSince) and (NowTick - FMissingSince >= 2000) and
      (Snapshot.DefaultID <> '') and Snapshot.Contains(Snapshot.DefaultID) then
    begin
      FFallbackActive := True; FFallbackAttempted := True;
      FRequestedAt := NowTick; FPending := True; FNoticeSent := False;
      // The caller requests nil/default once. PreferredID remains persisted.
      Exit(araFallbackToDefault);
    end;
  end
  else if not Fresh then FMissing := False;
  if FPending and not FNoticeSent and (NowTick >= FRequestedAt) and
     (NowTick - FRequestedAt >= 5000) then
  begin
    FNoticeSent := True;
    Result := araRequestUnconfirmed;
  end;
end;

end.
