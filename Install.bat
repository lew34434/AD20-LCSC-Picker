@echo off
setlocal
set "LCSC_POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%LCSC_POWERSHELL%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1" %*
set "LCSC_SETUP_EXIT=%ERRORLEVEL%"
if not defined LCSC_SETUP_NO_PAUSE pause
exit /b %LCSC_SETUP_EXIT%
