$ErrorActionPreference='Continue'
$LOG='C:\kb\shell-diag.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }
$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function Cmd($c,$w){
  Drain 300
  $port.Write($CR); Start-Sleep -Milliseconds 200; Drain 300
  $port.Write($c+$CR)
  L ('>>> '+$c)
  $rx=New-Object System.Collections.Generic.List[byte]
  $sw=[System.Diagnostics.Stopwatch]::StartNew()
  while($sw.Elapsed.TotalSeconds -lt $w){ try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$rx.Add([byte]$x)}}}catch{}; Start-Sleep -Milliseconds 50 }
  $out=[System.Text.Encoding]::ASCII.GetString($rx.ToArray()) -replace "`r",''
  L $out
}
try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss')); Drain 800
  Cmd 'echo SHELL_ALIVE' 3
  Cmd 'ps -ef | grep -E "sshd|sh" | head -20' 4
  Cmd 'ls -l /etc/ssh/ssh_host_*key 2>&1' 4
  Cmd 'ls -ld /run/sshd /var/run 2>&1' 4
  Cmd '/usr/sbin/sshd -D -d 2>&1 &' 4
  Cmd 'sleep 1; netstat -tlnp 2>/dev/null | grep :22; echo EXIT' 5
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
