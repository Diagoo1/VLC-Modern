unit IsolatedPlayerForm;

interface

uses Winapi.Windows, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, DecoderHostClient;

type
  TfrmIsolatedPlayer=class(TForm)
  private
    FSurface,FControls:TPanel;FPlay,FStopButton,FSubtitle:TButton;
    FSeek,FVolume:TTrackBar;FMute:TCheckBox;FRate,FAudio,FSubtitles:TComboBox;
    FStatus:TLabel;FTimer:TTimer;FHost:IDecoderHost;FOpen:TDecoderHostOpen;
    FLast:TDecoderHostSnapshot;FUpdating,FClosePending:Boolean;FTrackKey:string;
    procedure Tick(Sender:TObject);
    procedure PlayPause(Sender:TObject);
    procedure StopPlayback(Sender:TObject);
    procedure ChangeSeek(Sender:TObject);
    procedure ChangeVolume(Sender:TObject);
    procedure ChangeMute(Sender:TObject);
    procedure ChangeRate(Sender:TObject);
    procedure ChangeAudio(Sender:TObject);
    procedure ChangeSubtitle(Sender:TObject);
    procedure AddSubtitle(Sender:TObject);
    procedure Closing(Sender:TObject;var CanClose:Boolean);
    procedure Closed(Sender:TObject;var Action:TCloseAction);
  public
    constructor CreateForSource(AOwner:TComponent;const RuntimeDirectory,Source:string;
      const UserAgent:string='';const Referrer:string='');
    destructor Destroy;override;
    procedure BeginClose;
    function IsIdle:Boolean;
  end;

implementation

uses System.Math, Vcl.Dialogs, Vcl.Graphics, PlayerLanguage;

constructor TfrmIsolatedPlayer.CreateForSource(AOwner:TComponent;const RuntimeDirectory,Source,UserAgent,Referrer:string);
var ErrorText:string;
  function Button(const Caption:string;Left,Width:Integer;Click:TNotifyEvent):TButton;
  begin Result:=TButton.Create(Self);Result.Parent:=FControls;Result.SetBounds(Left,10,Width,28);Result.Caption:=Caption;Result.OnClick:=Click;end;
  function Combo(Left,Width:Integer;Change:TNotifyEvent):TComboBox;
  begin Result:=TComboBox.Create(Self);Result.Parent:=FControls;Result.Style:=csDropDownList;Result.SetBounds(Left,75,Width,25);Result.OnChange:=Change;end;
begin
  inherited CreateNew(AOwner);Caption:='Isolated media player';Position:=poScreenCenter;
  Width:=960;Height:=640;Constraints.MinWidth:=760;Constraints.MinHeight:=400;Color:=clBlack;
  OnCloseQuery:=Closing;OnClose:=Closed;
  FControls:=TPanel.Create(Self);FControls.Parent:=Self;FControls.Align:=alBottom;FControls.Height:=136;FControls.BevelOuter:=bvNone;
  FStatus:=TLabel.Create(Self);FStatus.Parent:=FControls;FStatus.SetBounds(12,108,910,24);FStatus.Anchors:=[akLeft,akRight,akBottom];
  FStatus.Caption:='Starting a separate decoder process...';FStatus.WordWrap:=True;
  FSurface:=TPanel.Create(Self);FSurface.Parent:=Self;FSurface.Align:=alClient;FSurface.Color:=clBlack;FSurface.BevelOuter:=bvNone;
  FPlay:=Button('Pause',12,70,PlayPause);FStopButton:=Button('Stop',90,70,StopPlayback);FSubtitle:=Button('Subtitle file',168,110,AddSubtitle);
  FMute:=TCheckBox.Create(Self);FMute.Parent:=FControls;FMute.Caption:='Mute';FMute.SetBounds(292,14,55,22);FMute.OnClick:=ChangeMute;
  FVolume:=TTrackBar.Create(Self);FVolume.Parent:=FControls;FVolume.SetBounds(350,8,175,30);FVolume.Min:=0;FVolume.Max:=125;FVolume.Position:=100;FVolume.ShowSelRange:=False;FVolume.OnChange:=ChangeVolume;
  FSeek:=TTrackBar.Create(Self);FSeek.Parent:=FControls;FSeek.SetBounds(12,43,910,25);FSeek.Anchors:=[akLeft,akTop,akRight];FSeek.Min:=0;FSeek.Max:=10000;FSeek.ShowSelRange:=False;FSeek.OnChange:=ChangeSeek;
  FRate:=Combo(12,90,ChangeRate);FRate.Items.AddStrings(['0.5x','0.75x','1x','1.25x','1.5x','2x']);FRate.ItemIndex:=2;
  FAudio:=Combo(114,300,ChangeAudio);FSubtitles:=Combo(426,300,ChangeSubtitle);
  FOpen.Source:=Source;FOpen.UserAgent:=UserAgent;FOpen.Referrer:=Referrer;
  if not StartDecoderHost(RuntimeDirectory,FSurface.Handle,FHost,ErrorText) then
  begin FStatus.Caption:=ErrorText;Exit;end;
  if not FHost.Open(FOpen) then FStatus.Caption:=FHost.Snapshot.ErrorCode;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=150;FTimer.OnTimer:=Tick;FTimer.Enabled:=True;
