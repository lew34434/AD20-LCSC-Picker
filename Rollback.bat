@echo off
call "%~dp0Install.bat" -Rollback %*
exit /b %ERRORLEVEL%
