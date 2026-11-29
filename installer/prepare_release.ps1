# Run after:  flutter build windows --release
# 1) copies the Visual C++ runtime DLLs next to the exe (app-local deployment),
#    so the app starts even on a PC that never installed the VC++ redistributable
# 2) verifies every file the app needs is really in the Release folder
param(
  [string]$Release = "build\windows\x64\runner\Release",
  [string]$Exe = ""
)
$ErrorActionPreference = "Stop"
$Release = (Resolve-Path $Release).Path

# ---- 1. VC++ runtime ---------------------------------------------------
$crt = @("vcruntime140.dll","vcruntime140_1.dll","msvcp140.dll","msvcp140_1.dll","msvcp140_2.dll","concrt140.dll")
$sources = @()
# preferred: the redist folder of the Visual Studio that built the app
$vsw = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vsw) {
  $vs = & $vsw -latest -products * -property installationPath
  if ($vs) {
    $found = Get-ChildItem -Path (Join-Path $vs "VC\Redist\MSVC") -Recurse -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.FullName -match "\\x64\\Microsoft\.VC\d+\.CRT$" } | Sort-Object FullName -Descending | Select-Object -First 1
    if ($found) { $sources += $found.FullName }
  }
}
$sources += (Join-Path $env:WINDIR "System32")   # fallback
foreach ($dll in $crt) {
  foreach ($src in $sources) {
    $p = Join-Path $src $dll
    if (Test-Path $p) { Copy-Item $p $Release -Force; Write-Host "  CRT  $dll  <- $src"; break }
  }
}

# ---- 2. verify -----------------------------------------------------------
if (-not $Exe) {
  $Exe = (Get-ChildItem $Release -Filter *.exe | Select-Object -First 1).Name
}
$required = @(
  $Exe,
  "flutter_windows.dll",
  "sqlite3.dll",              # SQLite engine (sqlite3_flutter_libs)
  "pdfium.dll",               # PDF preview / printing (printing plugin)
  "vcruntime140.dll",
  "vcruntime140_1.dll",
  "msvcp140.dll",
  "data\icudtl.dat",
  "data\app.so",
  "data\flutter_assets\AssetManifest.bin",
  "data\flutter_assets\assets\images\logo.png"
)
$missing = @()
foreach ($f in $required) {
  if (Test-Path (Join-Path $Release $f)) { Write-Host "  OK   $f" } else { Write-Host "  MISSING  $f" -ForegroundColor Red; $missing += $f }
}
Write-Host "`nAll DLLs in the release:"
Get-ChildItem $Release -Filter *.dll | ForEach-Object { Write-Host ("  " + $_.Name) }
if ($missing.Count -gt 0) { Write-Host "`nRELEASE INCOMPLETE" -ForegroundColor Red; exit 1 }
Write-Host "`nRelease folder is complete: $Release" -ForegroundColor Green
