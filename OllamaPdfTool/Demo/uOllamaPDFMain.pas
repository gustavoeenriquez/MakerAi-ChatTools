unit uOllamaPDFMain;

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes, System.Variants, System.JSON, System.Net.HttpClient,
  FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Dialogs,

  uMakerAi.Core, uMakerAi.Chat.Messages, uMakerAi.Chat.Tools, uMakerAi.Chat, uMakerAi.Chat.Ollama, uMakerAi.Ollama.Pdf,

  FMX.Layouts, FMX.Memo.Types, FMX.StdCtrls, FMX.Controls.Presentation, FMX.ScrollBox, FMX.Memo, uMakerAi.Tools.Functions;

type
  TForm19 = class(TForm)
    AiOllamaChat1: TAiOllamaChat;
    Layout1: TLayout;
    Layout2: TLayout;
    Layout3: TLayout;
    Layout4: TLayout;
    Layout5: TLayout;
    Layout6: TLayout;
    MemoPrompt: TMemo;
    BtnAskToIA: TButton;
    MemoChat: TMemo;
    AiOllamaPdfTool1: TAiOllamaPdfTool;
    BtnDirect: TButton;
    OpenDialog1: TOpenDialog;
    ChUseChatTool: TRadioButton;
    ChUseFunctionCalling: TRadioButton;
    LblLog: TLabel;
    ChAttachPDF: TCheckBox;
    ChUseNative: TRadioButton;
    AiFunctions1: TAiFunctions;
    procedure BtnAskToIAClick(Sender: TObject);
    procedure AiOllamaChat1Error(Sender: TObject; const ErrorMsg: string; Exception: Exception; const AResponse: IHTTPResponse);
    procedure AiOllamaChat1ReceiveData(const Sender: TObject; aMsg: TAiChatMessage; AResponse: TJSONObject; aRole, aText: string);
    procedure BtnDirectClick(Sender: TObject);
    procedure ChUseChatToolChange(Sender: TObject);
    procedure ChUseNativeChange(Sender: TObject);
    procedure ChUseFunctionCallingChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure AiFunctions1Functions0PDFToTextConverterAction(Sender: TObject; FunctionAction: TFunctionActionItem; FunctionName: string; ToolCall: TAiToolsFunction; var Handled: Boolean);
  private
    { Private declarations }
  public
    { Public declarations }
  end;

var
  Form19: TForm19;

implementation

{$R *.fmx}

uses
  System.IOUtils;

procedure TForm19.AiFunctions1Functions0PDFToTextConverterAction(
  Sender: TObject;
  FunctionAction: TFunctionActionItem;
  FunctionName: string;
  ToolCall: TAiToolsFunction;
  var Handled: Boolean);
var
  ParamFileName: string;
  TempFileName: string;
  Res: string;
begin
  Handled := True;
  Res := '';

  // 1. Parámetro opcional
  ParamFileName := ToolCall.Params.Values['PDFFileName'];

  // 2. Si viene archivo adjunto (lo normal en Function Calling)
  if ToolCall.AskMsg.MediaFiles.Count > 0 then
  begin
    for var MF in ToolCall.AskMsg.MediaFiles do
    begin
      // 3. Crear nombre temporal aleatorio
      TempFileName :=
        TPath.Combine(
          TPath.GetTempPath,
          TGUID.NewGuid.ToString.Replace('{','').Replace('}','') + '.pdf'
        );

      try
        // 4. Guardar PDF temporal
        MF.SaveToFile(TempFileName);

        // 5. Extraer texto
        Res := AiOllamaPdfTool1.ExtractText(TempFileName);

      finally
        // 6. Eliminar archivo temporal
        if TFile.Exists(TempFileName) then
          TFile.Delete(TempFileName);
      end;
    end;
  end
  else
  // 7. Si no hay MediaFiles pero viene ruta explícita
  if (ParamFileName <> '') and TFile.Exists(ParamFileName) then
  begin
    Res := AiOllamaPdfTool1.ExtractText(ParamFileName);
  end
  else
  begin
    Res := 'No se encontraron archivos PDF para analizar';
  end;

  // 8. Respuesta a la función
  ToolCall.Response := Res;
end;

procedure TForm19.AiOllamaChat1Error(Sender: TObject; const ErrorMsg: string; Exception: Exception; const AResponse: IHTTPResponse);
begin
  ShowMessage(ErrorMsg);
end;

procedure TForm19.AiOllamaChat1ReceiveData(const Sender: TObject; aMsg: TAiChatMessage; AResponse: TJSONObject; aRole, aText: string);
begin
  MemoChat.Lines.Add(aText);
end;

procedure TForm19.BtnAskToIAClick(Sender: TObject);
var
  Prompt, Res: String;
  MF: TAIMediaFile;
  Msg: TAiChatMessage;
