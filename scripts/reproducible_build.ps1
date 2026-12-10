# Talachabi Reproducible Android Release Build Script (Windows PowerShell)
# Produces split-per-ABI obfuscated APKs, enforces < 25 MB budget, and writes SHA-256 checksums.
$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $RootDir 'apps\mobile'
$OutDir = Join-Path $RootDir 'build\reproducible'
$SymbolsDir = Join-Path $OutDir 'debug-symbols'
$MaxApkBytes = 25 * 1024 * 1024

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
New-Item -ItemType Directory -Force -Path $SymbolsDir | Out-Null

$env:TZ = 'UTC'
if (-not $env:SOURCE_DATE_EPOCH) {
  try {
    $env:SOURCE_DATE_EPOCH = (git -C $RootDir log -1 --pretty=%ct).Trim()
  } catch {
    $env:SOURCE_DATE_EPOCH = '1735689600'
  }
}

Write-Host "==> Talachabi Reproducible Build (SOURCE_DATE_EPOCH=$($env:SOURCE_DATE_EPOCH))"
Push-Location $AppDir
try {
  flutter pub get --enforce-lockfile
  flutter gen-l10n
  flutter analyze --fatal-infos
  flutter build apk --release --split-per-abi --obfuscate --split-debug-info="$SymbolsDir"
} finally {
  Pop-Location
}

$ApkDir = Join-Path $AppDir 'build\app\outputs\flutter-apk'
$ChecksumFile = Join-Path $OutDir 'SHA256SUMS.txt'
$Lines = @()

Get-ChildItem -Path $ApkDir -Filter 'app-*-release.apk' | ForEach-Object {
  $SizeMb = [math]::Round($_.Length / 1MB, 2)
  Write-Host "  -> $($_.Name): $SizeMb MB ($($_.Length) bytes)"
  if ($_.Length -gt $MaxApkBytes) {
    throw "ERROR: $($_.Name) exceeds 25 MB APK budget ($SizeMb MB)!"
  }
  $Dest = Join-Path $OutDir $_.Name
  Copy-Item -Path $_.FullName -Destination $Dest -Force
  $Hash = (Get-FileHash -Path $Dest -Algorithm SHA256).Hash.ToLowerInvariant()
  $Lines += "$Hash  $($_.Name)"
}

Set-Content -Path $ChecksumFile -Value $Lines -Encoding UTF8
Write-Host "==> Checksums written to $ChecksumFile"
Get-Content $ChecksumFile
