$ErrorActionPreference='Continue'
$LOG='C:\kb\boot-verify.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }
$port = New-Object System.IO.Ports.SerialPort('COM3',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function Send($c){ Drain 400; $port.Write($c+$CR); L ('SENT: '+$c) }
try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss'))
  # probe: are we at fastboot#?
  Drain 500
  $port.Write('echo PROBE'+$CR)
  $buf=New-Object System.Collections.Generic.List[byte]; $sw=[System.Diagnostics.Stopwatch]::StartNew()
  while($sw.Elapsed.TotalSeconds -lt 4){ try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{}; Start-Sleep -Milliseconds 50 }
  $probe=[System.Text.Encoding]::ASCII.GetString($buf.ToArray())
  L ('PROBE>>> '+($probe -replace "`r|`n",' '))
  if($probe -notmatch 'PROBE' -and $probe -notmatch 'fastboot#'){L 'SERIAL DEAD OR NOT AT PROMPT - abort';return}
  # boot original kernel
  Send 'mmc read 0 0x8020000 0x10000 0x1000'
  Start-Sleep 2
  Send 'mmc read 0 0x1FFBFC0 0x38000 0x7800'
  Start-Sleep 3
  Send 'mmc read 0 0x3FFBFC0 0x19000 0x3C'
  Start-Sleep 2
  Send 'bootm 0x1FFBFC0 - 0x3FFC000'
  L ('BOOT sent '+(Get-Date -Format 'HH:mm:ss'))
  # listen 90s for boot log
  $all=New-Object System.Collections.Generic.List[byte]; $ts=Get-Date; $lastLog=0
  while(((Get-Date)-$ts).TotalSeconds -lt 90){
    try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$all.Add([byte]$x)}}}catch{}
    $el=[int]((Get-Date)-$ts).TotalSeconds
    if(($el-$lastLog) -ge 15){L ('  listen '+$el+'s bytes='+$all.Count);$lastLog=$el}
    Start-Sleep -Milliseconds 200
  }
  $txt=[System.Text.Encoding]::ASCII.GetString($all.ToArray())
  L '=== FULL BOOT LOG ==='
  L $txt
  L '=== KEYWORDS ==='
  foreach($kw in @('Uncompressing','VFS: Mounted','EXT4-fs','systemd','login:','Freezing execution','Failed to mount','console:/')){
    if($txt -match [regex]::Escape($kw)){L ('FOUND: '+$kw)}
  }
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
