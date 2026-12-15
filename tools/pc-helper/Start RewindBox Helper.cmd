@echo off
rem Compiles the helper with the compiler that comes with Windows, then starts it.
setlocal
set "SOURCE=%~dp0RewindBoxHelper.cs"
set "TARGET=%LOCALAPPDATA%\RewindBoxHelper"
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%SOURCE%" (
  echo RewindBoxHelper.cs is missing. Extract the whole zip first, then try again.
  goto failed
)
if not exist "%CSC%" (
  echo The .NET Framework 4 compiler was not found on this PC.
  goto failed
)
if not exist "%TARGET%" mkdir "%TARGET%"
taskkill /im RewindBoxHelper.exe /f >nul 2>&1
if not errorlevel 1 ping -n 2 127.0.0.1 >nul
"%CSC%" /nologo /optimize+ /target:winexe /out:"%TARGET%\RewindBoxHelper.exe" /r:System.Windows.Forms.dll /r:System.Drawing.dll "%SOURCE%"
if errorlevel 1 goto failed
if "%~1"=="--only-compile" exit /b 0
start "" "%TARGET%\RewindBoxHelper.exe"
exit /b 0
:failed
if "%~1"=="--only-compile" exit /b 1
pause
exit /b 1
