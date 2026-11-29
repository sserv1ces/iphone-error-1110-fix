@echo off
chcp 65001 >nul
title iPhone Error 1110 / 06A6.0064 Fix (Без потери данных)
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix_error_1110.ps1"

echo.
pause
