@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul 2>&1
title Prelovedia - Buka Backup Terenkripsi

echo ============================================================
echo   PRELOVEDIA - BUKA BACKUP TERENKRIPSI (.tar.gz.gpg / .zip)
echo ============================================================
echo.

:: 1. Cari gpg.exe
set "GPG_EXE="
for /f "delims=" %%G in ('where gpg 2^>nul') do (
  if not defined GPG_EXE set "GPG_EXE=%%~fG"
)
if not defined GPG_EXE if exist "C:\Program Files\Git\usr\bin\gpg.exe" set "GPG_EXE=C:\Program Files\Git\usr\bin\gpg.exe"
if not defined GPG_EXE if exist "C:\Program Files (x86)\GnuPG\bin\gpg.exe" set "GPG_EXE=C:\Program Files (x86)\GnuPG\bin\gpg.exe"
if not defined GPG_EXE if exist "C:\Program Files\GnuPG\bin\gpg.exe" set "GPG_EXE=C:\Program Files\GnuPG\bin\gpg.exe"

if not defined GPG_EXE (
  echo [ERROR] gpg.exe tidak ditemukan di komputer ini.
  echo Silakan install Git for Windows atau Gpg4win terlebih dahulu.
  goto :fail_exit
)

:: 2. Cari tar.exe (prioritaskan bsdtar bawaan Windows System32 agar mendukung path Windows C:\...)
set "TAR_EXE="
if exist "%SystemRoot%\System32\tar.exe" set "TAR_EXE=%SystemRoot%\System32\tar.exe"
if not defined TAR_EXE (
  for /f "delims=" %%T in ('where tar 2^>nul') do (
    if not defined TAR_EXE set "TAR_EXE=%%~fT"
  )
)
if not defined TAR_EXE (
  echo [ERROR] tar.exe tidak ditemukan di komputer ini.
  goto :fail_exit
)

:: 3. Ambil path dari argumen (drag-and-drop) atau input manual
set "INPUT_PATH=%~1"
if not defined INPUT_PATH (
  echo Masukkan path file backup (.tar.gz.gpg / .zip^) atau folder backup:
  echo Tips: Klik kanan file di Windows Explorer ^> "Copy as path", lalu paste di sini.
  echo.
  set /p "RAW_INPUT=Path: "
)
if not defined INPUT_PATH if defined RAW_INPUT (
  set "INPUT_PATH=%RAW_INPUT:"=%"
)

if not defined INPUT_PATH (
  echo [ERROR] Path tidak boleh kosong.
  goto :fail_exit
)

if not exist "%INPUT_PATH%" (
  echo [ERROR] Path tidak ditemukan:
  echo   "%INPUT_PATH%"
  goto :fail_exit
)

:: 4. Resolusi folder / .zip / .gpg
set "TARGET_FILE="
set "ZIP_STAGE="
set "PICKED_FROM_DIR="

if exist "%INPUT_PATH%\*" (
  for /f "delims=" %%F in ('dir /b /a-d /o-d "%INPUT_PATH%\*.tar.gz.gpg" 2^>nul') do (
    if not defined TARGET_FILE set "TARGET_FILE=%INPUT_PATH%\%%F"
  )
  if not defined TARGET_FILE (
    for /f "delims=" %%F in ('dir /b /a-d /o-d "%INPUT_PATH%\*.gpg" 2^>nul') do (
      if not defined TARGET_FILE set "TARGET_FILE=%INPUT_PATH%\%%F"
    )
  )
  if not defined TARGET_FILE (
    for /f "delims=" %%F in ('dir /b /a-d /o-d "%INPUT_PATH%\*.zip" 2^>nul') do (
      if not defined TARGET_FILE set "TARGET_FILE=%INPUT_PATH%\%%F"
    )
  )
  if not defined TARGET_FILE (
    echo [ERROR] Tidak ada file .tar.gz.gpg, .gpg, atau .zip di folder:
    echo   "%INPUT_PATH%"
    goto :fail_exit
  )
  set "PICKED_FROM_DIR=1"
) else (
  set "TARGET_FILE=%INPUT_PATH%"
)

if defined PICKED_FROM_DIR (
  echo [INFO] File terbaru dipilih dari folder:
  echo   "%TARGET_FILE%"
)

for %%I in ("%TARGET_FILE%") do (
  set "TARGET_DIR=%%~dpI"
  set "TARGET_NAME=%%~nI"
  set "TARGET_EXT=%%~xI"
)
if "%TARGET_DIR:~-1%"=="\" set "TARGET_DIR=%TARGET_DIR:~0,-1%"

set "GPG_FILE="
set "STAMP=%RANDOM%-%RANDOM%"
set "ZIP_STAGE=%TEMP%\prelovedia-zip-%STAMP%"

if /i "%TARGET_EXT%"==".zip" (
  mkdir "%ZIP_STAGE%" >nul 2>&1
  echo [1/4] Mengekstrak artifact .zip...
  "%TAR_EXE%" -xf "%TARGET_FILE%" -C "%ZIP_STAGE%"
  if errorlevel 1 (
    echo [ERROR] Gagal mengekstrak file .zip.
    goto :cleanup_fail
  )
  for /r "%ZIP_STAGE%" %%G in (*.tar.gz.gpg) do (
    if not defined GPG_FILE set "GPG_FILE=%%~fG"
  )
  if not defined GPG_FILE (
    for /r "%ZIP_STAGE%" %%G in (*.gpg) do (
      if not defined GPG_FILE set "GPG_FILE=%%~fG"
    )
  )
  if not defined GPG_FILE (
    echo [ERROR] Tidak ditemukan file .gpg di dalam artifact .zip tersebut.
    goto :cleanup_fail
  )
) else (
  set "GPG_FILE=%TARGET_FILE%"
)

