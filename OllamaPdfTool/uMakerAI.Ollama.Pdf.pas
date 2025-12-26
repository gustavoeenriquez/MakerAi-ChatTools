unit uMakerAI.Ollama.Pdf;

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Threading,
  System.JSON, System.Generics.Collections, System.StrUtils,
  uMakerAI.Core,
  uMakerAI.Chat.Tools,
  uMakerAI.Chat.Messages,
  uGhostscriptPDF,
  uMakerAI.Ollama.Ocr;

type
  TOnPdfOcrProgress = procedure(Sender: TObject; CurrentPage, TotalPages: Integer; const StatusMsg: string) of object;

  TAiOllamaPdfTool = class(TAiPdfToolBase)
  private
    FUrl: string;
    FModel: string;
    FPrompt: string;
    FDPI: Integer;
    FGhostscriptPath: string;
    FOnProgress: TOnPdfOcrProgress;

    function InternalRunPdfOcr(aMediaFile: TAiMediaFile; ResMsg, AskMsg: TAiChatMessage; const AOverridePrompt: string): string;
  protected
    procedure ExecutePdfAnalysis(aMediaFile: TAiMediaFile; ResMsg, AskMsg: TAiChatMessage); override;
  public
    constructor Create(AOwner: TComponent); override;

    { --- MÉTODOS DE INSTANCIA (Sobrecargados) --- }

    // 1. Procesar por ruta de archivo
    function ExtractText(const APdfPath: string): string; overload;
    function ExtractText(const APdfPath: string; const APrompt: string): string; overload;

    // 2. Procesar por Stream (Útil para bases de datos o archivos en memoria)
    function ExtractText(AStream: TStream; const AFileName: string): string; overload;
    function ExtractText(AStream: TStream; const AFileName: string; const APrompt: string): string; overload;

    { --- MÉTODO DE CLASE (Standalone) --- }
    class function ExtractTextFromFile(const APdfPath: string; const APrompt: string = ''; const AUrl: string = ''; const AModel: string = ''; const ADPI: Integer = 300; AOnProgress: TOnPdfOcrProgress = nil; ASender: TObject = nil): string;

  published
    property Url: string read FUrl write FUrl;
    property Model: string read FModel write FModel;
    property Prompt: string read FPrompt write FPrompt;
    property DPI: Integer read FDPI write FDPI default 300;
    property GhostscriptPath: string read FGhostscriptPath write FGhostscriptPath;
    property OnProgress: TOnPdfOcrProgress read FOnProgress write FOnProgress;
  end;

procedure Register;

implementation

procedure Register;
begin
  RegisterComponents('MakerAI', [TAiOllamaPdfTool]);
end;

{ TAiOllamaPdfTool }

constructor TAiOllamaPdfTool.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FUrl := 'http://localhost:11434/';
  FModel := 'deepseek-ocr';
  FPrompt := 'extract all';
  FDPI := 300;
  try
    FGhostscriptPath := TGhostscriptPDF.FindGhostscriptPath;
  except
    FGhostscriptPath := '';
  end;
end;

{ Implementaciones de ExtractText (Instancia) }

function TAiOllamaPdfTool.ExtractText(const APdfPath: string): string;
begin
  Result := ExtractText(APdfPath, FPrompt);
end;

function TAiOllamaPdfTool.ExtractText(const APdfPath: string; const APrompt: string): string;
begin
  Result := ExtractTextFromFile(APdfPath, APrompt, FUrl, FModel, FDPI, FOnProgress, Self);
end;

function TAiOllamaPdfTool.ExtractText(AStream: TStream; const AFileName: string): string;
begin
  Result := ExtractText(AStream, AFileName, FPrompt);
end;

function TAiOllamaPdfTool.ExtractText(AStream: TStream; const AFileName: string; const APrompt: string): string;
var
  TempPath: string;
  FileStream: TFileStream;
begin
  Result := '';
  if not Assigned(AStream) then
    Exit;

  // Creamos una ruta temporal con el nombre de archivo proporcionado
  TempPath := TPath.Combine(TPath.GetTempPath, AFileName);

  // Guardamos el contenido del Stream a un archivo físico temporal
  FileStream := TFileStream.Create(TempPath, fmCreate);
  try
    AStream.Position := 0;
    FileStream.CopyFrom(AStream, AStream.Size);
  finally
    FileStream.Free;
  end;

  try
    // Procesamos el archivo temporal usando la lógica ya existente
    Result := ExtractText(TempPath, APrompt);
  finally
    // IMPORTANTE: Limpiamos el archivo temporal de PDF
    if TFile.Exists(TempPath) then
      TFile.Delete(TempPath);
  end;
