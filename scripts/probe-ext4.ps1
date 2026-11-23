$ErrorActionPreference='Continue'
$LOG='C:\kb\probe-ext4.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }
$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function Cmd($c, $waitSec){
  Drain 500
  $port.Write($CR); Start-Sleep -Milliseconds 150; Drain 300
  $port.Write($c+$CR)
  L ('SENT: '+$c)
  $buf=New-Object System.Collections.Generic.List[byte]
  $sw=[System.Diagnostics.Stopwatch]::StartNew()
  while($sw.Elapsed.TotalSeconds -lt $waitSec){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{}
    Start-Sleep -Milliseconds 50
  }
  $out=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
  L ('  >>> '+($out -replace "`r",''))
  return $out
}
try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss'))
  $rx=New-Object System.Collections.Generic.List[byte]
  $sw=[System.Diagnostics.Stopwatch]::StartNew(); $last=0; $grabbed=$false
  while($sw.Elapsed.TotalSeconds -lt 300){
    if(($sw.ElapsedMilliseconds-$last) -ge 40){try{$port.Write([string][char]3)}catch{}; $last=$sw.ElapsedMilliseconds}
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$rx.Add([byte]$x)}}}catch{}
    if(([System.Text.Encoding]::ASCII.GetString($rx.ToArray())) -match 'fastboot#'){$grabbed=$true;L ('GRABBED '+[int]$sw.Elapsed.TotalSeconds+'s');break}
    Start-Sleep -Milliseconds 10
  }
  if(-not $grabbed){L 'NO GRAB';return}
  Start-Sleep -Milliseconds 2000; Drain 1500

  $null=Cmd 'help' 6
  $null=Cmd 'help ext4write' 3
  $null=Cmd 'ext4ls mmc 0' 3
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
