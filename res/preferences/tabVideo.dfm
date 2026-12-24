object tabVideo: TTabSheet
  Caption = 'Video'
  ImageIndex = 2
  object grpFraming: TGroupBox
    Left = 12
    Top = 10
    Width = 546
    Height = 150
    Caption = 'Framing and zoom'
    TabOrder = 0
  end
  object grpHardware: TGroupBox
    Left = 12
    Top = 170
    Width = 546
    Height = 150
    Caption = 'Decoding'
    TabOrder = 1
    object lblHwAccel: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Hardware-Accelerated Decoding:'
    end
    object cboHwAccel: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'Automatic (Direct3D 11 / DXVA2)'
        'Direct3D 11 Video Acceleration (D3D11VA)'
        'DirectX Video Acceleration (DXVA2)'
        'Disabled (CPU Software Decoding)')
    end
    object chkZeroCopy: TPlayerCheckBox
      Left = 18
      Top = 106
      Width = 350
      Height = 20
      Caption = 'Allow decoder direct rendering'
      TabOrder = 1
    end
  end
  object grpVideoOut: TGroupBox
    Left = 12
    Top = 330
    Width = 546
    Height = 150
    Caption = 'Output'
    TabOrder = 2
    object lblVout: TLabel
      Left = 18
      Top = 26
      Width = 200
      Height = 15
      Caption = 'Video Output Module:'
    end
    object cboVout: TPlayerDropList
      Left = 18
      Top = 46
      Width = 220
      Height = 30
      ItemIndex = 0
      TabOrder = 0
      Items.Strings = (
        'Automatic'
        'Direct3D 11'
        'Direct3D 9'
        'Windows GDI'
        'OpenGL')
    end
    object lblDeinterlace: TLabel
      Left = 18
      Top = 106
      Width = 200
      Height = 15
      Caption = 'Deinterlacing Filter:'
    end
    object cboDeinterlace: TPlayerDropList
      Left = 18
      Top = 126
      Width = 220
      Height = 30
      ItemIndex = 1
      TabOrder = 1
      Items.Strings = (
        'Off (Disabled)'
        'Auto (Dynamic)'
        'On - Yadif 2x (Best Quality)'
        'On - Bob'
        'On - Linear')
    end
  end
end