end;

{ Método de Clase Estático }

class function TAiOllamaPdfTool.ExtractTextFromFile(const APdfPath: string; const APrompt, AUrl, AModel: string; const ADPI: Integer; AOnProgress: TOnPdfOcrProgress; ASender: TObject): string;
var
  GS: TGhostscriptPDF;
  PDFInfo: TPDFInfo;
  I: Integer;
  TempImg: string;
  PageText: string;
  FullText: TStringBuilder;
  LUrl, LModel, LPrompt: string;
begin
  Result := '';
  if not FileExists(APdfPath) then
    Exit;

  LUrl := IfThen(AUrl.IsEmpty, 'http://localhost:11434/', AUrl);
  LModel := IfThen(AModel.IsEmpty, 'deepseek-ocr', AModel);
  LPrompt := IfThen(APrompt.IsEmpty, 'extract all', APrompt);

  // IMPORTANTE: El prompt es muy sensible en este ocr  debe ir en minuscula y con un espacio inicial
  // si se cambia el prompt es posible que no funcione correctamente.
  FullText := TStringBuilder.Create;
  GS := TGhostscriptPDF.Create;
  try
    GS.DefaultDPI := ADPI;
    GS.DefaultOutputPath := TPath.GetTempPath;

    PDFInfo := GS.GetPDFInfo(APdfPath);
    if not PDFInfo.Valid then
      Exit;

    for I := 1 to PDFInfo.PageCount do
    begin
      if Assigned(AOnProgress) then
        AOnProgress(ASender, I, PDFInfo.PageCount, Format('Procesando página %d de %d...', [I, PDFInfo.PageCount]));

      TempImg := GS.ConvertPageToImage(APdfPath, I, ifPNG);
      if not TempImg.IsEmpty then
        try
          PageText := TAiOllamaOcrTool.ExtractTextFromFile(TempImg, LPrompt, LUrl);

          FullText.AppendLine(Format('--- PÁGINA %d ---', [I]));
          FullText.AppendLine(PageText);
          FullText.AppendLine;
        finally
          if TFile.Exists(TempImg) then
            TFile.Delete(TempImg);
        end;
    end;
    Result := FullText.ToString;
  finally
    GS.Free;
    FullText.Free;
  end;
end;

{ Integración con MakerAi Framework }

procedure TAiOllamaPdfTool.ExecutePdfAnalysis(aMediaFile: TAiMediaFile; ResMsg, AskMsg: TAiChatMessage);
begin
  if IsAsync then
    TTask.Run(
      procedure
      begin
        InternalRunPdfOcr(aMediaFile, ResMsg, AskMsg, AskMsg.Prompt);
      end)
  else
    InternalRunPdfOcr(aMediaFile, ResMsg, AskMsg, AskMsg.Prompt);
end;

function TAiOllamaPdfTool.InternalRunPdfOcr(aMediaFile: TAiMediaFile; ResMsg, AskMsg: TAiChatMessage; const AOverridePrompt: string): string;
var
  LFinalPrompt: string;
begin
  LFinalPrompt := IfThen(AOverridePrompt.IsEmpty, FPrompt, AOverridePrompt);

  // Usamos el nuevo método de Stream del componente para procesar el MediaFile
  // Esto maneja automáticamente la creación y borrado del temporal.
  Result := ExtractText(aMediaFile.Content, aMediaFile.filename, LFinalPrompt);

  Var
  S := StringReplace(AskMsg.Prompt + sLineBreak + 'PDF Data is ' + Result, #$D#$A, '\n', [rfReplaceAll]);
  S := StringReplace(S, #$D, '\n', [rfReplaceAll]);
  S := StringReplace(S, #$A, '\n', [rfReplaceAll]);

  AskMsg.Prompt := S;

  ResMsg.Content := Result;
  ResMsg.Prompt := Result;
  ResMsg.Role := 'assistant';
  ResMsg.Model := FModel;
  aMediaFile.Procesado := True;
  aMediaFile.Transcription := Result;

  ReportDataEnd(ResMsg, 'assistant', Result);
  ReportState(acsFinished, 'Análisis PDF completado');
end;

end.
