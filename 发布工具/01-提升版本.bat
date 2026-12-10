@echo off
setlocal DisableDelayedExpansion
set "VISONCUBE_RELEASE_ACTION=Version"
"%~dp0launcher\start.bat" %*
