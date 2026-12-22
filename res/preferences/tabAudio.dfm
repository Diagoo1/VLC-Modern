object tabAudio: TTabSheet
  Caption = 'Audio'
  ImageIndex = 3
  object grpAudioOut: TGroupBox
    Left = 12
    Top = 10
    Width = 546
    Height = 138
    Caption = ' Audio Output & WASAPI '
    TabOrder = 0
    object lblAout: TLabel
      Left = 18
      Top = 26
      Width = 128
      Height = 15
      Caption = 'Audio Output Module:'
    end
    object lblChannels: TLabel
      Left = 280
      Top = 26
      Width = 123
      Height = 15
      Caption = 'Speaker Configuration:'
    end
    object cboAout: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'Automatic (WASAPI)'
        'Windows Audio Session API (WASAPI)'
        'DirectX DirectSound'
        'WaveOut')
    end
    object cboChannels: TPlayerDropList
      Left = 280
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 1
      Items.Strings = (
        'System speaker layout'
        'Stereo (2.0)'
        'Reverse stereo'
        'Left channel'
        'Right channel'
        'Dolby stereo')
    end
    object chkRememberVolume: TPlayerCheckBox
      Left = 18
      Top = 86
      Width = 320
      Height = 20
      Caption = 'Remember volume level across player restarts'
      Checked = True
      State = cbChecked
      TabOrder = 2
    end
    object chkNormalizer: TPlayerCheckBox
      Left = 18
      Top = 110
      Width = 320
      Height = 20
      Caption = 'Normalize audio volume'
      TabOrder = 3
    end
    object chkListenBrainz: TPlayerCheckBox
      Left = 280
      Top = 86
      Width = 250
      Height = 20
      Caption = 'Enable ListenBrainz'
      TabOrder = 4
    end
  end
  object grpVolumeDef: TGroupBox
    Left = 12
    Top = 156
    Width = 546
    Height = 90
    Caption = ' Default Volume & Maximum Gain '
    TabOrder = 1
    object lblDefaultVolume: TLabel
      Left = 18
      Top = 26
      Width = 118
      Height = 15
      Caption = 'Startup Default Volume:'
    end
    object lblDefVolVal: TLabel
      Left = 450
      Top = 50
      Width = 35
      Height = 15
      Caption = '100%'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -12
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object tbDefaultVol: TPlayerSlider
      Left = 14
      Top = 48
      Width = 420
      Height = 35
      Max = 200
      Position = 100
      TabOrder = 0
      OnChange = tbDefaultVolChange
    end
  end
end
