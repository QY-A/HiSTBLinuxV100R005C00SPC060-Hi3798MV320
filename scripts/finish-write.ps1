$ErrorActionPreference='Continue'
$LOG='C:\kb\finish-write.log'
'' | Out-File -FilePath $LOG -Encoding ascii
function L($m){ $m | Out-File -FilePath $LOG -Encoding ascii -Append }
$port = New-Object System.IO.Ports.SerialPort('COM5',115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$port.ReadTimeout=20; $port.WriteTimeout=300
$CR=[string][char]13
$buf=New-Object System.Collections.Generic.List[byte]
function Drain($ms){ $e=(Get-Date).AddMilliseconds($ms); while((Get-Date)-lt $e){ try{while($port.BytesToRead -gt 0){[void]$port.ReadByte()}}catch{}; Start-Sleep -Milliseconds 20 } }
function ReadIn(){ try{while($port.BytesToRead -gt 0){$x=$port.ReadByte();if($x -ge 0){$buf.Add([byte]$x)}}}catch{} }
function BufStr(){ return [System.Text.Encoding]::ASCII.GetString($buf.ToArray()) }
try{
  $port.Open(); L ('OPEN '+(Get-Date -Format 'HH:mm:ss')); Drain 500
  $buf.Clear()
  # Phase A: 狂发 Ctrl+C 40s 试图打断第二次 tftp
  L '=== PHASE A: interrupt tftp ==='
  $sw=[System.Diagnostics.Stopwatch]::StartNew(); $last=0; $broke=$false
  while($sw.Elapsed.TotalSeconds -lt 40){
    if(($sw.ElapsedMilliseconds-$last) -ge 60){try{$port.Write([string][char]3)}catch{}; $last=$sw.ElapsedMilliseconds}
    ReadIn
    if((BufStr) -match 'fastboot#'){L ('INTERRUPTED at '+[int]$sw.Elapsed.TotalSeconds+'s');$broke=$true;break}
    Start-Sleep -Milliseconds 10
  }
  if(-not $broke){L 'NOT interrupted - tftp still running; will queue mmc write'}
  Start-Sleep -Milliseconds 500; Drain 800
  $buf.Clear()
  # Phase B: 直接发 mmc write（不带裸CR唤醒，避免重复上一条tftp命令）
  L ('=== PHASE B: mmc write '+(Get-Date -Format 'HH:mm:ss')+' ===')
  $port.Write('mmc write 0 0x10000000 0x6A000 0x200000'+$CR)
  L 'SENT: mmc write 0 0x10000000 0x6A000 0x200000'
  # 等 'blocks written: OK'，最多 1500s（若tftp还在传，命令排队执行）
  $ok=$false; $sw2=[System.Diagnostics.Stopwatch]::StartNew(); $last2=0
  while($sw2.Elapsed.TotalSeconds -lt 1500){
    ReadIn
    if((BufStr) -match 'blocks written: OK'){$ok=$true;break}
    $e=$sw2.Elapsed.TotalSeconds
    if(($e-$last2) -ge 60){L ('  wait[write] '+[int]$e+'s buf='+$buf.Count);$last2=$e}
    Start-Sleep -Milliseconds 100
  }
  $tail=(BufStr) -replace "`r",''
  L ('WRITE tail: '+$tail.Substring([Math]::Max(0,$tail.Length-500)))
  if($ok){L 'FLASH SUCCESS'}else{L 'WRITE TIMEOUT'}
}catch{L ('ERR='+$_.Exception.Message)}finally{try{if($port.IsOpen){$port.Close()}}catch{}}
L 'DONE'
