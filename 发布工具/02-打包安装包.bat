@echo off
setlocal DisableDelayedExpansion
set "VISONCUBE_RELEASE_ACTION=Build"
"%~dp0launcher\start.bat" %*
