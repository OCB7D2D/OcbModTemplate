@echo off
setlocal
perl "%~dp0translate.pl" --all %*
exit /b %errorlevel%
