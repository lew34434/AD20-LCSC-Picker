var
    Parts: TStringList;
    Matches: TStringList;
    RequestedPart: Integer;
    Ready: Boolean;
    OnlineMode: Boolean;
    CatalogNote: String;
    OnlinePollsRemaining: Integer;
    OnlineJob, OnlineQuery, OnlinePackage, LibraryImportCode: String;
    UpdatingResults: Boolean;

function PartField(Row, Column: Integer): String;
var
    S: String;
    Separator: Integer;
begin
    Result := '';
    if (Row < 0) or (Row >= Parts.Count) then Exit;
    S := Parts[Row];
    while Column > 0 do
    begin
        Separator := Pos('|', S);
        if Separator = 0 then Exit;
        Delete(S, 1, Separator);
        Column := Column - 1;
    end;
    Separator := Pos('|', S);
    if Separator > 0 then S := Copy(S, 1, Separator - 1);
    Result := S;
end;

procedure LoadSampleParts;
begin
    // C-number | MPN | brand | package | value | tolerance | voltage | dielectric | product ID
    Parts.Add('C5137636|FCC0603B104K500CT|FOJAN|0603|100nF|10%|50V|X7R|5747088');
    Parts.Add('C3012381|CSA0603X7R104K500JT|HRE|0603|100nF|10%|50V|X7R|3517029');
    Parts.Add('C2222765|C0603X104K5RECAUTO|KEMET|0603|100nF|10%|50V|X7R|2314842');
    Parts.Add('C5137565|FCC0603X106K100CT|FOJAN|0603|10uF|10%|10V|X5R|5747017');
end;

function ProductUrl(Row: Integer): String;
begin
    if PartField(Row, 8) = '' then
        Result := 'https://www.lcsc.com/product-detail/' + PartField(Row, 0) + '.html'
    else
        Result := 'https://item.szlcsc.com/' + PartField(Row, 8) + '.html';
end;

function UriByte(Value: Integer): String;
var
    Digits: String;
begin
    Digits := '0123456789ABCDEF';
    Result := '%' + Copy(Digits, Value div 16 + 1, 1) +
        Copy(Digits, Value mod 16 + 1, 1);
end;

function EncodeQuery(S: String): String;
var
    I, C, LowSurrogate: Integer;
begin
    Result := '';
    I := 1;
    while I <= Length(S) do
    begin
        C := Ord(S[I]);
        if (C >= 55296) and (C <= 56319) and (I < Length(S)) then
        begin
            LowSurrogate := Ord(S[I + 1]);
            if (LowSurrogate >= 56320) and (LowSurrogate <= 57343) then
            begin
                C := 65536 + (C - 55296) * 1024 + LowSurrogate - 56320;
                I := I + 1;
            end;
        end;
        if ((C >= 48) and (C <= 57)) or ((C >= 65) and (C <= 90)) or
           ((C >= 97) and (C <= 122)) or (C = 45) or (C = 46) or
           (C = 95) or (C = 126) then
            Result := Result + S[I]
        else if C < 128 then
            Result := Result + UriByte(C)
        else if C < 2048 then
            Result := Result + UriByte(192 + C div 64) + UriByte(128 + C mod 64)
        else if C < 65536 then
            Result := Result + UriByte(224 + C div 4096) +
                UriByte(128 + (C div 64) mod 64) + UriByte(128 + C mod 64)
        else
            Result := Result + UriByte(240 + C div 262144) +
                UriByte(128 + (C div 4096) mod 64) +
                UriByte(128 + (C div 64) mod 64) + UriByte(128 + C mod 64);
        I := I + 1;
    end;
end;

function CatalogFolder: String;
begin
    Result := '{LCSC_INSTALL_DIRECTORY}';
end;

function CatalogHelper: String;
begin
    Result := CatalogFolder + 'LcscCatalog.exe';
end;

function SelectedLibraryFolder: String;
var
    Folder, Configuration: String;
    Lines: TStringList;
begin
    Folder := CatalogFolder;
    Result := Folder + 'selected-library\';
    Configuration := Folder + 'selected-library.path';
    if not FileExists(Configuration) then Exit;
    Lines := TStringList.Create;
    try
        Lines.LoadFromFile(Configuration);
        if Lines.Count = 0 then Exit;
        Folder := Trim(Lines[0]);
        if Folder = '' then Exit;
        Result := Folder;
        if Result[Length(Result)] <> '\' then Result := Result + '\';
    finally
        Lines.Free;
    end;
end;

function SavedLibraryPath(Extension: String): String;
begin
    Result := SelectedLibraryFolder + 'SelectedParts.' + Extension;
