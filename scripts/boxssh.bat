@echo off
REM TBx1-2e box SSH quick connect (key-based, no password)
set SSH=C:\Windows\System32\OpenSSH\ssh.exe
set KEY=C:\kb\id_ed25519_box
if "%1"=="screen" (
  "%SSH%" -i "%KEY%" root@192.168.10.50 -t "screen -x server"
) else if "%1"=="cmd" (
  shift
  "%SSH%" -i "%KEY%" root@192.168.10.50 %*
) else (
  "%SSH%" -i "%KEY%" root@192.168.10.50
)
