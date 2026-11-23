$ErrorActionPreference='Continue'
$LOG='C:\kb\shell-config.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }
$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function Cmd($c,$w){
  Drain 200
  $port.Write($CR); Start-Sleep -Milliseconds 150; Drain 200
  $port.Write($c+$CR)
  L ('>>> '+$c)
  $rx=New-Object System.Collections.Generic.List[byte]
  $sw=[System.Diagnostics.Stopwatch]::StartNew()
  while($sw.Elapsed.TotalSeconds -lt $w){ try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$rx.Add([byte]$x)}}}catch{}; Start-Sleep -Milliseconds 50 }
  $out=[System.Text.Encoding]::ASCII.GetString($rx.ToArray()) -replace "`r",''
  L $out
}
try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss')); Drain 500
  Cmd 'grep ^root /etc/shadow | cut -c1-40' 3
  Cmd 'cat /etc/os-release | head -3' 3
  Cmd 'hostname; uname -a' 3
  Cmd 'ps -ef | grep sshd | grep -v grep' 3
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