end;

function SavedModelField(Code: String; Index: Integer): String;
var
    Receipt: TStringList;
    Path: String;
begin
    Result := '';
    Path := SelectedLibraryFolder + Code + '.ready';
    if not FileExists(Path) or not FileExists(SavedLibraryPath('SchLib')) or
       not FileExists(SavedLibraryPath('PcbLib')) then Exit;
    Receipt := TStringList.Create;
    try
        Receipt.LoadFromFile(Path);
        if Receipt.Count = 2 then Result := Trim(Receipt[Index]);
    finally
        Receipt.Free;
    end;
end;

procedure OpenExternalProduct(Url: String);
var
    ErrorCode: Integer;
begin
    ErrorCode := RunApplication('"' + CatalogHelper + '" open "' + Url + '"');
    if ErrorCode <> 0 then ShowMessage(Url);
end;

function SampleLibrary: String;
begin
    Result := 'C:\Users\Public\Documents\Altium\AD20\Examples\SpiritLevel-SL1\Libraries\SpiritLevel_2E.SchLib';
end;

function SampleFootprintLibrary: String;
begin
    Result := ExtractFilePath(SampleLibrary) + 'Spirit_Level_Project.PcbLib';
end;

function SampleLibrariesPresent: Boolean;
begin
    Result := FileExists(SampleLibrary) and FileExists(SampleFootprintLibrary);
end;

function EnsureProjectFootprintLibrary(Path: String): Boolean;
var
    Workspace: IWorkspace;
    Project: IProject;
    Sheet: ISch_Document;
begin
    Result := False;
    if not FileExists(Path) then
    begin
        ShowMessage('PCB footprint library is missing: ' + Path);
        Exit;
    end;
    if SchServer = Nil then Exit;
    Sheet := SchServer.GetCurrentSchDocument;
    if Sheet = Nil then Exit;
    Workspace := GetWorkspace;
    if Workspace = Nil then Exit;
    Project := Workspace.DM_FocusedProject;
    if Project <> Nil then
        if UpperCase(ExtractFileExt(Project.DM_ProjectFullPath)) = '.PRJPCB' then
            if Project.DM_IndexOfSourceDocument(Sheet.DocumentName) >= 0 then
            begin
                if Project.DM_IndexOfSourceDocument(Path) < 0 then
                    Project.DM_AddSourceDocument(Path);
                Result := Project.DM_IndexOfSourceDocument(Path) >= 0;
                if not Result then ShowMessage('The PCB library could not be added to the project.');
                Exit;
            end;
    ShowMessage('Activate a schematic that belongs to a PCB project before linking the footprint library.');
end;

procedure LinkProjectFootprints;
begin
    if EnsureProjectFootprintLibrary(SampleFootprintLibrary) then
        ShowMessage('Project library linked. Save the PCB project and run Design > Update PCB.');
end;

function SelectedPart: Integer;
var
    Index: Integer;
begin
    Result := -1;
    Index := LcscPickerForm.ResultList.ItemIndex;
    if (Index >= 0) and (Index < Matches.Count) then
        Result := StrToInt(Matches[Index]);
end;

function NormalizeQuery(S: String): String;
var
    I: Integer;
