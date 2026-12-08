procedure TFrmIPTV.ToggleCatalogChannelGrouping;
begin
  FGroupLiveChannels:=not FGroupLiveChannels;
  var Store:=TAppSettings.Create(GetIniPath);
  try Store.WriteBool('Catalog','GroupVerifiedChannels',FGroupLiveChannels);
  finally Store.Free;end;
  FIndexedQueryKey:='';FilterChannels;
  if Assigned(FChannelFlyout) and FChannelFlyout.Visible and CanUseIndexedFlyout then
  begin ResetFlyoutCatalog;StartIndexedFlyout;end;
end;
