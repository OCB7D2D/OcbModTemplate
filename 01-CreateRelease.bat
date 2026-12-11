@echo off
setlocal
pushd "%~dp0" || exit /b 1

set "VERSION=snapshot"
if not "%~1"=="" set "VERSION=%~1"
if not "%~2"=="" (
  echo Error: expected at most one version argument.
  goto :failed
)
powershell -NoProfile -Command "if ($env:VERSION -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { exit 1 }"
if errorlevel 1 (
  echo Error: invalid version.
  goto :failed
)

for %%F in (ModInfo.xml README.md ModTemplate.dll) do (
  if not exist "%%F" (
    echo Error: missing required release file %%F.
    goto :failed
  )
)
if not exist "build\" mkdir "build"
if errorlevel 1 goto :failed
if exist "build\ModTemplate" (
  echo Error: build\ModTemplate already exists; remove it before retrying.
  goto :failed
)
mkdir "build\ModTemplate"
if errorlevel 1 goto :failed

for %%F in (ModInfo.xml README.md ModTemplate.dll) do (
  copy /Y "%%F" "build\ModTemplate\%%F" >nul
  if errorlevel 1 goto :failed
)
for %%D in (Config Resources UIAtlases) do (
  if exist "%%D" (
    if not exist "%%D\" (
      echo Error: %%D must be a directory.
      goto :failed
    )
    robocopy "%%D" "build\ModTemplate\%%D" /E /XF *.key .env /XJ /R:0 /W:0 /NFL /NDL /NJH /NJS /NP >nul
    if errorlevel 8 goto :failed
  )
)

set "RELEASE_TEMP=build\ModTemplate-%VERSION%-V3.4.tmp.zip"
set "RELEASE_FILE=build\ModTemplate-%VERSION%-V3.4.zip"
if exist "%RELEASE_TEMP%" (
  echo Error: %RELEASE_TEMP% already exists; remove it before retrying.
  goto :failed
)
tar.exe -a -c -f "%RELEASE_TEMP%" -C "build" "ModTemplate"
if errorlevel 1 goto :failed
move /Y "%RELEASE_TEMP%" "%RELEASE_FILE%" >nul
if errorlevel 1 goto :failed
rmdir /S /Q "build\ModTemplate"
if exist "build\ModTemplate" (
  echo Error: release created but staging directory could not be removed.
  goto :failed
)
echo Created %RELEASE_FILE%
popd
if not defined CI pause
exit /b 0

:failed
echo Release failed. If present, inspect build\ModTemplate before retrying.
popd
if not defined CI pause
exit /b 1
