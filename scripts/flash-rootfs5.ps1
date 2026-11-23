$ErrorActionPreference='Continue'
$LOG='C:\kb\flash5.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append; }
$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
$buf=New-Object System.Collections.Generic.List[byte]
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function ReadIn(){ try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{} }
function BufStr(){ return [System.Text.Encoding]::ASCII.GetString($buf.ToArray()) }
function WaitFor($kw,$maxSec,$every){
  $sw=[System.Diagnostics.Stopwatch]::StartNew(); $last=0
  while($sw.Elapsed.TotalSeconds -lt $maxSec){
    ReadIn
    if((BufStr) -match $kw){ return $true }
    $e=$sw.Elapsed.TotalSeconds
    if(($e-$last) -ge $every){ L ('  wait['+$kw+'] '+[int]$e+'s buf='+$buf.Count); $last=$e }
    Start-Sleep -Milliseconds 60
  }
  return $false
}
function Cmd($c,$maxSec){
  Drain 300; $buf.Clear()
  $port.Write($CR); Start-Sleep -Milliseconds 150; Drain 200
  $port.Write($c+$CR)
  L ('SENT: '+$c)
  $null=WaitFor 'fastboot#' $maxSec 30
  $s=(BufStr) -replace "`r",''
  L ('  >>> '+$s)
  return $s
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

  # setenv ipaddr with readback retry
  $ipok=$false
  for($i=1;$i -le 5;$i++){
    $null=Cmd 'setenv ipaddr 192.168.10.50' 3
    $o=Cmd 'printenv ipaddr' 3
    if($o -match '192\.168\.10\.50'){L ('IP OK retry'+$i);$ipok=$true;break}
    L ('IP retry'+$i+' fail')
  }
  if(-not $ipok){L 'IP FAILED - ABORT';return}
  $null=Cmd 'setenv netmask 255.255.255.0' 3
  $sok=$false
  for($i=1;$i -le 4;$i++){
    $null=Cmd 'setenv serverip 192.168.10.17' 3
    $o=Cmd 'printenv serverip' 3
    if($o -match '192\.168\.10\.17'){L ('SERVERIP OK retry'+$i);$sok=$true;break}
    L ('SERVERIP retry'+$i+' fail')
  }
  if(-not $sok){L 'SERVERIP FAILED - ABORT';return}
  # ping gateway with retry - only proceed when alive
  $pingok=$false
  for($i=1;$i -le 4;$i++){
    $p=Cmd 'ping 192.168.10.1' 6
    if($p -match 'is alive'){L ('PING GW OK retry'+$i);$pingok=$true;break}
    L ('PING GW retry'+$i+' fail')
    Start-Sleep -Milliseconds 500
  }
  if(-not $pingok){L 'PING GW FAILED - ABORT (check cable/router)';return}

  # use default blksize (8192 override broke tftp command)

  L ('=== TFTP START '+(Get-Date -Format 'HH:mm:ss')+' ===')
  $buf.Clear()
  $port.Write('tftp 0x10000000 rootfs.ext4'+$CR)
  L 'SENT: tftp 0x10000000 rootfs.ext4'
  $done=WaitFor 'Bytes transferred' 1800 60
  $tail=(BufStr) -replace "`r",''
  L ('TFTP tail: '+$tail.Substring([Math]::Max(0,$tail.Length-400)))
  if(-not $done){L 'TFTP TIMEOUT - ABORT';return}
  L ('=== TFTP DONE '+(Get-Date -Format 'HH:mm:ss')+' ===')

  $o=Cmd 'mmc write 0 0x10000000 0x6A000 0x200000' 60
  if($o -match '2097152 blocks written: OK' -or $o -match 'blocks written: OK'){L 'FLASH SUCCESS'}else{L 'FLASH CHECK OUTPUT ABOVE'}
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
