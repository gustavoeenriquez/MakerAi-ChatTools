unit uGhostscriptPDF;

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Types, System.StrUtils,
  System.Threading,
  uMakerAi.Utils.system; // Integración con tu unidad de sistema

type
  // Enumeraciones
  TImageFormat = (ifPNG, ifJPEG, ifTIFF, ifBMP);

  TCompressionQuality = (cqScreen, cqEbook, cqPrinter, cqPrepress);

  // Records
  TPDFInfo = record
    PageCount: Integer;
    FileSizeKB: Int64;
    Valid: Boolean;
    RawOutput: string;
  end;

  // Excepciones
  EGhostscriptException = class(Exception);
  EGhostscriptNotFound = class(EGhostscriptException);

  // Eventos
  TProgressEvent = procedure(Sender: TObject; CurrentPage, TotalPages: Integer; const StatusMsg: string) of object;
  TCompleteEvent = procedure(Sender: TObject; const OutputFiles: TStringList; Success: Boolean) of object;
  TErrorEvent = procedure(Sender: TObject; const ErrorMsg: string) of object;

  // Clase principal
  TGhostscriptPDF = class
  private
    FGhostscriptPath: string;
    FDefaultDPI: Integer;
    FDefaultOutputPath: string;
    FLastError: string;
    FIsProcessing: Boolean;
    FOnProgress: TProgressEvent;
    FOnComplete: TCompleteEvent;
    FOnError: TErrorEvent;
    FCancelRequested: Boolean;

    procedure AutoDetectGhostscript;
    function ExecuteGS(const Arguments: string; out FullOutput: string): Boolean;
    function GetDeviceFromFormat(AFormat: TImageFormat): string;
    function GetQualitySettings(Quality: TCompressionQuality): string;
    function BuildOutputFileName(const BasePath: string; PageNum: Integer; AFormat: TImageFormat): string;
    procedure DoProgress(Current, Total: Integer; const Msg: string);
    procedure DoComplete(const Files: TStringList; Success: Boolean);
    procedure DoError(const ErrorMsg: string);
  public
    constructor Create; overload;
    constructor Create(const CustomGSPath: string); overload;
    destructor Destroy; override;

    // Métodos estáticos
    class function FindGhostscriptPath: string;
    class function IsGhostscriptInstalled: Boolean;

    // Información del PDF
    function GetPDFInfo(const PDFFile: string): TPDFInfo;

    // Conversión Síncrona
    function ConvertToImages(const PDFFile: string; AFormat: TImageFormat = ifPNG): TStringList;
    function ConvertPageToImage(const PDFFile: string; PageNumber: Integer; AFormat: TImageFormat = ifPNG; const OutputFile: string = ''): string;
    function ConvertPageRange(const PDFFile: string; FirstPage, LastPage: Integer; AFormat: TImageFormat = ifPNG): TStringList;

    // Conversión con Progreso (Síncrona con feedback)
    function ConvertToImagesWithProgress(const PDFFile: string; AFormat: TImageFormat = ifPNG): TStringList;

    // Conversión Asíncrona
    procedure ConvertToImagesAsync(const PDFFile: string; AFormat: TImageFormat = ifPNG);
    procedure CancelOperation;

    // Utilidades
    function CompressPDF(const InputFile, OutputFile: string; Quality: TCompressionQuality = cqEbook): Boolean;
    function CombinePDFs(const InputFiles: TStrings; const OutputFile: string): Boolean;

    // Propiedades
    property GhostscriptPath: string read FGhostscriptPath write FGhostscriptPath;
    property DefaultDPI: Integer read FDefaultDPI write FDefaultDPI;
    property DefaultOutputPath: string read FDefaultOutputPath write FDefaultOutputPath;
    property LastError: string read FLastError;
    property IsProcessing: Boolean read FIsProcessing;

    // Eventos
    property OnProgress: TProgressEvent read FOnProgress write FOnProgress;
    property OnComplete: TCompleteEvent read FOnComplete write FOnComplete;
    property OnError: TErrorEvent read FOnError write FOnError;
  end;

