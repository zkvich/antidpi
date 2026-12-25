@echo off
setlocal
cd /d "%~dp0"

:: Strategy helper commands. These are intentionally quiet when called by a
:: general*.bat preset. The web manager remains the source of saved settings.
if /i "%~1"=="status_zapret" exit /b 0
if /i "%~1"=="check_updates" exit /b 0
if /i "%~1"=="load_youtube_ws" (
  set "YoutubeWSOptions="
  set "YoutubeWSProfile="
  exit /b 0
)
if /i "%~1"=="load_game_filter" goto helper_game_filter
if /i "%~1"=="load_user_lists" exit /b 0

:helper_game_filter
if /i not "%~1"=="load_game_filter" goto after_helpers
set "GameFilterTCP=12"
set "GameFilterUDP=12"
for /f "delims=" %%A in ('powershell.exe -NoProfile -Command "try { (Get-Content -Raw -LiteralPath '%~dp0config\config.json' | ConvertFrom-Json).game_filter } catch { 'disabled' }"') do call :apply_game_filter %%A
exit /b 0

:apply_game_filter
if /i "%~1"=="tcp" set "GameFilterTCP=1024-65535"
if /i "%~1"=="udp" set "GameFilterUDP=1024-65535"
if /i "%~1"=="tcp+udp" (
  set "GameFilterTCP=1024-65535"
  set "GameFilterUDP=1024-65535"
)
exit /b 0

:after_helpers

if /i "%~1"=="install" goto install
if /i "%~1"=="remove" goto remove
if /i "%~1"=="start" goto start_service
if /i "%~1"=="stop" goto stop_service
if /i "%~1"=="open-ui" goto open_ui

echo AntiDPI service manager
echo.
echo   install   Install the background service
echo   remove    Remove the background service
echo   start     Start the background service
echo   stop      Stop the background service
echo   open-ui   Open the local web interface
echo.
set /p "action=Choose action: "
if /i "%action%"=="install" goto install
if /i "%action%"=="remove" goto remove
if /i "%action%"=="start" goto start_service
if /i "%action%"=="stop" goto stop_service
if /i "%action%"=="open-ui" goto open_ui
exit /b 1

:install
call :admin install
if errorlevel 1 exit /b 0
echo Building AntiDPI service host...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0service\build-host.ps1"
if errorlevel 1 (
  echo Failed to build service host.
  pause
  exit /b 1
)
sc.exe query antidpi >nul 2>&1
if not errorlevel 1 (
  echo Existing service found. Stopping and removing it...
  sc.exe stop antidpi >nul 2>&1
  sc.exe delete antidpi >nul 2>&1
  timeout /t 1 /nobreak >nul
)
sc.exe create antidpi binPath= "\"%~dp0service\AntidpiServiceHost.exe\"" start= auto DisplayName= "AntiDPI Manager"
if errorlevel 1 (
  echo Failed to register AntiDPI service.
  pause
  exit /b 1
)
sc.exe description antidpi "AntiDPI background manager. Traffic bypass starts only when enabled in the saved configuration." >nul
echo Service installed.
goto start_service

:remove
call :admin remove
if errorlevel 1 exit /b 0
sc.exe stop antidpi >nul 2>&1
sc.exe delete antidpi
exit /b %errorlevel%

:start_service
call :admin start
if errorlevel 1 exit /b 0
sc.exe start antidpi
timeout /t 1 /nobreak >nul
start "" "http://127.0.0.1:17845/"
exit /b 0

:stop_service
call :admin stop
if errorlevel 1 exit /b 0
sc.exe stop antidpi
exit /b %errorlevel%

:open_ui
start "" "http://127.0.0.1:17845/"
exit /b 0

:admin
fltmc >nul 2>&1
if errorlevel 1 (
  powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%~1' -Verb RunAs"
  exit /b 1
)
exit /b 0
