$ErrorActionPreference='Continue'
$LOG='C:\kb\test-initsh.log'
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

  # override init to /bin/sh via bootargs append (last init= wins in kernel)
  $null=Cmd 'setenv bootargs ${bootargs} init=/bin/sh' 3
  $ba=Cmd 'printenv bootargs' 3
  if($ba -notmatch 'init=/bin/sh'){L 'BOOTARGS OVERRIDE FAILED';return}
  L 'BOOTARGS OK (init=/bin/sh)'

  $null=Cmd 'mmc read 0 0x8020000 0x10000 0x1000' 5
  $null=Cmd 'mmc read 0 0x1FFBFC0 0x38000 0x7800' 10
  $null=Cmd 'mmc read 0 0x3FFBFC0 0x19000 0x3C' 5
  $null=Cmd 'bootm 0x1FFBFC0 - 0x3FFC000' 3
  L ('BOOT sent '+(Get-Date -Format 'HH:mm:ss'))

  $all=New-Object System.Collections.Generic.List[byte]
  $ts=Get-Date
  while(((Get-Date)-$ts).TotalSeconds -lt 90){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$all.Add([byte]$x)}}}catch{}
    Start-Sleep -Milliseconds 200
  }
  $s=[System.Text.Encoding]::ASCII.GetString($all.ToArray())
  L ('BOOTLOG bytes='+$all.Count)
  L '=== BOOTLOG ==='
  L $s
  if($s -match 'Freezing execution'){L 'VERDICT: still freezing even with /bin/sh -> kernel/rootfs mount issue, not systemd'}
  elseif($s -match 'VFS: Mounted root'){L 'VERDICT: root mounted, init sh path - check shell prompt above'}
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