implementation

{ TGhostscriptPDF }

constructor TGhostscriptPDF.Create;
begin
  inherited Create;
  FDefaultDPI := 300;
  FIsProcessing := False;
  FCancelRequested := False;
  AutoDetectGhostscript;
end;

constructor TGhostscriptPDF.Create(const CustomGSPath: string);
begin
  Create;
  if FileExists(CustomGSPath) then
    FGhostscriptPath := CustomGSPath
  else
    raise EGhostscriptNotFound.CreateFmt('Ghostscript no encontrado en: %s', [CustomGSPath]);
end;

destructor TGhostscriptPDF.Destroy;
begin
  if FIsProcessing then
    CancelOperation;
  inherited;
end;

procedure TGhostscriptPDF.AutoDetectGhostscript;
begin
  FGhostscriptPath := FindGhostscriptPath;
end;

class function TGhostscriptPDF.FindGhostscriptPath: string;
{$IFDEF MSWINDOWS}
var
  Paths: TArray<string>;
  SearchPath: string;
  Files: TStringDynArray;
begin
  Result := '';
  Paths := [TPath.Combine(GetEnvironmentVariable('ProgramFiles'), 'gs'),
            TPath.Combine(GetEnvironmentVariable('ProgramFiles(x86)'), 'gs'),
            'C:\gs'];
  for SearchPath in Paths do
    if TDirectory.Exists(SearchPath) then
    begin
      Files := TDirectory.GetFiles(SearchPath, 'gswin64c.exe', TSearchOption.soAllDirectories);
      if Length(Files) > 0 then Exit(Files[0]);
      Files := TDirectory.GetFiles(SearchPath, 'gswin32c.exe', TSearchOption.soAllDirectories);
      if Length(Files) > 0 then Exit(Files[0]);
    end;
  Result := 'gswin64c.exe';
end;
{$ELSE}
begin
  Result := 'gs';
end;
{$ENDIF}

class function TGhostscriptPDF.IsGhostscriptInstalled: Boolean;
begin
  Result := TFile.Exists(FindGhostscriptPath) or (FindGhostscriptPath = 'gs') or (FindGhostscriptPath = 'gswin64c.exe');
end;

function TGhostscriptPDF.ExecuteGS(const Arguments: string; out FullOutput: string): Boolean;
var
  ProcInfo: TInteractiveProcessInfo;
  FullCmd: string;
  Buffer: array[0..4095] of AnsiChar;
  BytesRead: Integer;
  OutputAccumulator: TStringBuilder;
  ErrAccumulator: TStringBuilder;
  IsStillRunning: Boolean;
begin
  Result := False;
  FullOutput := '';
  FLastError := '';
  OutputAccumulator := TStringBuilder.Create;
  ErrAccumulator := TStringBuilder.Create;

  FullCmd := Format('"%s" %s', [FGhostscriptPath, Arguments]);

  ProcInfo := TUtilsSystem.StartInteractiveProcess(FullCmd);

  if Assigned(ProcInfo) then
  try
    try
      // Bucle persistente
      repeat
        // 1. Verificar si sigue corriendo al INICIO del bucle
        IsStillRunning := ProcInfo.IsRunning;

        if FCancelRequested then
        begin
          ProcInfo.Terminate;
          Exit(False);
        end;

        // 2. LEER STDOUT (Intentar leer siempre, incluso si ya no corre)
        repeat
          BytesRead := ProcInfo.ReadOutput(Buffer, SizeOf(Buffer) - 1);
          if BytesRead > 0 then
          begin
            Buffer[BytesRead] := #0;
            OutputAccumulator.Append(string(AnsiString(Buffer)));
          end;
        until BytesRead <= 0;

        // 3. LEER STDERR
        repeat
          BytesRead := ProcInfo.ReadError(Buffer, SizeOf(Buffer) - 1);
          if BytesRead > 0 then
          begin
            Buffer[BytesRead] := #0;
            ErrAccumulator.Append(string(AnsiString(Buffer)));
          end;
        until BytesRead <= 0;

        // 4. Si el proceso terminó, hacemos una última lectura y salimos
        if not IsStillRunning then
          Break;

        Sleep(1); // Mínima espera para no bloquear el hilo
      until False;

      FullOutput := OutputAccumulator.ToString;
      FLastError := ErrAccumulator.ToString;
      Result := (ProcInfo.ExitCode = 0);

    except
      on E: Exception do FLastError := E.Message;
    end;
  finally
    TUtilsSystem.StopInteractiveProcess(ProcInfo);
    OutputAccumulator.Free;
    ErrAccumulator.Free;
  end;