begin

  Prompt := MemoPrompt.Lines.Text;

  If ChAttachPDF.IsChecked then
  Begin
    If OpenDialog1.Execute then
    Begin
      MF := TAIMediaFile.Create;
      MF.LoadFromfile(OpenDialog1.FileName);
      Res := AiOllamaChat1.AddMessageAndRun(Prompt, 'user', [MF]);
    End;
  End
  Else
  Begin
    Res := AiOllamaChat1.AddMessageAndRun(Prompt, 'user', []);
  End;

  MemoChat.Lines.Add(Res);
  ChAttachPDF.IsChecked := False;
end;

procedure TForm19.ChUseChatToolChange(Sender: TObject);
begin
  // Esta funcionalidad activa el orquestador para dispararse desde un modelo
  // pequeño que no tiene la funcionalidad de PDF y tampoco Function Calling.
  // o no se quiere pasar todo el texto directamente por el modelo.

  LblLog.Text := 'Uitlizando Chat Tool';
  ChAttachPDF.IsChecked := True;
  MemoPrompt.Lines.Text := 'Extrae el texto del PDF Adjunto';

  AiOllamaChat1.PdfTool := AiOllamaPdfTool1; // Asigna el tool a ollama para procesar pdf
  AiOllamaChat1.Tool_Active := False; // Este modelo no maneja Function Callings
  AiOllamaChat1.ChatMode := TAiChatMode.cmConversation; // Modo de chat conversación
  AiOllamaChat1.ChatMediaSupports := []; // el modelo no maneja ningún medio por defecto
  AiOllamaChat1.EnabledFeatures := [TAiChatMediaSupport.Tcm_Pdf]; // El usuario espera que retorne el contenido del pdf
  AiOllamaChat1.NativeInputFiles := []; // El modelo espera no espera un pdf de forma nativa, lo procesa el tool

end;

procedure TForm19.ChUseFunctionCallingChange(Sender: TObject);
begin
  // Esta funcionalidad utiliza la función que está definida en el TAIFunctions
  // la ventaja que la IA decide cuando utilizarla
  // Desventaja más lento y la IA puede interpretar el texto del pdf antes de entregarlo

  LblLog.Text := 'Uitlizando Function Calling';
  ChAttachPDF.IsChecked := True;
  MemoPrompt.Lines.Text := 'Extrae el texto del PDF Adjunto';

  AiOllamaChat1.PdfTool := Nil; // No Necesita este parámetro
  AiOllamaChat1.Tool_Active := True; // Este modelo SI maneja Function Callings
  AiOllamaChat1.ChatMode := TAiChatMode.cmConversation; // Modo de chat conversación
  AiOllamaChat1.ChatMediaSupports := []; // el modelo no maneja ningún medio por defecto
  AiOllamaChat1.EnabledFeatures := [TAiChatMediaSupport.Tcm_Pdf]; // El usuario espera que retorne el contenido del pdf
  AiOllamaChat1.NativeInputFiles := []; // El modelo no espera un pdf de entrada, lo procesa el tool
end;

procedure TForm19.ChUseNativeChange(Sender: TObject);
begin
  // Esta funcionalidad es nativa del modelo de IA
  // la ventaja es que es mucho más preciso y utiliza el modo nativo de la IA
  // Desventaja Costoso que el modelo local

  // OBSERVACIÓN:  Si el modelo no maneja pdf por defecto dará un error la ejecución

  LblLog.Text := 'Uitlizando Native pdf support';
  ChAttachPDF.IsChecked := True;
  MemoPrompt.Lines.Text := 'Extrae el texto del PDF Adjunto';

  AiOllamaChat1.PdfTool := Nil; // No Necesita este parámetro
  AiOllamaChat1.Tool_Active := False; // Este modelo SI maneja Function Callings
  AiOllamaChat1.ChatMode := TAiChatMode.cmConversation; // Modo de chat conversación
  AiOllamaChat1.ChatMediaSupports := [TAiChatMediaSupport.Tcm_Pdf]; // el modelo SI maneja pdf por defecto
  AiOllamaChat1.EnabledFeatures := [TAiChatMediaSupport.Tcm_Pdf]; // El usuario espera que retorne el contenido del pdf
  AiOllamaChat1.NativeInputFiles := [TAiFileCategory.Tfc_Pdf]; // El modelo espera un pdf de entrada
end;

procedure TForm19.FormCreate(Sender: TObject);
begin
  ChUseChatTool.IsChecked := True;
end;

procedure TForm19.BtnDirectClick(Sender: TObject);
Var
  Res: String;
begin
  // Esta función llama directamete el Tool no utiliza el Chat principal para elproceso
  // Es posible llamarlo desde cualquier aplicación directamente

  If OpenDialog1.Execute then
  Begin
    Res := AiOllamaPdfTool1.ExtractText(OpenDialog1.FileName);
    MemoChat.Lines.Add(Res);
  End;
end;

end.
