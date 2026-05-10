#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$CrashLog = "$OpenClawDir\logs\crash-count.log"
$LogsDir = "$OpenClawDir\logs"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

try {
    Write-Log "=== 断路器重置 ==="

    # 1. 清空崩溃计数
    if (Test-Path $CrashLog) {
        $crashCount = (Get-Content -Path $CrashLog | Measure-Object).Count
        Clear-Content -Path $CrashLog -ErrorAction SilentlyContinue
        Write-Log "已清空崩溃日志 (共 $crashCount 条记录)"
    } else {
        Write-Log "崩溃日志文件不存在，无需清理"
    }

    # 2. 重启 Gateway
    Write-Log "正在重启 Gateway..."

    $restartMethods = @(
        { openclaw gateway stop 2>`$null; Start-Sleep -Seconds 2; openclaw gateway start },
        { qclaw gateway stop 2>`$null; Start-Sleep -Seconds 2; qclaw gateway start }
    )

    $restartSuccess = $false
    foreach ($method in $restartMethods) {
        try {
            & $method 2>&1 | Out-Null
            Start-Sleep -Seconds 5

            $process = $null
            try {
                $process = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
                    $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
                    ($cmdLine -like "*openclaw*gateway*" -or $cmdLine -like "*qclaw*gateway*")
                }
            } catch {}

            if (-not $process) {
                $process = Get-Process -Name "node" -ErrorAction SilentlyContinue
            }

            if ($process) {
                $restartSuccess = $true
                $procId = if ($process[0].ProcessId) { $process[0].ProcessId } else { $process[0].Id }
                Write-Log "[OK] Gateway 重启成功 (PID: $procId)" "OK"
                break
            }
        } catch { continue }
    }

    if (-not $restartSuccess) {
        Write-Log "[WARN] 无法确认 Gateway 重启状态，请手动检查" "WARN"
    }

    Write-Log "=== 断路器重置完成 ==="

} catch {
    Write-Log "[ERROR] 重置失败: $_" "ERROR"
    exit 1
}