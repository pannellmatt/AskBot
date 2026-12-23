@echo off
rem The planner service: http://127.0.0.1:5187
rem   service.cmd install ["<...>\_forever_"]   build it, start it now and at every login
rem   service.cmd stop                          stop it until the next login
rem   service.cmd uninstall                     stop it and don't start it at login
setlocal
set APP=%LOCALAPPDATA%\AskBotPlanner\app
set EXE=%APP%\AskBotPlanner.exe
if /i "%~1"=="install" goto install
if /i "%~1"=="stop" goto run
if /i "%~1"=="uninstall" goto run
echo Use: service.cmd install ["WoW _forever_ folder"] ^| stop ^| uninstall
exit /b 2

:run
if not exist "%EXE%" (echo The planner service isn't installed. & exit /b 1)
"%EXE%" %1
exit /b %errorlevel%

:install
rem Build before stopping the old one, so a failed build leaves it running.
dotnet build "%~dp0service\AskBot.Planner.Service" -c Release --nologo -v quiet
if errorlevel 1 (echo Build failed, nothing was changed. It needs the .NET 10 SDK. & exit /b 1)
if exist "%EXE%" "%EXE%" stop
if errorlevel 1 exit /b 1
dotnet publish "%~dp0service\AskBot.Planner.Service" -c Release --no-build -o "%APP%" --nologo -v quiet
if errorlevel 1 (echo Couldn't copy the program to "%APP%". & exit /b 1)
rem No brackets round these: a path like "Program Files (x86)" would end them early.
if "%~2"=="" goto installdefault
"%EXE%" install "%~dp0." "%~2"
goto installed
:installdefault
"%EXE%" install "%~dp0."
:installed
if errorlevel 1 exit /b 1
echo Open http://127.0.0.1:5187
