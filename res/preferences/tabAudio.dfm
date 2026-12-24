object tabAudio: TTabSheet
  Caption = 'Audio'
  ImageIndex = 3
  object grpAudioOut: TGroupBox
    Left = 12
    Top = 10
    Width = 546
    Height = 150
    Caption = 'Speakers and output'
    TabOrder = 0
    object lblChannels: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Speaker Configuration:'
    end
    object cboChannels: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'System speaker layout'
        'Stereo (2.0)'
        'Reverse stereo'
        'Left channel'
        'Right channel'
        'Dolby stereo')
    end
    object lblAout: TLabel
      Left = 18
      Top = 106
      Width = 200
      Height = 15
      Caption = 'Audio Output Module:'
    end
    object cboAout: TPlayerDropList
      Left = 18
      Top = 126
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 1
      Items.Strings = (
        'Automatic (WASAPI)'
        'Windows Audio Session API (WASAPI)'
        'DirectX DirectSound'
        'WaveOut')
    end
  end
  object grpVolumeDef: TGroupBox
    Left = 12
    Top = 170
    Width = 546
    Height = 150
    Caption = 'Volume at start'
    TabOrder = 1
    object lblDefVolVal: TLabel
      Left = 450
      Top = 28
      Width = 35
      Height = 15
      Caption = '100%'
    end
    object tbDefaultVol: TPlayerSlider
      Left = 14
      Top = 26
      Width = 420
      Height = 35
      Max = 200
      Position = 100
      TabOrder = 0
      OnChange = tbDefaultVolChange
    end
    object chkRememberVolume: TPlayerCheckBox
      Left = 18
      Top = 86
      Width = 350
      Height = 20
      Caption = 'Start with the last volume'
      TabOrder = 1
    end
    object chkNormalizer: TPlayerCheckBox
      Left = 18
      Top = 110
      Width = 350
      Height = 20
      Caption = 'Normalize audio volume'
      TabOrder = 2
    end
  end
  object grpTracks: TGroupBox
    Left = 12
    Top = 330
    Width = 546
    Height = 150
    Caption = 'Tracks'
    TabOrder = 2
  end
end
