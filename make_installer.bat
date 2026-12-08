@echo off
REM Double-click this AFTER the Release build was made in Android Studio.
REM It adds the missing DLLs, checks the folder and builds the installer EXE.
REM The installer version is read from kAppVersion in update_service.dart,
REM so the app, the installer and update.json can never disagree.
setlocal
cd /d "%~dp0"
set REL=build\windows\x64\runner\Release
if not exist "%REL%" (
  echo Release folder not found. Run the app in Release Mode in Android Studio first.
  goto :end
)
set VER=
for /f "tokens=2 delims='" %%v in ('findstr /C:"const String kAppVersion" lib\services\update_service.dart') do set VER=%%v
if "%VER%"=="" (echo Could not read kAppVersion from update_service.dart & goto :end)
echo App version: %VER%
set EXE=
for %%f in ("%REL%\*.exe") do set EXE=%%~nxf
if "%EXE%"=="" (echo No exe found in %REL% & goto :end)
echo App executable: %EXE%
powershell -NoProfile -ExecutionPolicy Bypass -File installer\prepare_release.ps1 -Exe %EXE%
if errorlevel 1 goto :end
set ISCC="%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not exist %ISCC% set ISCC="%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not exist %ISCC% (echo Inno Setup 6 is not installed. & goto :end)
%ISCC% /DAppExe=%EXE% /DAppVersion=%VER% installer\technia.iss
if errorlevel 1 (echo INSTALLER FAILED & goto :end)
echo.
echo DONE. Installer %VER%: %~dp0dist\TECHNIA-Setup.exe
explorer "%~dp0dist"
:end
echo.
pause
