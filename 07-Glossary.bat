@echo off
setlocal
call "%~dp0translate.bat" --upload-glossary %*
set "TranslationExitCode=%errorlevel%"
pause
exit /b %TranslationExitCode%
