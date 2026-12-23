
@echo off
chcp 65001 >nul
title Chinese Localization Scanner

set "SCRIPT=%~dp0中文词条扫描器.ps1"

if not exist "%SCRIPT%" (
    echo ERROR: PowerShell script not found.
    echo %SCRIPT%
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File "%SCRIPT%"

if errorlevel 1 (
    echo.
    echo Scanner exited with an error.
    pause
)
