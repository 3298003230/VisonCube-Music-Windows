@echo off
setlocal DisableDelayedExpansion

set "VISONCUBE_RELEASE_PAUSE="
if "%~1"=="" set "VISONCUBE_RELEASE_PAUSE=1"
if defined VISONCUBE_RELEASE_PAUSE pushd "%~dp0.."

set "VISONCUBE_RELEASE_PWSH=%VISONCUBE_MUSIC_PWSH%"
if defined VISONCUBE_RELEASE_PWSH set "VISONCUBE_RELEASE_PWSH=%VISONCUBE_RELEASE_PWSH:"=%"
if defined VISONCUBE_RELEASE_PWSH if not exist "%VISONCUBE_RELEASE_PWSH%" set "VISONCUBE_RELEASE_PWSH="
if not defined VISONCUBE_RELEASE_PWSH for %%I in (pwsh.exe) do set "VISONCUBE_RELEASE_PWSH=%%~$PATH:I"
if not defined VISONCUBE_RELEASE_PWSH if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "VISONCUBE_RELEASE_PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined VISONCUBE_RELEASE_PWSH if defined ProgramW6432 if exist "%ProgramW6432%\PowerShell\7\pwsh.exe" set "VISONCUBE_RELEASE_PWSH=%ProgramW6432%\PowerShell\7\pwsh.exe"
if not defined VISONCUBE_RELEASE_PWSH if defined LocalAppData if exist "%LocalAppData%\Microsoft\WindowsApps\pwsh.exe" set "VISONCUBE_RELEASE_PWSH=%LocalAppData%\Microsoft\WindowsApps\pwsh.exe"
if not defined VISONCUBE_RELEASE_PWSH if exist "%~dp0pwsh.local.txt" set /p "VISONCUBE_RELEASE_PWSH=" < "%~dp0pwsh.local.txt"
if defined VISONCUBE_RELEASE_PWSH set "VISONCUBE_RELEASE_PWSH=%VISONCUBE_RELEASE_PWSH:"=%"
if not defined VISONCUBE_RELEASE_PWSH goto missingRuntime
if not exist "%VISONCUBE_RELEASE_PWSH%" goto missingRuntime

"%VISONCUBE_RELEASE_PWSH%" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0start.ps1" %*
set "VISONCUBE_RELEASE_EXIT=%ERRORLEVEL%"
goto finish

:missingRuntime
set "VISONCUBE_RELEASE_EXIT=1"
set "VISONCUBE_RELEASE_MESSAGE=%~dp0runtime-missing.txt"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -Command "Get-Content -LiteralPath $env:VISONCUBE_RELEASE_MESSAGE -Encoding UTF8"

:finish
if defined VISONCUBE_RELEASE_PAUSE (
    popd
    pause >nul
)
exit /b %VISONCUBE_RELEASE_EXIT%