begin
    Result := '';
    S := UpperCase(S);
    for I := 1 to Length(S) do
        if (S[I] <> ' ') and (S[I] <> #9) then Result := Result + S[I];
end;

function PassesFilter(Filter, Value: String): Boolean;
begin
    Result := (Trim(Filter) = '') or
              (NormalizeQuery(Filter) = NormalizeQuery(Value));
end;

function MatchesSearch(Query, Haystack: String): Boolean;
var
    Delimiter: Integer;
    WordText: String;
begin
    Result := False;
    Query := Trim(UpperCase(Query));
    while Query <> '' do
    begin
        Delimiter := Pos(' ', Query);
        if Delimiter = 0 then Delimiter := Length(Query) + 1;
        WordText := Copy(Query, 1, Delimiter - 1);
        if Pos(WordText, Haystack) = 0 then Exit;
        Delete(Query, 1, Delimiter);
        Query := Trim(Query);
    end;
    Result := True;
end;

procedure UpdateDetails;
var
    Row: Integer;
    HasSelection, ShowModel: Boolean;
    Model: String;
begin
    Row := SelectedPart;
    HasSelection := Row >= 0;
    ShowModel := HasSelection and not OnlineMode;
    LcscPickerForm.ProductButton.Enabled := HasSelection;
    LcscPickerForm.PlaceButton.Enabled := ShowModel and SampleLibrariesPresent and
        LcscPickerForm.OnlineSearchButton.Enabled;
    LcscPickerForm.PlaceButton.Caption := 'Place';
    LcscPickerForm.SymbolLabel.Visible := ShowModel;
    LcscPickerForm.SymbolPreview.Visible := ShowModel;
    LcscPickerForm.PadPreview.Visible := ShowModel;
    LcscPickerForm.PreviewNote.Visible := ShowModel;
    LcscPickerForm.DescriptionLabel.Visible := OnlineMode and HasSelection;
    LcscPickerForm.DescriptionLabel.Caption := '';
    LcscPickerForm.ModelLabel.Caption := '';
    LcscPickerForm.SpecLabel.Caption := '';
    LcscPickerForm.CodeLabel.Caption := '';
    LcscPickerForm.FootprintLabel.Caption := '';
    if HasSelection then
    begin
        LcscPickerForm.ModelLabel.Caption := PartField(Row, 1);
        LcscPickerForm.CodeLabel.Caption := 'LCSC  ' + PartField(Row, 0);
        if OnlineMode then
        begin
            LcscPickerForm.SpecLabel.Caption := 'Package: ' + PartField(Row, 3);
            if PartField(Row, 10) <> '' then
                LcscPickerForm.SpecLabel.Caption := LcscPickerForm.SpecLabel.Caption +
                    '  |  SMT stock snapshot: ' + PartField(Row, 10);
            LcscPickerForm.DescriptionLabel.Caption := PartField(Row, 9);
            Model := SavedModelField(PartField(Row, 0), 1);
            LcscPickerForm.PlaceButton.Enabled := LcscPickerForm.OnlineSearchButton.Enabled;
            if Model = '' then
            begin
                LcscPickerForm.FootprintLabel.Caption := 'Save the EasyEDA model to the local library.';
                LcscPickerForm.PlaceButton.Caption := 'Save to library';
            end
            else
                LcscPickerForm.FootprintLabel.Caption := 'Saved footprint: ' + Model;
        end
        else
        begin
            LcscPickerForm.SpecLabel.Caption := PartField(Row, 2) + '   ' +
                PartField(Row, 4) + '   +/-' + PartField(Row, 5) + '   ' +
                PartField(Row, 6) + '   ' + PartField(Row, 7);
            LcscPickerForm.FootprintLabel.Caption := 'CC1608-0603   /   pads 1, 2';
        end;
    end;
    LcscPickerForm.SymbolPreview.Invalidate;
    LcscPickerForm.PadPreview.Invalidate;
end;

procedure RefreshResults;
var
    I, OldSelection, NewSelection: Integer;
    Value, CaptionText, Query: String;
begin
    if not Ready then Exit;
    OldSelection := SelectedPart;
    NewSelection := -1;
    Query := LcscPickerForm.SearchEdit.Text;
    Matches.Clear;
    UpdatingResults := True;
    LcscPickerForm.ResultList.Items.BeginUpdate;
    try
        LcscPickerForm.ResultList.Items.Clear;
        for I := 0 to Parts.Count - 1 do
        begin
            Value := PartField(I, 4);
            if OnlineMode or (MatchesSearch(Query, UpperCase(Parts[I])) and
               PassesFilter(LcscPickerForm.PackageEdit.Text, PartField(I, 3)) and
               PassesFilter(LcscPickerForm.ValueEdit.Text, Value) and
               PassesFilter(LcscPickerForm.ToleranceEdit.Text, PartField(I, 5)) and
               PassesFilter(LcscPickerForm.VoltageEdit.Text, PartField(I, 6))) then
            begin
                if I = OldSelection then NewSelection := Matches.Count;
                Matches.Add(IntToStr(I));
                CaptionText := PartField(I, 1) + '    ' + PartField(I, 0) +
                    '    ' + PartField(I, 3) + '    ' + Value + '  ' + PartField(I, 6);
                LcscPickerForm.ResultList.Items.Add(CaptionText);
            end;
        end;
    finally
        LcscPickerForm.ResultList.Items.EndUpdate;
    end;
    if (NewSelection < 0) and (Matches.Count > 0) then NewSelection := 0;
    try
        LcscPickerForm.ResultList.ItemIndex := NewSelection;
    finally
        UpdatingResults := False;
    end;
    LcscPickerForm.StatusLabel.Caption := IntToStr(Matches.Count) + ' matches  |  ' + CatalogNote;
    if not OnlineMode and not SampleLibrariesPresent then
        LcscPickerForm.StatusLabel.Caption := LcscPickerForm.StatusLabel.Caption + '  |  AD sample libraries missing';
    UpdateDetails;
end;

procedure TLcscPickerForm.FilterChanged(Sender: TObject);
begin
    if not OnlineMode then RefreshResults;
end;

procedure SetCatalogMode(IsOnline: Boolean);
begin
    OnlineMode := IsOnline;
    LcscPickerForm.ValueEdit.Enabled := not IsOnline;
    LcscPickerForm.ToleranceEdit.Enabled := not IsOnline;
    LcscPickerForm.VoltageEdit.Enabled := not IsOnline;
    if IsOnline then LcscPickerForm.ResultHeading.Caption := 'ONLINE RESULTS'
    else LcscPickerForm.ResultHeading.Caption := 'LOCAL SAMPLES  /  MLCC';
end;

procedure FinishOnlineSearch;
begin
    LcscPickerForm.SearchTimer.Enabled := False;
    LcscPickerForm.OnlineSearchButton.Enabled := True;
    LcscPickerForm.LocalSamplesButton.Enabled := True;
    LcscPickerForm.ResultList.Enabled := True;
end;

function NewCatalogJob(ParentFolder: String): String;
var
    Path: String;
begin
    Path := ParentFolder + 'catalog-cache\';
    if not DirectoryExists(Path) then MkDir(Path);
    Result := Path + 'part-' + FormatDateTime('yyyymmddhhnnsszzz', Now) +
        '-' + IntToStr(Random(1000000));
end;

procedure StartLibraryImport(Code: String);
var
    ErrorCode: Integer;
begin
    if not LcscPickerForm.OnlineSearchButton.Enabled then Exit;
    if SavedModelField(Code, 0) <> '' then Exit;
    if not FileExists(CatalogHelper) then
    begin
        LcscPickerForm.StatusLabel.Caption := 'Library helper is missing.';
        Exit;
    end;
    try
        OnlineJob := NewCatalogJob(CatalogFolder);
        ErrorCode := RunApplication('"' + CatalogHelper + '" cache ' + Code + ' "' + OnlineJob + '"');
        if ErrorCode <> 0 then
        begin
            LcscPickerForm.StatusLabel.Caption := 'Library import could not start.';
            Exit;
        end;
    except
        LcscPickerForm.StatusLabel.Caption := 'Library import could not start.';
        Exit;
    end;
    LibraryImportCode := Code;
    LcscPickerForm.StatusLabel.Caption := 'Saving ' + Code + ' to the selected-parts library...';
    LcscPickerForm.OnlineSearchButton.Enabled := False;
    LcscPickerForm.LocalSamplesButton.Enabled := False;
    LcscPickerForm.ResultList.Enabled := False;
    LcscPickerForm.PlaceButton.Enabled := False;
    OnlinePollsRemaining := 192;
    LcscPickerForm.SearchTimer.Enabled := True;
end;

procedure TLcscPickerForm.SearchOnlineClicked(Sender: TObject);
var
    Request: TStringList;
    ErrorCode: Integer;
begin
    if not Ready or not LcscPickerForm.OnlineSearchButton.Enabled then Exit;
    OnlineQuery := Trim(LcscPickerForm.SearchEdit.Text);
    OnlinePackage := Trim(LcscPickerForm.PackageEdit.Text);
    if (Length(OnlineQuery) < 2) or (Length(OnlineQuery) > 120) or
        (Length(OnlinePackage) > 80) then
    begin
        ShowMessage('Enter 2 to 120 characters. The package filter is optional.');
        Exit;
    end;
    if not FileExists(CatalogHelper) then
    begin
        LcscPickerForm.StatusLabel.Caption := 'Online catalog helper is missing.';
        Exit;
    end;
    Request := TStringList.Create;
    try
        try
            OnlineJob := NewCatalogJob(CatalogFolder);
            Request.Add(EncodeQuery(OnlineQuery));
            Request.Add(EncodeQuery(OnlinePackage));
            Request.SaveToFile(OnlineJob + '.request');
            ErrorCode := RunApplication('"' + CatalogHelper + '" search "' + OnlineJob + '"');
            if ErrorCode <> 0 then
            begin
                LcscPickerForm.StatusLabel.Caption := 'Online catalog helper could not start.';
                Exit;
            end;
        except
            LcscPickerForm.StatusLabel.Caption := 'Online catalog request could not start.';
            Exit;
        end;
    finally
        Request.Free;
    end;
    LcscPickerForm.StatusLabel.Caption := 'Searching online...';
    LibraryImportCode := '';
    LcscPickerForm.OnlineSearchButton.Enabled := False;
    LcscPickerForm.LocalSamplesButton.Enabled := False;
    LcscPickerForm.PlaceButton.Enabled := False;
    OnlinePollsRemaining := 76;
    LcscPickerForm.SearchTimer.Enabled := True;
end;

procedure TLcscPickerForm.SearchTimerTick(Sender: TObject);
var
    Response: TStringList;
    I: Integer;
    ImportedCode: String;
begin
    // Disarm before reading files or updating controls. An AD script runtime
    // error must not re-enter this event while its error dialog is open.
    LcscPickerForm.SearchTimer.Enabled := False;
    if not Ready then Exit;
    if not FileExists(OnlineJob + '.result') then
    begin
        OnlinePollsRemaining := OnlinePollsRemaining - 1;
        if OnlinePollsRemaining <= 0 then
        begin
            FinishOnlineSearch;
            UpdateDetails;
            if LibraryImportCode <> '' then
                LcscPickerForm.StatusLabel.Caption := 'Library import timed out. Select the part again.'
            else
                LcscPickerForm.StatusLabel.Caption := 'Online search timed out. Previous results retained.';
            LibraryImportCode := '';
        end
        else
            LcscPickerForm.SearchTimer.Enabled := True;
        Exit;
    end;
    ImportedCode := LibraryImportCode;
    LibraryImportCode := '';
    FinishOnlineSearch;
    UpdateDetails;
    Response := TStringList.Create;
    try
        try
            Response.LoadFromFile(OnlineJob + '.result');
            if Response.Count = 0 then
            begin
                LcscPickerForm.StatusLabel.Caption := 'Online catalog response is empty.';
                Exit;
            end;
            if (Response[0] <> 'OK') and (Copy(Response[0], 1, 3) <> 'OK|') then
            begin
                LcscPickerForm.StatusLabel.Caption := Copy(Response[0], 1, 75);
                Exit;
            end;
            if ImportedCode <> '' then
            begin
                UpdateDetails;
                if SavedModelField(ImportedCode, 0) <> '' then
                    LcscPickerForm.StatusLabel.Caption := ImportedCode + ' saved in SelectedParts.'
                else
                    LcscPickerForm.StatusLabel.Caption := 'Could not verify the saved symbol and footprint.';
                Exit;
            end;
            Parts.Clear;
            Matches.Clear;
            for I := 1 to Response.Count - 1 do Parts.Add(Response[I]);
            SetCatalogMode(True);
            if Copy(Response[0], 1, 3) = 'OK|' then
                CatalogNote := Copy(Response[0], 4, 75)
            else if PartField(0, 11) = 'EasyEDA' then
                CatalogNote := 'EasyEDA: ' + OnlineQuery
            else
                CatalogNote := 'JLCSearch: ' + OnlineQuery;
            if OnlinePackage <> '' then CatalogNote := CatalogNote + '  /  ' + OnlinePackage;
            RefreshResults;
        except
            LcscPickerForm.StatusLabel.Caption := 'Could not read the online results.';
        end;
    finally
        Response.Free;
        DeleteFile(OnlineJob + '.result');
    end;
end;

procedure TLcscPickerForm.LocalSamplesClicked(Sender: TObject);
begin
    if not Ready then Exit;
    Ready := False;
    Parts.Clear;
    Matches.Clear;
    LoadSampleParts;
    SetCatalogMode(False);
    CatalogNote := 'Offline sample catalog';
    LcscPickerForm.SearchEdit.Text := '';
    LcscPickerForm.PackageEdit.Text := '';
    LcscPickerForm.ValueEdit.Text := '';
    LcscPickerForm.ToleranceEdit.Text := '';
    LcscPickerForm.VoltageEdit.Text := '';
    Ready := True;
    RefreshResults;
end;

procedure TLcscPickerForm.ResultClicked(Sender: TObject);
var
    Row: Integer;
begin
    if not Ready or UpdatingResults then Exit;
    UpdateDetails;
    Row := SelectedPart;
    if OnlineMode and (Row >= 0) then StartLibraryImport(PartField(Row, 0));
end;

procedure TLcscPickerForm.DrawResult(Control: TWinControl; Index: Integer;
    Bounds: TRect; State: TOwnerDrawState);
var
    Canvas: TCanvas;
    Row: Integer;
begin
    Canvas := LcscPickerForm.ResultList.Canvas;
    Canvas.FillRect(Bounds);
    if not Ready then Exit;
    if (Index < 0) or (Index >= Matches.Count) then Exit;
    Row := StrToInt(Matches[Index]);
    Canvas.TextOut(Bounds.Left + 12, Bounds.Top + 9, PartField(Row, 1));
    Canvas.TextOut(Bounds.Left + 410, Bounds.Top + 9, PartField(Row, 0));
    Canvas.TextOut(Bounds.Left + 12, Bounds.Top + 31,
        PartField(Row, 2) + '   |   ' + PartField(Row, 3) + '   |   ' +
        PartField(Row, 4) + '   +/-' + PartField(Row, 5) + '   ' +
        PartField(Row, 6) + '   ' + PartField(Row, 7));
end;

procedure TLcscPickerForm.ClearClicked(Sender: TObject);
begin
    if OnlineMode then
    begin
        LcscPickerForm.SearchEdit.Text := '';
        LcscPickerForm.PackageEdit.Text := '';
        LcscPickerForm.SearchEdit.SetFocus;
        Exit;
    end;
    Ready := False;
    LcscPickerForm.SearchEdit.Text := '';
    LcscPickerForm.PackageEdit.Text := '';
    LcscPickerForm.ValueEdit.Text := '';
    LcscPickerForm.ToleranceEdit.Text := '';
    LcscPickerForm.VoltageEdit.Text := '';
    Ready := True;
    RefreshResults;
end;

procedure TLcscPickerForm.PaintSymbol(Sender: TObject);
var
    Canvas: TCanvas;
begin
    Canvas := LcscPickerForm.SymbolPreview.Canvas;
    Canvas.Brush.Color := $00F3F5F7;
    Canvas.FillRect(Rect(0, 0, 286, 94));
    if not Ready or OnlineMode then Exit;
    if SelectedPart < 0 then Exit;
    Canvas.Pen.Color := $006D4425;
    Canvas.Pen.Width := 2;
    Canvas.MoveTo(54, 44);
    Canvas.LineTo(133, 44);
    Canvas.MoveTo(133, 25);
    Canvas.LineTo(133, 64);
    Canvas.MoveTo(153, 25);
    Canvas.LineTo(153, 64);
    Canvas.MoveTo(153, 44);
    Canvas.LineTo(232, 44);
    Canvas.TextOut(52, 56, '1');
    Canvas.TextOut(227, 56, '2');
end;

procedure TLcscPickerForm.PaintPads(Sender: TObject);
var
    Canvas: TCanvas;
begin
    Canvas := LcscPickerForm.PadPreview.Canvas;
    Canvas.Brush.Color := $00F3F5F7;
    Canvas.FillRect(Rect(0, 0, 286, 94));
    if not Ready or OnlineMode then Exit;
    if SelectedPart < 0 then Exit;
    Canvas.Pen.Color := $00A59482;
    Canvas.Rectangle(90, 21, 196, 68);
    Canvas.Brush.Color := $00608ABE;
    Canvas.Pen.Color := $00608ABE;
    Canvas.Rectangle(68, 27, 125, 62);
    Canvas.Rectangle(161, 27, 218, 62);
    Canvas.Font.Color := clWhite;
    Canvas.TextOut(93, 37, '1');
    Canvas.TextOut(186, 37, '2');
end;

procedure TLcscPickerForm.ProductClicked(Sender: TObject);
var
    Row: Integer;
begin
    Row := SelectedPart;
    if Row < 0 then Exit;
    OpenExternalProduct(ProductUrl(Row));
end;

procedure TLcscPickerForm.PlaceClicked(Sender: TObject);
var
    Row: Integer;
begin
    if not Ready or not LcscPickerForm.OnlineSearchButton.Enabled then Exit;
    Row := SelectedPart;
    if Row < 0 then Exit;
    if OnlineMode then
    begin
        if SavedModelField(PartField(Row, 0), 0) = '' then
        begin
            StartLibraryImport(PartField(Row, 0));
            Exit;
        end;
    end
    else if not SampleLibrariesPresent then Exit;
    if SchServer = Nil then
    begin
        ShowMessage('Open a schematic sheet before placing a part.');
        Exit;
    end;
    if SchServer.GetCurrentSchDocument = Nil then
    begin
        ShowMessage('Open and activate a schematic sheet before placing a part.');
        Exit;
    end;
    RequestedPart := Row;
    LcscPickerForm.ModalResult := mrOk;
end;

procedure WriteComponentParameter(Component: ISch_Component; Name, Value: String);
var
    Iterator: ISch_Iterator;
    Parameter: ISch_Parameter;
begin
    Iterator := Component.SchIterator_Create;
    if Iterator = Nil then Exit;
    Parameter := Nil;
    try
        Iterator.AddFilter_ObjectSet(MkSet(eParameter));
        Iterator.SetState_IterationDepth(eIterateFirstLevel);
        Parameter := Iterator.FirstSchObject;
        while Parameter <> Nil do
        begin
            if UpperCase(Parameter.Name) = UpperCase(Name) then Break;
            Parameter := Iterator.NextSchObject;
        end;
    finally
        Component.SchIterator_Destroy(Iterator);
    end;
    if Parameter = Nil then
    begin
        Parameter := SchServer.SchObjectFactory(eParameter, eCreate_GlobalCopy);
        Parameter.Name := Name;
        Parameter.Text := Value;
        Parameter.IsHidden := True;
        Component.AddSchObject(Parameter);
        SchServer.RobotManager.SendMessage(Component.I_ObjectAddress, c_BroadCast,
            SCHM_PrimitiveRegistration, Parameter.I_ObjectAddress);
    end
    else
        Parameter.Text := Value;
end;

procedure SetProductParameters(Component: ISch_Component; Row: Integer; SetComment: Boolean);
begin
    SchServer.RobotManager.SendMessage(Component.I_ObjectAddress, c_BroadCast,
        SCHM_BeginModify, c_NoEventData);
    try
        WriteComponentParameter(Component, 'LCSC Part Number', PartField(Row, 0));
        WriteComponentParameter(Component, 'LCSC Product URL', ProductUrl(Row));
        WriteComponentParameter(Component, 'Manufacturer Part Number', PartField(Row, 1));
        if SetComment then Component.Comment.Text := PartField(Row, 4);
    finally
        SchServer.RobotManager.SendMessage(Component.I_ObjectAddress, c_BroadCast,
            SCHM_EndModify, c_NoEventData);
    end;
end;

procedure LinkSavedFootprint(Component: ISch_Component; ModelName, PcbPath: String);
var
    Iterator: ISch_Iterator;
    Model: ISch_Implementation;
begin
    Iterator := Component.SchIterator_Create;
    if Iterator = Nil then Exit;
    try
        Iterator.AddFilter_ObjectSet(MkSet(eImplementation));
        Model := Iterator.FirstSchObject;
        while Model <> Nil do
        begin
            if (UpperCase(Model.ModelType) = 'PCBLIB') and (Model.ModelName = ModelName) then Break;
            Model := Iterator.NextSchObject;
        end;
    finally
        Component.SchIterator_Destroy(Iterator);
    end;
    if Model = Nil then Exit;
    SchServer.RobotManager.SendMessage(Component.I_ObjectAddress, c_BroadCast,
        SCHM_BeginModify, c_NoEventData);
    try
        // AD20 reads the converter's legacy file kind as UNKNOWN. Register
        // the real PCB library with AD's own model API after placement.
        Model.ClearAllDatafileLinks;
        Model.AddDataFileLink(ModelName, PcbPath, 'PCBLib');
        Model.IsCurrent := True;
    finally
        SchServer.RobotManager.SendMessage(Component.I_ObjectAddress, c_BroadCast,
            SCHM_EndModify, c_NoEventData);
    end;
end;

procedure RepairSelectedFootprint;
var
    Sheet: ISch_Document;
    Iterator: ISch_Iterator;
    Component, Target: ISch_Component;
    LibraryName, PartNumber, ModelName, PcbPath: String;
    PartPosition: Integer;
begin
    if SchServer = Nil then Exit;
    Sheet := SchServer.GetCurrentSchDocument;
    if Sheet = Nil then Exit;
    Target := Nil;
    Iterator := Sheet.SchIterator_Create;
    if Iterator = Nil then Exit;
    try
        Iterator.AddFilter_ObjectSet(MkSet(eSchComponent));
        Component := Iterator.FirstSchObject;
        while Component <> Nil do
        begin
            if Component.Selection then
            begin
                if Target <> Nil then
                begin
                    ShowMessage('Select exactly one component to repair.');
                    Exit;
                end;
                Target := Component;
            end;
            Component := Iterator.NextSchObject;
        end;
    finally
        Sheet.SchIterator_Destroy(Iterator);
    end;
    if Target = Nil then
    begin
        ShowMessage('Select one component placed from SelectedParts.');
        Exit;
    end;
    LibraryName := UpperCase(ExtractFileName(Target.SourceLibraryName));
    PartPosition := Pos('__C', UpperCase(Target.LibReference));
    if (LibraryName <> 'SELECTEDPARTS.SCHLIB') or (PartPosition = 0) then
    begin
        ShowMessage('The selected component was not placed from SelectedParts.');
        Exit;
    end;
    PartNumber := UpperCase(Copy(Target.LibReference, PartPosition + 2, Length(Target.LibReference)));
    ModelName := SavedModelField(PartNumber, 1);
    if ModelName = '' then
    begin
        ShowMessage('The saved footprint for ' + PartNumber + ' was not found.');
        Exit;
    end;
    PcbPath := SavedLibraryPath('PcbLib');
    if not EnsureProjectFootprintLibrary(PcbPath) then Exit;
    SchServer.ProcessControl.PreProcess(Sheet, '');
    try
        LinkSavedFootprint(Target, ModelName, PcbPath);
    finally
        SchServer.ProcessControl.PostProcess(Sheet, '');
    end;
    Sheet.GraphicallyInvalidate;
end;

procedure PlaceSelectedPart(Row: Integer);
var
    Sheet: ISch_Document;
    Iterator: ISch_Iterator;
    Component: ISch_Component;
    BeforePlacement: TStringList;
    Changed: Boolean;
    SymbolName, ModelName, SchPath, PcbPath: String;
begin
    if OnlineMode then
    begin
        SymbolName := SavedModelField(PartField(Row, 0), 0);
        ModelName := SavedModelField(PartField(Row, 0), 1);
        SchPath := SavedLibraryPath('SchLib');
        PcbPath := SavedLibraryPath('PcbLib');
    end
    else
    begin
        SymbolName := 'CAP';
        SchPath := SampleLibrary;
        PcbPath := SampleFootprintLibrary;
    end;
    if SymbolName = '' then Exit;
    if not EnsureProjectFootprintLibrary(PcbPath) then Exit;
    Sheet := SchServer.GetCurrentSchDocument;
    if Sheet = Nil then Exit;
    BeforePlacement := TStringList.Create;
    try
        Iterator := Sheet.SchIterator_Create;
        if Iterator = Nil then Exit;
        try
            Iterator.AddFilter_ObjectSet(MkSet(eSchComponent));
            Component := Iterator.FirstSchObject;
            while Component <> Nil do
            begin
                BeforePlacement.Add(Component.UniqueId);
                Component := Iterator.NextSchObject;
            end;
        finally
            Sheet.SchIterator_Destroy(Iterator);
        end;
        BeforePlacement.Sorted := True;
        IntegratedLibraryManager.PlaceLibraryComponent(SymbolName, SchPath, '');
        Iterator := Sheet.SchIterator_Create;
        if Iterator = Nil then Exit;
        Changed := False;
        try
            Iterator.AddFilter_ObjectSet(MkSet(eSchComponent));
            Component := Iterator.FirstSchObject;
            while Component <> Nil do
            begin
                if (Component.LibReference = SymbolName) and
                   (UpperCase(ExtractFileName(Component.SourceLibraryName)) = UpperCase(ExtractFileName(SchPath))) and
                   (BeforePlacement.IndexOf(Component.UniqueId) < 0) then
                begin
                    if not Changed then
                    begin
                        SchServer.ProcessControl.PreProcess(Sheet, '');
                        Changed := True;
                    end;
                    SetProductParameters(Component, Row, not OnlineMode);
                    if OnlineMode then LinkSavedFootprint(Component, ModelName, PcbPath);
                end;
                Component := Iterator.NextSchObject;
            end;
        finally
            Sheet.SchIterator_Destroy(Iterator);
            if Changed then SchServer.ProcessControl.PostProcess(Sheet, '');
        end;
        if Changed then Sheet.GraphicallyInvalidate;
    finally
        BeforePlacement.Free;
    end;
end;

procedure OpenLcscPicker;
begin
    if Ready then Exit;
    Parts := TStringList.Create;
    Matches := TStringList.Create;
    try
        LoadSampleParts;
        SetCatalogMode(False);
        CatalogNote := 'Offline sample catalog';
        Ready := True;
        RefreshResults;
        repeat
            RequestedPart := -1;
            LcscPickerForm.ActiveControl := LcscPickerForm.SearchEdit;
            LcscPickerForm.ShowModal;
            if RequestedPart >= 0 then
            begin
                if IntegratedLibraryManager = Nil then
                begin
                    ShowMessage('Altium Integrated Library Manager is unavailable.');
                    Exit;
                end;
                try
                    PlaceSelectedPart(RequestedPart);
                except
                    ShowMessage('Altium could not link the project PCB library or start placement.');
                    RequestedPart := -1;
                end;
            end;
        until RequestedPart < 0;
    finally
        Ready := False;
        LibraryImportCode := '';
        FinishOnlineSearch;
        Matches.Free;
        Parts.Free;
    end;
end;
