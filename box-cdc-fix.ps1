# ============================================================
#  box-cdc-fix.ps1 —— CDC 芯片 TX 问题的最后尝试
#
#  usbser 的 TX 静默失败，很多时候和 DCB（设备控制块）里的
#  流控设置有关。本脚本直接操作 Win32 API 的 DCB，穷举各种
#  流控组合（fcDtr/fcRts/fOutxCtsFlow/fOutxDsrFlow/fDsrSensitivity
#  等），看哪一种能让数据真的发出去。
#
#  原理：不只是 SerialPort.DtrEnable，而是直接改底层 DCB 标志位，
#        这是 .NET 封装够不到的地方。
# ============================================================
[CmdletBinding()]
param([string]$Port)

$ErrorActionPreference='Continue'
function Head($m){ Write-Host ""; Write-Host ("="*60) -ForegroundColor DarkCyan; Write-Host "  $m" -ForegroundColor Cyan; Write-Host ("="*60) -ForegroundColor DarkCyan }

# ---- P/Invoke 定义 ----
$code = @'
using System;
using System.Runtime.InteropServices;

public class SerialRaw {
    [StructLayout(LayoutKind.Sequential)]
    public struct DCB {
        public int DCBlength;
        public int BaudRate;
        public int Flags;          // bitfield: fBinary,fParity,...fcDtr,fcRts,...
        public short wReserved;
        public short XonLim;
        public short XoffLim;
        public byte ByteSize;
        public byte Parity;
        public byte StopBits;
        public short XonChar;
        public short XoffChar;
        public short ErrorChar;
        public short EofChar;
        public short EvtChar;
        public short wReserved1;
    }

    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GetCommState(IntPtr h, ref DCB dcb);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool SetCommState(IntPtr h, ref DCB dcb);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool WriteFile(IntPtr h, byte[] buf, uint n, out uint written, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool ReadFile(IntPtr h, byte[] buf, uint n, out uint read, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool PurgeComm(IntPtr h, uint flags);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool SetupComm(IntPtr h, uint inQ, uint outQ);

    public const uint GENERIC_READ = 0x80000000;
    public const uint GENERIC_WRITE = 0x40000000;
    public const uint OPEN_EXISTING = 3;
    public const uint PURGE_TXCLEAR = 0x0004;
    public const uint PURGE_RXCLEAR = 0x0008;

    public static IntPtr Open(string port){
        string p = port.StartsWith(@"\\.\") ? port : @"\\.\" + port;
        return CreateFile(p, GENERIC_READ|GENERIC_WRITE, 0, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
    }
}
'@

try {
    if(-not ([System.Management.Automation.PSTypeName]'SerialRaw').Type){
        Add-Type -TypeDefinition $code -Language CSharp
    }
} catch {
    Write-Host "  编译 P/Invoke 失败: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# ---- 选串口 ----
$n=[System.IO.Ports.SerialPort]::GetPortNames()
if(-not $n){ Write-Host "无串口" -ForegroundColor Red; exit 1 }
if(-not $Port){ $Port = $n[0] }

Head "CDC 芯片 TX 底层诊断  $Port"
Write-Host "  直接操作 Win32 DCB，穷举流控组合" -ForegroundColor Gray
Write-Host ""

# 穷举的 Flag 组合（Flags 位定义，低16位是 bool 标志）
# 关键标志位（Windows DCB Flags 结构）：
#  fBinary=0x0001, fParity=0x0002, fOutxCtsFlow=0x0004, fOutxDsrFlow=0x0008
#  fDtrControl(2bit,位4-5), fDsrSensitivity=0x0040, fTXContinueOnXoff=0x0080
#  fOutX=0x0100, fInX=0x0200, fErrorChar=0x0400, fNull=0x0800
#  fRtsControl(2bit,位12-13), fAbortOnError=0x4000
$combos = @(
    @{ name='默认 (DTR=开 RTS=开)';        flags=0x0001 -bor (0x01 -shl 4) -bor (0x01 -shl 12) },
    @{ name='DTR=关 RTS=关';                flags=0x0001 },
    @{ name='DTR=开 RTS=关';                flags=0x0001 -bor (0x01 -shl 4) },
    @{ name='DTR=关 RTS=开';                flags=0x0001 -bor (0x01 -shl 12) },
    @{ name='纯二进制(全关)';               flags=0x0001 },
    @{ name='fOutX+fInX (软流控)';          flags=0x0001 -bor 0x0100 -bor 0x0200 },
    @{ name='fTXContinueOnXoff + DTR开RTS开'; flags=0x0001 -bor 0x0080 -bor (0x01 -shl 4) -bor (0x01 -shl 12) }
)

$success = $null
foreach($c in $combos){
    Write-Host ("  {0,-32}" -f $c.name) -NoNewline

    $h = [SerialRaw]::Open($Port)
    if($h -eq [IntPtr]::Zero -or $h -eq [IntPtr](-1)){
        Write-Host "打开失败 (err=$([System.Runtime.InteropServices.Marshal]::GetLastWin32Error()))" -ForegroundColor Red
        continue
    }

    $dcb = New-Object SerialRaw+DCB
    $dcb.DCBlength = [System.Runtime.InteropServices.Marshal]::SizeOf($dcb)
    if(-not [SerialRaw]::GetCommState($h, [ref]$dcb)){
        Write-Host "GetCommState 失败" -ForegroundColor Red
        [SerialRaw]::CloseHandle($h) | Out-Null
        continue
    }
    $dcb.BaudRate = 115200
    $dcb.ByteSize = 8
    $dcb.Parity = 0
    $dcb.StopBits = 0
    $dcb.Flags = $c.flags

    if(-not [SerialRaw]::SetCommState($h, [ref]$dcb)){
        Write-Host "SetCommState 失败 (err=$([System.Runtime.InteropServices.Marshal]::GetLastWin32Error()))" -ForegroundColor Red
        [SerialRaw]::CloseHandle($h) | Out-Null
        continue
    }

    [SerialRaw]::SetupComm($h, 4096, 4096) | Out-Null
    [SerialRaw]::PurgeComm($h, [SerialRaw]::PURGE_TXCLEAR -bor [SerialRaw]::PURGE_RXCLEAR) | Out-Null
    Start-Sleep -Milliseconds 150

    $bytes = [Text.Encoding]::ASCII.GetBytes('TXTEST')
    $written = 0
    $wr = [SerialRaw]::WriteFile($h, $bytes, [uint32]$bytes.Length, [ref]$written, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 400

    $rbuf = New-Object byte[] 512
    $read = 0
    $rd = [SerialRaw]::ReadFile($h, $rbuf, 512, [ref]$read, [IntPtr]::Zero)

    [SerialRaw]::CloseHandle($h) | Out-Null

    if($written -gt 0){
        $got = if($read -gt 0){ [Text.Encoding]::ASCII.GetString($rbuf,0,$read) } else { '' }
        Write-Host "写 $written 字节, 读 $read 字节" -NoNewline -ForegroundColor Green
        if($got){ Write-Host "  收到 '$got'" -ForegroundColor Green }
        else { Write-Host "" }
        if(-not $success -and $written -gt 0){ $success = $c.name }
    } else {
        Write-Host "写 0 字节" -ForegroundColor Red
    }
}

Head "结论"
if($success){
    Write-Host "  至少有一组能写入" -ForegroundColor Green
} else {
    Write-Host "  所有流控组合都无法让数据写出去" -ForegroundColor Red
    Write-Host ""
    Write-Host "  注意：这个测试是把 TXD-短接-RXD 做的，还是接着盒子做的？" -ForegroundColor Yellow
    Write-Host "  两种情况下'写0字节'的含义不同：" -ForegroundColor Gray
    Write-Host "    · 短接时写0字节 → 驱动层就废了，硬件问题" -ForegroundColor Gray
    Write-Host "    · 接着盒子写0字节 → 可能是盒子没回，但数据可能出去了" -ForegroundColor Gray
}