end;
destructor TfrmIsolatedPlayer.Destroy;
begin
  if FTimer<>nil then begin FTimer.Enabled:=False;FTimer.OnTimer:=nil;end;
  // No child worker references the form. The global owned-worker shutdown joins
  // the process even when owner destruction bypasses normal OnCloseQuery.
  if FHost<>nil then FHost.Cancel;FHost:=nil;inherited;
end;
procedure TfrmIsolatedPlayer.Closing(Sender:TObject;var CanClose:Boolean);
begin
  CanClose:=IsIdle;
  if not CanClose then BeginClose;
end;
procedure TfrmIsolatedPlayer.BeginClose;
begin
  FClosePending:=True;
  if FHost<>nil then FHost.Cancel;
  FControls.Enabled:=False;FStatus.Caption:='Stopping isolated decoder...';
end;
function TfrmIsolatedPlayer.IsIdle:Boolean;
begin Result:=(FHost=nil) or FHost.Snapshot.Exited;end;
procedure TfrmIsolatedPlayer.Closed(Sender:TObject;var Action:TCloseAction);
begin Action:=caHide;end; // Owner retains one form; no dangling owner field.
procedure TfrmIsolatedPlayer.Tick(Sender:TObject);
var Key:string;
begin
  if FHost=nil then Exit;FLast:=FHost.Snapshot;
  if FClosePending and FLast.Exited then begin FTimer.Enabled:=False;Close;Exit;end;
  FUpdating:=True;
  try
    FSeek.Enabled:=FLast.Seekable and (FLast.LengthMS>0) and not FLast.Exited;
    if FSeek.Enabled and (GetCapture<>FSeek.Handle) then FSeek.Position:=EnsureRange(Round(FLast.TimeMS*10000.0/FLast.LengthMS),0,10000);
    if (FLast.Volume>=0) and not FVolume.Focused then FVolume.Position:=EnsureRange(FLast.Volume,0,125);
    FMute.Checked:=FLast.Muted;if FLast.State=3 then FPlay.Caption:='Pause' else FPlay.Caption:='Play';
    FPlay.Enabled:=FLast.Ready and not FLast.Exited;FStopButton.Enabled:=FPlay.Enabled;
    FRate.Enabled:=FPlay.Enabled;FAudio.Enabled:=FPlay.Enabled;FSubtitles.Enabled:=FPlay.Enabled;FSubtitle.Enabled:=FPlay.Enabled;
    Key:='';for var Track in FLast.Tracks do Key:=Key+IntToStr(Track.Kind)+':'+IntToStr(Track.ID)+':'+Track.Name+#10;
    if Key<>FTrackKey then
    begin
      FTrackKey:=Key;FAudio.Items.Clear;FSubtitles.Items.Clear;
      for var Track in FLast.Tracks do
        if Track.Kind=0 then FAudio.Items.AddObject(Track.Name,TObject(NativeInt(Track.ID)))
        else FSubtitles.Items.AddObject(Track.Name,TObject(NativeInt(Track.ID)));
    end;
    for var I:=0 to FAudio.Items.Count-1 do if NativeInt(FAudio.Items.Objects[I])=FLast.AudioTrack then FAudio.ItemIndex:=I;
    for var I:=0 to FSubtitles.Items.Count-1 do if NativeInt(FSubtitles.Items.Objects[I])=FLast.SubtitleTrack then FSubtitles.ItemIndex:=I;
    if FLast.ErrorCode<>'' then FStatus.Caption:=FLast.ErrorCode
    else if FLast.Exited then FStatus.Caption:='The isolated decoder exited.'
    else if FLast.Ready then FStatus.Caption:=Format('Separate decoder process %d | %.1f / %.1f seconds | native output, single source PCM audio',[FLast.ProcessID,FLast.TimeMS/1000,FLast.LengthMS/1000]);
  finally FUpdating:=False;end;
