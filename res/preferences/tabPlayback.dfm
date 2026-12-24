object tabPlayback: TTabSheet
  Caption = 'Playback'
  ImageIndex = 1
  object grpSpeedJump: TGroupBox
    Left = 12
    Top = 10
    Width = 546
    Height = 150
    Caption = 'Skipping with the arrow keys'
    TabOrder = 0
    object lblJumpShort: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Short'
    end
    object cboJumpShort: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 1
      TabOrder = 0
      Items.Strings = (
        '3 Seconds'
        '5 Seconds'
        '10 Seconds')
    end
    object lblJumpMedium: TLabel
      Left = 18
      Top = 106
      Width = 200
      Height = 15
      Caption = 'Medium'
    end
    object cboJumpMedium: TPlayerDropList
      Left = 18
      Top = 126
      Width = 220
      Height = 30
      ItemIndex = 1
      TabOrder = 1
      Items.Strings = (
        '10 Seconds'
        '30 Seconds'
        '60 Seconds')
    end
    object lblJumpLong: TLabel
      Left = 18
      Top = 186
      Width = 200
      Height = 15
      Caption = 'Long'
    end
    object cboJumpLong: TPlayerDropList
      Left = 18
      Top = 206
      Width = 220
      Height = 30
      ItemIndex = 1
      TabOrder = 2
      Items.Strings = (
        '30 Seconds'
        '60 Seconds (1 Min)'
        '300 Seconds (5 Min)')
    end
  end
  object grpPlaybackGen: TGroupBox
    Left = 12
    Top = 170
    Width = 546
    Height = 150
    Caption = 'Start and end'
    TabOrder = 1
    object lblResume: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Resume Playback Position:'
    end
    object cboResume: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'Resume automatically'
        'Ask before resuming'
        'Always start from the beginning')
    end
    object lblAfterPlayback: TLabel
      Left = 18
      Top = 106
      Width = 200
      Height = 15
      Caption = 'After Playback Ends:'
    end
    object cboAfterPlayback: TPlayerDropList
      Left = 18
      Top = 126
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 1
      Items.Strings = (
        'Stop Playback'
        'Play Next Item in Playlist'
        'Repeat Current Video'
        'Quit Player'
        'Put Computer to Sleep'
        'Hibernate Computer'
        'Shut Down Computer')
    end
    object chkAutoPlayNext: TPlayerCheckBox
      Left = 18
      Top = 186
      Width = 350
      Height = 20
      Caption = 'Play the next file of the folder'
      TabOrder = 2
    end
    object chkSaveHistory: TPlayerCheckBox
      Left = 18
      Top = 210
      Width = 350
      Height = 20
      Caption = 'Remember what was played'
      TabOrder = 3
    end
  end
  object grpSeries: TGroupBox
    Left = 12
    Top = 330
    Width = 546
    Height = 150
    Caption = 'Series and speed'
    TabOrder = 2
    object lblSkipOpening: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Skip the opening'
    end
    object cboSkipOpening: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'Off'
        'x'
        'x'
        'x'
        'x'
        'x')
    end
    object lblSkipEnding: TLabel
      Left = 18
      Top = 106
      Width = 200
      Height = 15
      Caption = 'Skip the ending'
    end
    object cboSkipEnding: TPlayerDropList
      Left = 18
      Top = 126
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 1
      Items.Strings = (
        'Off'
        'x'
        'x'
        'x'
        'x'
        'x')
    end
    object chkScaletempo: TPlayerCheckBox
      Left = 18
      Top = 186
      Width = 350
      Height = 20
      Caption = 'Natural voices at any speed'
      TabOrder = 2
    end
    object chkShowSpeedOSD: TPlayerCheckBox
      Left = 18
      Top = 210
      Width = 350
      Height = 20
      Caption = 'Show the speed on the control bar'
      TabOrder = 3
    end
  end
end
