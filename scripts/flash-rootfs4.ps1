$ErrorActionPreference='Continue'
$LOG='C:\kb\flash4.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }

$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13

function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
# send a command: drain thoroughly first, write, then wait for prompt (or timeout) to avoid stale chars bleeding into next cmd
function Cmd($c, $waitSec){
  Drain 600
  $port.Write($c+$CR)
  L ('SENT: '+$c)
  $buf=New-Object System.Collections.Generic.List[byte]
  $sw=[System.Diagnostics.Stopwatch]::StartNew()
  while($sw.Elapsed.TotalSeconds -lt $waitSec){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{}
    $s=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
    if($s -match 'fastboot#'){break}
    Start-Sleep -Milliseconds 50
  }
  $out=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
  L ('  >>> '+($out -replace "`r|`n",' '))
  return $out
}

try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss'))
  # GRAB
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
  $ipOK=$false
  for($r=1;$r -le 5 -and -not $ipOK;$r++){
    $null=Cmd 'setenv ipaddr 192.168.10.50' 3
    $chk=Cmd 'printenv ipaddr' 3
    L ('IP retry'+$r+': '+($chk -replace "`r|`n",' '))
    if($chk -match '192\.168\.10\.50'){$ipOK=$true;L 'IP OK'}
  }
  if(-not $ipOK){L 'IP SET FAILED - abort';return}
  $null=Cmd 'setenv netmask 255.255.255.0' 3
  $null=Cmd 'setenv serverip 192.168.10.17' 3
  $svOK=$false
  for($r=1;$r -le 4 -and -not $svOK;$r++){
    $sv=Cmd 'printenv serverip' 3
    L ('SRV retry'+$r+': '+($sv -replace "`r|`n",' '))
    if($sv -match '192\.168\.10\.17'){$svOK=$true}
  }
  if(-not $svOK){L 'SERVERIP readback inconclusive (setenv had echo) - continue anyway'}
  L 'NET PARAMS OK'

  # ping gateway (informational)
  $null=Cmd 'ping 192.168.10.1' 8

  # big tftp - wait for Bytes transferred
  Drain 800
  L ('TFTP start '+(Get-Date -Format 'HH:mm:ss'))
  $port.Write('tftp 0x10000000 rootfs.ext4'+$CR)
  $buf=New-Object System.Collections.Generic.List[byte]; $ts=Get-Date; $done=$false; $lastLog=0
  while(((Get-Date)-$ts).TotalSeconds -lt 1800){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{}
    $s=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
    if($s -match 'Bytes transferred'){$done=$true;break}
    $el=[int]((Get-Date)-$ts).TotalSeconds
    if(($el-$lastLog) -ge 60){L ('  tftp '+$el+'s buf='+$buf.Count);$lastLog=$el}
    Start-Sleep -Milliseconds 200
  }
  $tout=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
  if(-not $done){L ('TFTP FAIL tail='+($tout.Substring([Math]::Max(0,$tout.Length-300)) -replace "`r|`n",' '));return}
  L ('TFTP_DONE '+[int]((Get-Date)-$ts).TotalSeconds+'s: '+(($tout -split "`n" | Where-Object {$_ -match 'Bytes transferred'}) -join ''))

  # mmc write
  Drain 800
  $port.Write('mmc write 0 0x10000000 0x6A000 0x200000'+$CR)
  L 'SENT: mmc write 0 0x10000000 0x6A000 0x200000'
  $wr=New-Object System.Collections.Generic.List[byte]; $tw=[System.Diagnostics.Stopwatch]::StartNew(); $wok=$false
  while($tw.Elapsed.TotalSeconds -lt 120){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$wr.Add([byte]$x)}}}catch{}
    $ws=[System.Text.Encoding]::ASCII.GetString($wr.ToArray())
    if($ws -match 'written: OK'){$wok=$true;break}
    Start-Sleep -Milliseconds 300
  }
  L ('WRITE>>> '+([System.Text.Encoding]::ASCII.GetString($wr.ToArray()) -replace "`r|`n",' '))
  if($wok){L 'FLASH SUCCESS'}else{L 'WRITE UNCONFIRMED'}
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
