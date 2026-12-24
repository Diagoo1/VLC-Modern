object tabNetwork: TTabSheet
  Caption = 'Network & IPTV'
  ImageIndex = 5
  object grpStreamBuffer: TGroupBox
    Left = 12
    Top = 10
    Width = 546
    Height = 150
    Caption = 'Reserve against stutter'
    TabOrder = 0
  end
  object grpLiveTV: TGroupBox
    Left = 12
    Top = 170
    Width = 546
    Height = 150
    Caption = 'Live TV'
    TabOrder = 1
    object chkKeepIPTVOpen: TPlayerCheckBox
      Left = 18
      Top = 26
      Width = 350
      Height = 20
      Caption = 'Keep IPTV open while playing'
      TabOrder = 0
    end
    object chkHlsHardware: TPlayerCheckBox
      Left = 18
      Top = 50
      Width = 350
      Height = 20
      Caption = 'Decode channels on the graphics card'
      TabOrder = 1
    end
  end
  object grpUserAgent: TGroupBox
    Left = 12
    Top = 330
    Width = 546
    Height = 150
    Caption = 'Name shown to servers'
    TabOrder = 2
    object lblUserAgent: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'HTTP User-Agent Identifier:'
    end
    object cboUserAgent: TPlayerDropList
      AllowCustomInput = True
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'VLC/3.0.18 LibVLC/3.0.18'
        'IPTVSmartersPlayer'
        'TiviMate/4.7.0'
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
        'AppleCoreMedia/1.0.0')
    end
  end
  object grpServices: TGroupBox
    Left = 12
    Top = 490
    Width = 546
    Height = 150
    Caption = 'Share what I play'
    TabOrder = 3
    object chkListenBrainz: TPlayerCheckBox
      Left = 18
      Top = 26
      Width = 350
      Height = 20
      Caption = 'Music on ListenBrainz'
      TabOrder = 0
    end
    object chkDiscord: TPlayerCheckBox
      Left = 18
      Top = 50
      Width = 350
      Height = 20
      Caption = 'My status on Discord'
      TabOrder = 1
    end
  end
end
