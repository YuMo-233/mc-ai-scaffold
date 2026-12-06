@echo off
setlocal enabledelayedexpansion
set "GATE=%~dp0mcgate.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%GATE%" %*
exit /b %ERRORLEVEL%
