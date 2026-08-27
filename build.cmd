@echo off
rem ---------------------------------------------------------------------------
rem  Build CursorTool.exe using the C# compiler bundled with Windows.
rem  No Visual Studio, no .NET SDK, no administrator rights required.
rem ---------------------------------------------------------------------------
setlocal

set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" (
  echo [FAIL] csc.exe not found under %WINDIR%\Microsoft.NET
  exit /b 1
)

"%CSC%" /nologo /target:winexe /optimize+ /platform:anycpu ^
  /out:"%~dp0CursorTool.exe" ^
  /reference:System.dll ^
  /reference:System.Core.dll ^
  /reference:System.Drawing.dll ^
  /reference:System.Windows.Forms.dll ^
  "%~dp0src\CursorTool.cs"

if errorlevel 1 (
  echo [FAIL] build failed
  exit /b 1
)

echo [OK] built: %~dp0CursorTool.exe
