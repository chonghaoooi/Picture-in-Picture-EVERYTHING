@echo off
setlocal
set "APP_DIR=%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%APP_DIR%src\WebsiteInPicture.ps1" %*
