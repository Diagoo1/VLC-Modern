function DVRServiceText(const English,Arabic:string):string;
begin if PlayerIsArabic then Result:=Arabic else Result:=English;end;

procedure TFrmMain.ShowIPTVDVRService;
begin
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then
  begin PlayerMessage(DVRServiceText('The recording queue is not ready.','قائمة التسجيل غير جاهزة.'));Exit;end;
  var Rules:=FIPTVRecordingJobs.RulesSnapshot;var Series:=FIPTVRecordingJobs.SeriesRulesSnapshot;
  var Enabled:=0;
  for var Rule in Rules do if Rule.Enabled then Inc(Enabled);
  for var Rule in Series do if Rule.Enabled then Inc(Enabled);
  var Labels:TArray<string>:=[
    Format(DVRServiceText('Configure and install for %d enabled rules...','إعداد الخدمة وتثبيتها لـ %d قواعد مفعلة...'),[Enabled]),
    DVRServiceText('Start the installed service','تشغيل الخدمة المثبتة'),
    DVRServiceText('Stop the service and finish the current file','إيقاف الخدمة وإغلاق ملف التسجيل الحالي'),
    DVRServiceText('Remove the service and revoke its rule consent','إزالة الخدمة وإلغاء موافقة قواعدها'),
    DVRServiceText('Read native service and planner status','عرض حالة خدمة ويندوز والمخطط')];
  var Choice:=PlayerChooseSubtitle(Labels,DVRServiceText('DVR after Windows logout','التسجيل بعد تسجيل الخروج من ويندوز'));
  if Choice<0 then Exit;
  if (Choice=0) and (Enabled=0) then
  begin PlayerMessage(DVRServiceText('Create and enable a recurring or EPG rule first.','أنشئ قاعدة تسجيل متكرر أو من دليل البرامج وفعّلها أولًا.'));Exit;end;
  if Choice=0 then
    if not PlayerConfirm(DVRServiceText('Background DVR service','خدمة التسجيل في الخلفية'),Format(DVRServiceText(
      'Install the Windows DVR service for these %d enabled rules and refresh their programme guides?'+sLineBreak+
      'It will use this Windows account after logout. Windows asks for administrator approval and this account''s password. '+
      'The application must be installed in an administrator-protected directory, and approval must use this same account. '+
      'Changed or newly created rules need configuration again. The computer must remain powered on.',
      'تثبيت خدمة التسجيل في ويندوز لهذه القواعد المفعلة وعددها %d، وتحديث أدلتها؟'+sLineBreak+
      'ستعمل بحساب ويندوز الحالي بعد تسجيل الخروج. سيطلب ويندوز موافقة المسؤول وكلمة مرور هذا الحساب. '+
      'يجب تثبيت البرنامج في مجلد محمي بصلاحيات المسؤول، وتكون الموافقة بالحساب نفسه. '+
      'القواعد الجديدة أو المعدلة تحتاج إعادة الإعداد. يجب أن يظل الجهاز يعمل.'),[Enabled])) then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;var Profile:=IPTVActiveProfile;
  var Work:=ScheduleIPTVTask('dvr-service-config:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Config:=Default(TIPTVDVRConfig);var Error:='';var ID:='';var Status:='';var OK:=False;
      try
        ID:=IPTVDVRConfigurationID;
        if Choice=0 then
          OK:=PrepareIPTVDVRConfiguration(Rules,Series,Profile,True,True,Config,Error)
        else if Choice=4 then
        begin Status:=IPTVDVRNativeServiceState(ID)+sLineBreak+ReadIPTVDVRServiceStatus(ID);OK:=True;end
        else OK:=ReadIPTVDVRConfiguration(ID,Config,Error);
      except Error:='dvr-configuration-unavailable';end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if not OK then begin PlayerMessage(Error);Exit;end;
          if Choice=4 then begin PlayerMessage(Status);Exit;end;
          if (Choice=0) and (Profile<>IPTVActiveProfile) then
          begin PlayerMessage(DVRServiceText('The active viewer profile changed. Configure again.','تغير ملف المشاهد النشط. أعد الإعداد.'));Exit;end;
          var Action:='install';
          case Choice of 1:Action:='start';2:Action:='stop';3:Action:='remove';end;
          var LaunchError:string;
          if not LaunchIPTVDVRServiceAction(Handle,Action,ID,LaunchError) then PlayerMessage(LaunchError);
          // The native helper shows its observed result. Launching it is not
          // reported here as a successful service installation/start.
        end));
    end);
  if Work=nil then PlayerMessage(DVRServiceText('The background queue is busy. Try again shortly.',
    'طابور الخلفية مشغول. حاول بعد قليل.'));
end;
