@echo off
rem Rebuilds data.js from your saved AH scans and recipe data, then opens the planner.
rem Optional: pass your _forever_ folder if WoW isn't in the default place.
cd /d "%~dp0"
set LJ=%LOCALAPPDATA%\Programs\LuaJIT\bin\luajit.exe
if not exist "%LJ%" set LJ=luajit
"%LJ%" build.lua %*
if errorlevel 1 (pause & exit /b 1)
start "" "%~dp0index.html"
