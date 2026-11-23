# ============================================================
#  ADMIN-enable-wsl.ps1
#  必须以管理员身份运行 —— 真正启用 WSL 功能
#
#  用法：
#    · 右键本文件 → "使用 PowerShell 运行"（会自动请求提权）
#    · 或在管理员 PowerShell 里：
#        powershell -ExecutionPolicy Bypass -File .\ADMIN-enable-wsl.ps1
#
#  背景：Build 26300 上，之前的 DISM 调用全部因权限不足失败（exit=740），
#        所以 WSL 功能从未真正启用，重启多少次都没有 LxssManager 服务。
# ============================================================

$LogPath = 'C:\Users\34468\Desktop\dsh\tbx1-2e-linux-server\admin-enable-wsl.log'

function W($m) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    Write-Host $line
}

Set-Content -Path $LogPath -Value "===== 管理员启用 WSL $(Get-Date) =====" -Encoding UTF8

# ---------- 提权检查 ----------
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)
$isElevated = $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# IsInRole 在 UAC 过滤下会假阳性，用写保护目录实测
$testFile = "$env:SystemRoot\System32\__wsl_test.tmp"
$canWrite = $false
try {
    [System.IO.File]::WriteAllText($testFile, 'x')
    Remove-Item $testFile -Force -ErrorAction SilentlyContinue
    $canWrite = $true
} catch {}

W "用户: $($id.Name)"
W "IsInRole(Admin): $isElevated"
W "实际可写 System32: $canWrite"

if (-not $canWrite) {
    W ""
    W "!!!!! 没有真正的管理员权限，DISM 会失败 !!!!!"
    W "请右键本文件 → 使用 PowerShell 运行，并在 UAC 弹窗点『是』"
    W ""
    Write-Host ""
    Write-Host "按任意键关闭..." -ForegroundColor Yellow
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    exit 1
}

W "权限确认：已提权"
Write-Host ""

# ---------- 启用功能 ----------
W "---------- 启用 Microsoft-Windows-Subsystem-Linux ----------"
$out1 = & dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart 2>&1 | Out-String
$code1 = $LASTEXITCODE
W "exit = $code1"
foreach ($l in ($out1 -split "`n" | Where-Object { $_.Trim() })) { W "  $l" }

Write-Host ""
W "---------- 启用 VirtualMachinePlatform ----------"
$out2 = & dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart 2>&1 | Out-String
$code2 = $LASTEXITCODE
W "exit = $code2"
foreach ($l in ($out2 -split "`n" | Where-Object { $_.Trim() })) { W "  $l" }

# ---------- 验证 ----------
Write-Host ""
W "---------- 验证 ----------"
foreach ($f in 'Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') {
    try {
        $r = Get-WindowsOptionalFeature -Online -FeatureName $f -ErrorAction Stop
        W "  $f = $($r.State)"
    } catch {
        W "  $f : 查询失败"
    }
}

$svcKey = Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\LxssManager'
$svcDll = Test-Path "$env:SystemRoot\System32\LxssManager.dll"
W "  LxssManager 注册表键: $svcKey"
W "  LxssManager.dll     : $svcDll"

$needReboot = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
W "  RebootPending       : $needReboot"

# ---------- 结论 ----------
Write-Host ""
if ($code1 -eq 0 -and $code2 -eq 0) {
    Write-Host "================================================================" -ForegroundColor Green
    Write-Host "  启用成功。" -ForegroundColor Green
    Write-Host "" -ForegroundColor Green
    if ($needReboot) {
        Write-Host "  现在必须重启电脑，重启后 LxssManager 才会出现。" -ForegroundColor Yellow
        Write-Host "  重启后运行：" -ForegroundColor Yellow
        Write-Host "      powershell -ExecutionPolicy Bypass -File .\04-import-ubuntu-mirror.ps1" -ForegroundColor White
    } else {
        Write-Host "  无需重启，可以直接运行 04 脚本导入 Ubuntu。" -ForegroundColor Green
    }
    Write-Host "================================================================" -ForegroundColor Green
    W "结果：成功"
} else {
    Write-Host "================================================================" -ForegroundColor Red
    Write-Host "  启用失败（exit $code1 / $code2）" -ForegroundColor Red
    Write-Host "  常见原因：" -ForegroundColor Yellow
    Write-Host "    · 系统镜像被精简，WinSxS 里缺组件" -ForegroundColor Gray
    Write-Host "    · 组策略禁用了可选功能安装" -ForegroundColor Gray
    Write-Host "  处理：看 $LogPath 里的 DISM 详细输出" -ForegroundColor Gray
    Write-Host "================================================================" -ForegroundColor Red
    W "结果：失败"
}

Write-Host ""
Write-Host "日志：$LogPath" -ForegroundColor Cyan
Write-Host ""
Write-Host "按任意键关闭..." -ForegroundColor DarkGray
try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch {}