end;

function TGhostscriptPDF.GetPDFInfo(const PDFFile: string): TPDFInfo;
var
  OutText, Args: string;
begin
  Result.Valid := False;
  Result.PageCount := 0;
  if not FileExists(PDFFile) then Exit;

  // IMPORTANTE: Añadimos -dNOSAFER para permitir que GS lea el archivo
  // desde el comando PostScript
  Args := System.SysUtils.Format('-dNOSAFER -q -dNODISPLAY -c "(%s) (r) file runpdfbegin pdfpagecount = quit"',
    [PDFFile.Replace('\', '/')]);

  if ExecuteGS(Args, OutText) then
  begin
    Result.RawOutput := Trim(OutText);
    Result.PageCount := StrToIntDef(Result.RawOutput, 0);
    Result.FileSizeKB := TFile.GetSize(PDFFile) div 1024;
    Result.Valid := Result.PageCount > 0;
  end;
end;

function TGhostscriptPDF.ConvertPageToImage(const PDFFile: string; PageNumber: Integer;
  AFormat: TImageFormat; const OutputFile: string): string;
var
  Args, OutFile, Dummy: string;
begin
  Result := '';
  if OutputFile <> '' then OutFile := OutputFile
  else OutFile := BuildOutputFileName(PDFFile, PageNumber, AFormat);

  Args := System.SysUtils.Format('-dNOPAUSE -dBATCH -sDEVICE=%s -r%d -dFirstPage=%d -dLastPage=%d -sOutputFile="%s" "%s"',
    [GetDeviceFromFormat(AFormat), FDefaultDPI, PageNumber, PageNumber, OutFile, PDFFile]);

  if ExecuteGS(Args, Dummy) then
    if FileExists(OutFile) then Result := OutFile;
end;

function TGhostscriptPDF.ConvertToImages(const PDFFile: string; AFormat: TImageFormat): TStringList;
var
  Info: TPDFInfo;
  I: Integer;
begin
  Result := TStringList.Create;
  Info := GetPDFInfo(PDFFile);
  if not Info.Valid then Exit;

  for I := 1 to Info.PageCount do
  begin
    if FCancelRequested then Break;
    Result.Add(ConvertPageToImage(PDFFile, I, AFormat));
  end;
end;

function TGhostscriptPDF.ConvertToImagesWithProgress(const PDFFile: string; AFormat: TImageFormat): TStringList;
var
  Info: TPDFInfo;
  I: Integer;
  Img: string;
begin
  Result := TStringList.Create;
  FIsProcessing := True;
  FCancelRequested := False;
  try
    Info := GetPDFInfo(PDFFile);
    if not Info.Valid then begin DoError('PDF inválido.'); Exit; end;

    for I := 1 to Info.PageCount do
    begin
      if FCancelRequested then Break;
      DoProgress(I, Info.PageCount, System.SysUtils.Format('Procesando página %d de %d...', [I, Info.PageCount]));
      Img := ConvertPageToImage(PDFFile, I, AFormat);
      if Img <> '' then Result.Add(Img);
    end;
    DoComplete(Result, not FCancelRequested);
  finally
    FIsProcessing := False;
  end;
end;

procedure TGhostscriptPDF.ConvertToImagesAsync(const PDFFile: string; AFormat: TImageFormat);
begin
  TTask.Run(procedure
    var
      List: TStringList;
    begin
      try
        List := ConvertToImagesWithProgress(PDFFile, AFormat);
        // La lista debe ser liberada por el receptor del evento OnComplete
      except
        on E: Exception do DoError(E.Message);
      end;
    end);
end;

procedure TGhostscriptPDF.CancelOperation;
begin
  FCancelRequested := True;
end;

function TGhostscriptPDF.CompressPDF(const InputFile, OutputFile: string; Quality: TCompressionQuality): Boolean;
var
  Args, Dummy: string;
begin
  Args := System.SysUtils.Format('-sDEVICE=pdfwrite -dCompatibilityLevel=1.4 -dPDFSETTINGS=%s -dNOPAUSE -dBATCH -sOutputFile="%s" "%s"',
    [GetQualitySettings(Quality), OutputFile, InputFile]);
  Result := ExecuteGS(Args, Dummy);
end;

function TGhostscriptPDF.CombinePDFs(const InputFiles: TStrings; const OutputFile: string): Boolean;
var
  Args, Dummy, Files: string;
  I: Integer;
begin
  Files := '';
  for I := 0 to InputFiles.Count - 1 do Files := Files + System.SysUtils.Format('"%s" ', [InputFiles[I]]);
  Args := System.SysUtils.Format('-sDEVICE=pdfwrite -dNOPAUSE -dBATCH -sOutputFile="%s" %s', [OutputFile, Files]);
  Result := ExecuteGS(Args, Dummy);
end;

function TGhostscriptPDF.ConvertPageRange(const PDFFile: string; FirstPage, LastPage: Integer; AFormat: TImageFormat): TStringList;
var
  I: Integer;
  Img: string;
begin
  Result := TStringList.Create;
  for I := FirstPage to LastPage do
  begin
    if FCancelRequested then Break;
    Img := ConvertPageToImage(PDFFile, I, AFormat);
    if Img <> '' then Result.Add(Img);
  end;
end;

// Helpers
function TGhostscriptPDF.GetDeviceFromFormat(AFormat: TImageFormat): string;
begin
  case AFormat of
    ifPNG:   Result := 'png16m';
    ifJPEG:  Result := 'jpeg';
    ifTIFF:  Result := 'tiff24nc';
    ifBMP:   Result := 'bmp16m';
    else     Result := 'png16m';
  end;
end;

function TGhostscriptPDF.GetQualitySettings(Quality: TCompressionQuality): string;
begin
  case Quality of
    cqScreen:   Result := '/screen';
    cqEbook:    Result := '/ebook';
    cqPrinter:  Result := '/printer';
    cqPrepress: Result := '/prepress';
    else        Result := '/ebook';
  end;
end;

function TGhostscriptPDF.BuildOutputFileName(const BasePath: string; PageNum: Integer; AFormat: TImageFormat): string;
var
  Ext, OutputDir, FileName: string;
begin
  case AFormat of
    ifPNG: Ext := '.png'; ifJPEG: Ext := '.jpg'; ifTIFF: Ext := '.tif'; ifBMP: Ext := '.bmp';
    else Ext := '.png';
  end;
  OutputDir := IfThen(FDefaultOutputPath <> '', FDefaultOutputPath, TPath.GetDirectoryName(BasePath));
  FileName := TPath.GetFileNameWithoutExtension(BasePath);
  Result := TPath.Combine(OutputDir, System.SysUtils.Format('%s_page_%d%s', [FileName, PageNum, Ext]));
end;

procedure TGhostscriptPDF.DoProgress(Current, Total: Integer; const Msg: string);
begin
  if Assigned(FOnProgress) then
    TThread.Queue(nil, procedure begin FOnProgress(Self, Current, Total, Msg); end);
end;

procedure TGhostscriptPDF.DoComplete(const Files: TStringList; Success: Boolean);
begin
  if Assigned(FOnComplete) then
    TThread.Queue(nil, procedure begin FOnComplete(Self, Files, Success); end);
end;

procedure TGhostscriptPDF.DoError(const ErrorMsg: string);
begin
  FLastError := ErrorMsg;
  if Assigned(FOnError) then
    TThread.Queue(nil, procedure begin FOnError(Self, ErrorMsg); end);
end;

end.
