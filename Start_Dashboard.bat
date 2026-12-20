@echo off
title Terminal Emerald Dashboard
cd /d "D:\Quant Modle\dashboard"
echo ===================================================
echo   Starting Terminal Emerald Dashboard Server...
echo   URL: http://localhost:8080
echo ===================================================
"D:\Python\python.exe" server.py
pause