:: 5. Cek integritas SHA-256 jika file .sha256 tersedia
if exist "%GPG_FILE%.sha256" (
  echo [2/4] Memverifikasi checksum SHA-256...
  powershell -NoProfile -Command "$src = $env:GPG_FILE; $shaFile = $src + '.sha256'; $expected = ((Get-Content -LiteralPath $shaFile -Raw) -split '\s+')[0].Trim().ToLower(); $actual = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLower(); if ($expected -ne $actual) { Write-Host ('[ERROR] Checksum tidak cocok! Expected=' + $expected + ' Actual=' + $actual); exit 1 } else { Write-Host ('[OK] SHA-256 valid: ' + $actual) }"
  if errorlevel 1 goto :cleanup_fail
) else (
  echo [2/4] File .sha256 tidak ditemukan, lanjut ke dekripsi...
)

:: 6. Tentukan folder output & file sementara .tar.gz
set "OUT_BASE=%TARGET_DIR%\prelovedia-extracted-%TARGET_NAME%"
set "OUT_DIR=%OUT_BASE%"
if exist "%OUT_DIR%" set "OUT_DIR=%OUT_BASE%-%STAMP%"
set "TMP_TAR=%TEMP%\prelovedia-dec-%STAMP%.tar.gz"

echo [3/4] Mendekripsi backup dengan GPG...
powershell -NoProfile -Command "$gpg = $env:GPG_EXE; $src = $env:GPG_FILE; $dst = $env:TMP_TAR; if ([Console]::IsInputRedirected) { $pass = [Console]::In.ReadLine() } else { $sec = Read-Host 'Masukkan BACKUP_PASSPHRASE' -AsSecureString; $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec); try { $pass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) } }; if ([string]::IsNullOrEmpty($pass)) { Write-Host '[ERROR] Passphrase kosong.'; exit 1 }; $id = [guid]::NewGuid().ToString('N'); $pf = Join-Path $env:TEMP ('prelovedia-pf-' + $id + '.tmp'); $tmpIn = Join-Path $env:TEMP ('prelovedia-in-' + $id + '.gpg'); try { Copy-Item -LiteralPath $src -Destination $tmpIn -Force; [System.IO.File]::WriteAllText($pf, $pass, (New-Object System.Text.UTF8Encoding($false))); & $gpg --batch --yes --pinentry-mode loopback --passphrase-file $pf --output $dst --decrypt $tmpIn; exit $LASTEXITCODE } finally { Remove-Item -LiteralPath $pf -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $tmpIn -Force -ErrorAction SilentlyContinue }"
if errorlevel 1 (
  echo.
  echo [ERROR] Dekripsi gagal. Pastikan BACKUP_PASSPHRASE benar.
  goto :cleanup_fail
)

echo [4/4] Mengekstrak isi backup ke:
echo   "%OUT_DIR%"
mkdir "%OUT_DIR%" >nul 2>&1
"%TAR_EXE%" -xzf "%TMP_TAR%" -C "%OUT_DIR%"
if errorlevel 1 (
  echo [ERROR] Gagal mengekstrak arsip .tar.gz.
  goto :cleanup_fail
)

:: Hapus file sementara terdekripsi & staging zip
if exist "%TMP_TAR%" del /f /q "%TMP_TAR%" >nul 2>&1
if defined ZIP_STAGE if exist "%ZIP_STAGE%" rmdir /s /q "%ZIP_STAGE%" >nul 2>&1

echo.
echo ============================================================
echo   SUKSES! BACKUP BERHASIL DIBUKA
echo ============================================================
echo Folder hasil ekstrak:
echo   %OUT_DIR%
if exist "%OUT_DIR%\backup_work\db\prelovedia.sql" (
  echo - Database SQL : %OUT_DIR%\backup_work\db\prelovedia.sql
)
if exist "%OUT_DIR%\backup_work\db\post_restore_security_grants.sql" (
  echo - Security Grants : %OUT_DIR%\backup_work\db\post_restore_security_grants.sql
)
if exist "%OUT_DIR%\backup_work\storage" (
  echo - Storage      : %OUT_DIR%\backup_work\storage
)
echo.

if /i not "%PRELOVEDIA_NO_OPEN%"=="1" (
  start "" explorer.exe "%OUT_DIR%"
)

if /i "%PRELOVEDIA_NO_PAUSE%"=="1" goto :eof

set "CLEAN_CHOICE="
set /p "CLEAN_CHOICE=Ketik H lalu Enter untuk HAPUS folder ekstrak setelah selesai cek, atau Enter untuk simpan: "
if /i "%CLEAN_CHOICE%"=="H" (
  rmdir /s /q "%OUT_DIR%" >nul 2>&1
  echo [INFO] Folder ekstrak sementara telah dihapus agar data tetap aman.
)
echo.
pause
goto :eof

:cleanup_fail
if defined TMP_TAR if exist "%TMP_TAR%" del /f /q "%TMP_TAR%" >nul 2>&1
if defined ZIP_STAGE if exist "%ZIP_STAGE%" rmdir /s /q "%ZIP_STAGE%" >nul 2>&1

:fail_exit
echo.
if /i not "%PRELOVEDIA_NO_PAUSE%"=="1" pause
exit /b 1
