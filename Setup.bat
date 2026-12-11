@echo off
setlocal EnableExtensions
title suk3na kit - OpenCode depth engine

set "KIT_ROOT=%~dp0"
if "%KIT_ROOT:~-1%"=="\" set "KIT_ROOT=%KIT_ROOT:~0,-1%"

if not exist "%KIT_ROOT%\lib\menu.ps1" (
    echo.
    echo  ERROR: Run this from the extracted forge folder ^(lib\ missing^).
    echo.
    pause
    exit /b 1
)

if not exist "%KIT_ROOT%\forge\persona\AGENTS.md" (
    echo.
    echo  ERROR: forge\persona\AGENTS.md missing ^(suk3na operating instruction^).
    echo.
    pause
    exit /b 1
)

chcp 65001 >nul 2>&1
mode con: cols=112 lines=42 >nul 2>&1

if /i "%~1"=="install" goto :install
if /i "%~1"=="help" goto :help
if /i "%~1"=="--help" goto :help
if /i "%~1"=="-h" goto :help
if not "%~1"=="" goto :badarg

powershell -NoProfile -ExecutionPolicy Bypass -File "%KIT_ROOT%\lib\menu.ps1" -KitRoot "%KIT_ROOT%"
endlocal
exit /b 0

:install
echo.
echo  suk3na: full install (backup, files, config, restart)
echo.
set "OC_HOME=%USERPROFILE%\.config\opencode"
powershell -NoProfile -ExecutionPolicy Bypass -File "%KIT_ROOT%\lib\install.ps1" -KitRoot "%KIT_ROOT%" -OcHome "%OC_HOME%" -BackupRoot "%OC_HOME%\.persona-kit-backups" -ForceAgentsMd
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
    echo  [error] install exited with code %RC%. Read the output above.
) else (
    echo  [done] open a NEW OpenCode session; the picker shows suk3na.
)
echo.
pause
endlocal
exit /b %RC%

:help
echo.
echo  Usage:
echo    Setup.bat            interactive menu
echo    Setup.bat install    full install + restart, no menu
echo    Setup.bat help       this text
echo.
pause
endlocal
exit /b 0

:badarg
echo.
echo  Unknown argument: %~1
echo  Use: Setup.bat [install ^| help]
echo.
pause
endlocal
exit /b 2
