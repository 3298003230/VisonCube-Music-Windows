@echo off
setlocal DisableDelayedExpansion
set "VISONCUBE_RELEASE_ACTION=Release"
"%~dp0launcher\start.bat" %*
