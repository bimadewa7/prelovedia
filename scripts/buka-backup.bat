@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul 2>&1
title Prelovedia - Buka Backup Terenkripsi

set "NODE_EXE="
for /f "delims=" %%N in ('where node 2^>nul') do (
  if not defined NODE_EXE set "NODE_EXE=%%~fN"
)
if not defined NODE_EXE if exist "C:\Program Files\nodejs\node.exe" set "NODE_EXE=C:\Program Files\nodejs\node.exe"
if not defined NODE_EXE if exist "C:\Program Files (x86)\nodejs\node.exe" set "NODE_EXE=C:\Program Files (x86)\nodejs\node.exe"

if not defined NODE_EXE (
  echo [ERROR] Node.js tidak ditemukan di komputer ini.
  echo Jalankan "node scripts/dr-restore.mjs" setelah menginstall Node.js.
  goto :fail_exit
)

set "ARG_PATH=%~1"
if defined ARG_PATH (
  set "PRELOVEDIA_BACKUP_PATH=%ARG_PATH%"
) else if not defined PRELOVEDIA_BACKUP_PATH (
  echo ============================================================
  echo   PRELOVEDIA - BUKA BACKUP TERENKRIPSI (.tar.gz.gpg / .zip^)
  echo ============================================================
  echo.
  echo Masukkan path file backup (.tar.gz.gpg / .zip^) atau folder backup:
  echo Tips: Klik kanan file di Windows Explorer ^> "Copy as path", lalu paste di sini.
  echo.
  set /p "RAW_INPUT=Path: "
  if defined RAW_INPUT (
    set "PRELOVEDIA_BACKUP_PATH=%RAW_INPUT%"
  )
)

"%NODE_EXE%" "%~dp0dr-restore.mjs"
if errorlevel 1 goto :fail_exit
exit /b 0

:fail_exit
echo.
if /i not "%PRELOVEDIA_NO_PAUSE%"=="1" pause
exit /b 1
