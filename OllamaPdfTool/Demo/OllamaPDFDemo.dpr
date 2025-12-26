program OllamaPDFDemo;

uses
  System.StartUpCopy,
  FMX.Forms,
  uOllamaPDFMain in 'uOllamaPDFMain.pas' {Form19};

{$R *.res}

begin
  Application.Initialize;
  Application.CreateForm(TForm19, Form19);
  Application.Run;
end.
