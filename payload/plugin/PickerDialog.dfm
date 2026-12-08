object LcscPickerForm: TLcscPickerForm
  Left = 0
  Top = 0
  BorderStyle = bsDialog
  Caption = 'LCSC Part Picker'
  ClientHeight = 535
  ClientWidth = 960
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -14
  Font.Name = 'Segoe UI'
  Font.Style = []
  Position = poScreenCenter
  object Heading: TLabel
    Left = 20
    Top = 16
    Width = 540
    Height = 20
    AutoSize = False
    Caption = 'LCSC Part Picker  /  Altium Designer 20'
    Font.Style = [fsBold]
    ParentFont = False
  end
  object SearchLabel: TLabel
    Left = 20
    Top = 48
    Width = 575
    Height = 20
    AutoSize = False
    Caption = 'Search by C-number, manufacturer part or description'
  end
  object SearchEdit: TEdit
    Left = 20
    Top = 70
    Width = 758
    Height = 25
    TabOrder = 0
    OnChange = FilterChanged
  end
  object OnlineSearchButton: TButton
    Left = 792
    Top = 68
    Width = 146
    Height = 29
    Caption = 'Search &online'
    Default = True
    TabOrder = 10
    OnClick = SearchOnlineClicked
  end
  object PackageLabel: TLabel
    Left = 20
    Top = 110
    Width = 112
    Height = 20
    AutoSize = False
    Caption = 'Package'
  end
  object ValueLabel: TLabel
    Left = 156
    Top = 110
    Width = 112
    Height = 20
    AutoSize = False
    Caption = 'Capacitance'
  end
  object ToleranceLabel: TLabel
    Left = 292
    Top = 110
    Width = 112
    Height = 20
    AutoSize = False
    Caption = 'Tolerance'
  end
  object VoltageLabel: TLabel
    Left = 428
    Top = 110
    Width = 140
    Height = 20
    AutoSize = False
    Caption = 'Rated voltage'
  end
  object PackageEdit: TEdit
    Left = 20
    Top = 132
    Width = 120
    Height = 25
    TabOrder = 1
    OnChange = FilterChanged
  end
  object ValueEdit: TEdit
    Left = 156
    Top = 132
    Width = 120
    Height = 25
    TabOrder = 2
    OnChange = FilterChanged
  end
  object ToleranceEdit: TEdit
    Left = 292
    Top = 132
    Width = 120
    Height = 25
    TabOrder = 3
    OnChange = FilterChanged
  end
  object VoltageEdit: TEdit
    Left = 428
    Top = 132
    Width = 120
    Height = 25
    TabOrder = 4
    OnChange = FilterChanged
  end
  object ClearButton: TButton
    Left = 564
    Top = 129
    Width = 102
    Height = 29
    Caption = 'Clear filters'
    TabOrder = 5
    OnClick = ClearClicked
  end
  object LocalSamplesButton: TButton
    Left = 680
    Top = 129
    Width = 112
    Height = 29
    Caption = 'Local samples'
    TabOrder = 11
    OnClick = LocalSamplesClicked
  end
  object ResultHeading: TLabel
    Left = 20
    Top = 161
    Width = 300
    Height = 20
    AutoSize = False
    Caption = 'PRODUCTS   /   MLCC'
    Font.Style = [fsBold]
    ParentFont = False
  end
  object PreviewHeading: TLabel
    Left = 652
    Top = 161
    Width = 285
    Height = 20
    AutoSize = False
    Caption = ''
    Font.Style = [fsBold]
    ParentFont = False
  end
  object ResultList: TListBox
    Left = 20
    Top = 184
    Width = 610
    Height = 298
    Style = lbOwnerDrawFixed
    ItemHeight = 52
    OnDrawItem = DrawResult
    TabOrder = 6
    OnClick = ResultClicked
    OnDblClick = PlaceClicked
  end
  object ModelLabel: TLabel
    Left = 652
    Top = 184
    Width = 290
    Height = 20
    AutoSize = False
    Caption = ''
    Font.Style = [fsBold]
    ParentFont = False
  end
  object SpecLabel: TLabel
    Left = 652
    Top = 205
    Width = 290
    Height = 20
    AutoSize = False
    Caption = ''
  end
  object CodeLabel: TLabel
    Left = 652
    Top = 226
    Width = 290
    Height = 20
    AutoSize = False
    Caption = ''
    Font.Style = [fsBold]
    ParentFont = False
  end
  object SymbolLabel: TLabel
    Left = 652
    Top = 246
    Width = 290
    Height = 20
    AutoSize = False
    Caption = 'Schematic symbol preview'
  end
  object SymbolPreview: TPaintBox
    Left = 652
    Top = 267
    Width = 286
    Height = 94
    OnPaint = PaintSymbol
  end
  object FootprintLabel: TLabel
    Left = 652
    Top = 363
    Width = 290
    Height = 20
    AutoSize = False
    Caption = ''
  end
  object PadPreview: TPaintBox
    Left = 652
    Top = 386
    Width = 286
    Height = 94
    OnPaint = PaintPads
  end
  object PreviewNote: TLabel
    Left = 652
    Top = 477
    Width = 286
    Height = 20
    AutoSize = False
    Caption = 'Diagrams are illustrative and not to scale.'
  end
  object DescriptionLabel: TLabel
    Left = 652
    Top = 250
    Width = 286
    Height = 107
    AutoSize = False
    WordWrap = True
    Visible = False
  end
  object StatusLabel: TLabel
    Left = 20
    Top = 497
    Width = 530
    Height = 20
    AutoSize = False
    Caption = ''
  end
  object ProductButton: TButton
    Left = 552
    Top = 493
    Width = 125
    Height = 29
    Caption = 'Product &details'
    TabOrder = 7
    OnClick = ProductClicked
  end
  object PlaceButton: TButton
    Left = 688
    Top = 493
    Width = 120
    Height = 29
    Caption = 'Place'
    TabOrder = 8
    OnClick = PlaceClicked
  end
  object DismissButton: TButton
    Left = 819
    Top = 493
    Width = 119
    Height = 29
    Caption = 'Close'
    TabOrder = 9
    Cancel = True
    ModalResult = 2
  end
  object SearchTimer: TTimer
    Enabled = False
    Interval = 250
    OnTimer = SearchTimerTick
    Left = 900
    Top = 120
  end
end