end;
procedure TfrmIsolatedPlayer.PlayPause(Sender:TObject);
begin
  if FHost=nil then Exit;
  if FLast.State in [0,5,6,7] then FHost.Open(FOpen) else FHost.Pause(FLast.State=3);
end;
procedure TfrmIsolatedPlayer.StopPlayback(Sender:TObject);begin if FHost<>nil then FHost.Stop;end;
procedure TfrmIsolatedPlayer.ChangeSeek(Sender:TObject);
begin if not FUpdating and (FHost<>nil) and FLast.Seekable and (FLast.LengthMS>0) then FHost.Seek(Round(FSeek.Position*FLast.LengthMS/10000.0));end;
procedure TfrmIsolatedPlayer.ChangeVolume(Sender:TObject);begin if not FUpdating and (FHost<>nil) then FHost.SetVolume(FVolume.Position);end;
procedure TfrmIsolatedPlayer.ChangeMute(Sender:TObject);begin if not FUpdating and (FHost<>nil) then FHost.SetMute(FMute.Checked);end;
procedure TfrmIsolatedPlayer.ChangeRate(Sender:TObject);
const Rates:array[0..5] of Single=(0.5,0.75,1,1.25,1.5,2);
begin if not FUpdating and (FHost<>nil) and (FRate.ItemIndex>=0) then FHost.SetRate(Rates[FRate.ItemIndex]);end;
procedure TfrmIsolatedPlayer.ChangeAudio(Sender:TObject);
begin if not FUpdating and (FHost<>nil) and (FAudio.ItemIndex>=0) then FHost.SelectAudioTrack(NativeInt(FAudio.Items.Objects[FAudio.ItemIndex]));end;
procedure TfrmIsolatedPlayer.ChangeSubtitle(Sender:TObject);
begin if not FUpdating and (FHost<>nil) and (FSubtitles.ItemIndex>=0) then FHost.SelectSubtitleTrack(NativeInt(FSubtitles.Items.Objects[FSubtitles.ItemIndex]));end;
procedure TfrmIsolatedPlayer.AddSubtitle(Sender:TObject);
var Dialog:TOpenDialog;
begin
  if FHost=nil then Exit;Dialog:=TOpenDialog.Create(Self);
  try Dialog.Filter:=LocalizeFilter('Subtitle files|*.srt;*.ass;*.ssa;*.vtt;*.sub|All files|*.*');Dialog.Options:=[ofFileMustExist,ofPathMustExist,ofNoChangeDir];
    if Dialog.Execute then FHost.AddSubtitle(Dialog.FileName);
  finally Dialog.Free;end;
end;
end.
