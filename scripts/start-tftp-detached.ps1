$ErrorActionPreference='Continue'
# Start TFTP as fully detached process with log redirect via cmd
$py='C:\msys64\usr\bin\python3.exe'
$args='/c/kb/bin/tftp_server.py /c/kb/tftproot 69'
# kill old
Get-CimInstance Win32_Process | Where-Object {$_.CommandLine -like '*tftp_server.py*' -and $_.Name -like 'python*'} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep 1
# use cmd /c start with redirect to log
Start-Process -FilePath 'cmd.exe' -ArgumentList '/c','start','/B','""','"C:\msys64\usr\bin\python3.exe" /c/kb/bin/tftp_server.py /c/kb/tftproot 69 > C:\kb\tftp.log 2>&1' -WindowStyle Hidden | Out-Null
Start-Sleep 4
'=== check ==='
netstat -an | Select-String ':69\s'
Get-Content 'C:\kb\tftp.log' -ErrorAction SilentlyContinue | Select-Object -First 3
