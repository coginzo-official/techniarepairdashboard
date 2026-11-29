@echo off
REM ============================================================
REM  Builds the app for Windows (Release) and creates the installer EXE.
REM  Requirements (once): Flutter SDK, Visual Studio with
REM  "Desktop development with C++", Inno Setup 6.
REM  Needs internet during the build (plugin downloads pdfium.dll).
REM ============================================================
setlocal
cd /d "%~dp0"

if not exist windows (
  echo Generating Windows runner...
  call flutter create --platforms=windows --project-name technia --org com.technia .
  if errorlevel 1 goto :err
  powershell -NoProfile -Command "(Get-Content windows\runner\main.cpp) -replace 'L\"technia\"','L\"TECHNIA\"' | Set-Content windows\runner\main.cpp"
)

where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter not found in PATH. In this window run:
  echo   set PATH=%%PATH%%;C:\path\to\flutter\bin
  echo then run build_windows.bat again.
  goto :err
)

REM exe name = BINARY_NAME in windows\CMakeLists.txt  (technia / fixpro ...)
set EXE=
for /f "tokens=3 delims=() " %%a in ('findstr /b /c:"set(BINARY_NAME" windows\CMakeLists.txt') do set EXE=%%~a.exe
if "%EXE%"=="" (echo Could not read BINARY_NAME & goto :err)
echo App executable: %EXE%

call flutter clean
call flutter pub get
if errorlevel 1 goto :err

call flutter build windows --release
if errorlevel 1 goto :err

echo.
echo Bundling runtime DLLs and verifying the release folder...
powershell -NoProfile -ExecutionPolicy Bypass -File installer\prepare_release.ps1 -Exe %EXE%
if errorlevel 1 goto :err

set ISCC="%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not exist %ISCC% set ISCC="%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not exist %ISCC% (
  echo Inno Setup 6 not found - install it from https://jrsoftware.org/isdl.php
  echo Portable (complete) app is in build\windows\x64\runner\Release\
  goto :err
)
%ISCC% /DAppExe=%EXE% installer\technia.iss
if errorlevel 1 goto :err
echo.
echo Installer created: dist\TECHNIA-Setup.exe
goto :eof

:err
echo BUILD FAILED
exit /b 1
