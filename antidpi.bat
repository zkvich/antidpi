@echo off
CHCP 65001 >NUL
SETLOCAL Enabledelayedexpansion
CD /D "%~dp0"

NET SESSION >nul 2>&1
IF %ERRORLEVEL% NEQ 0 (
    powershell -Command "Start-Process '%~dpnx0' -Verb RunAs"
    exit /b
)

IF EXIST "%~dp0bin\winws.exe" ( SET "BIN=%~dp0bin\winws.exe" ) ELSE ( SET "BIN=%~dp0winws.exe" )

SET "L_ARGS="
IF EXIST "list.txt" SET "L_ARGS=--hostlist=list.txt"
SET "I_ARGS="
IF EXIST "ipset.txt" SET "I_ARGS=--ipset=ipset.txt"

%BIN% ^
--wf-tcp=80,443 --wf-udp=443,50000-65535 ^
--filter-udp=443 %L_ARGS% %I_ARGS% --dpi-desync=fake --dpi-desync-repeats=6 --dpi-desync-fake-quic="%~dp0bin\quic_initial_www_google_com.bin" --new ^
--filter-udp=50000-65535 --dpi-desync=fake --dpi-desync-any-protocol --dpi-desync-cutoff=d3 --new ^
--filter-tcp=80 %L_ARGS% %I_ARGS% --dpi-desync=fake,split2 --dpi-desync-autottl=2 --new ^
--filter-tcp=443 %L_ARGS% %I_ARGS% --dpi-desync=fake,disorder --dpi-desync-autottl=2 --dpi-desync-fooling=md5sig,badsum,badseq --dpi-desync-split-pos=1 --dpi-desync-fake-tls="%~dp0bin\tls_clienthello_www_google_com.bin"

pause