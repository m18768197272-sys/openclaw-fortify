#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$LogsDir = "$OpenClawDir\logs"
$MemoryLog = "$LogsDir\memory.log"

# 内存阈值 (MB)
$ThresholdWarn = 2560
$ThresholdCompact = 3584
$ThresholdRestart = 4096

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logLine = "[$timestamp] [$Level] $Message"
    Write-Host $logLine
    "$logLine" | Add-Content -Path $MemoryLog -Encoding UTF8
}

function Get-OpenClawMemory {
    $processes = $null
    try {
        $processes = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
            $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
            ($cmdLine -like "*openclaw*" -or $cmdLine -like "*qclaw*" -or $cmdLine -like "*gateway*")
        }
    } catch {}

    if (-not $processes -or @($processes).Count -eq 0) {
        $processes = Get-Process -Name "node" -ErrorAction SilentlyContinue
    }

    $totalMemoryMB = 0
    foreach ($p in $processes) {
        $memBytes = if ($p.WorkingSetSize) { $p.WorkingSetSize } elseif ($p.WorkingSet64) { $p.WorkingSet64 } else { 0 }
        $totalMemoryMB += [math]::Round($memBytes / 1MB, 1)
    }

    return @{
        TotalMB = $totalMemoryMB
        Processes = $processes
    }
}

function Invoke-MemoryCompact {
    try {
        Write-Log "[ACTION] 执行 session compact..." "ACTION"
        $output = openclaw sessions compact 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Log "[OK] Session compact 完成" "OK"
            return $true
        }
    } catch {
        Write-Log "[WARN] Session compact 失败或不可用" "WARN"
    }
    return $false
}

function Restart-Gateway {
    try {
        Write-Log "[ACTION] 触发 Gateway 重启..." "ACTION"
        $methods = @(
            { openclaw gateway restart },
            { qclaw gateway restart }
        )
        foreach ($m in $methods) {
            try {
                & $m 2>&1 | Out-Null
                Start-Sleep -Seconds 5
                Write-Log "[OK] Gateway 重启命令已发送" "OK"
                return $true
            } catch { continue }
        }
    } catch {
        Write-Log "[ERROR] 重启 Gateway 失败: $_" "ERROR"
    }
    return $false
}

# === 主逻辑 ===
try {
    if (-not (Test-Path $LogsDir)) {
        New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null
    }

    $memInfo = Get-OpenClawMemory
    $totalMB = $memInfo.TotalMB
    $processCount = $memInfo.Processes.Count

    $status = "正常"
    $action = "无"

    if ($totalMB -gt $ThresholdRestart) {
        $status = "危险"
        $action = "重启Gateway"
        Restart-Gateway
    } elseif ($totalMB -gt $ThresholdCompact) {
        $status = "警告-压缩"
        $action = "执行session_compact"
        Invoke-MemoryCompact
    } elseif ($totalMB -gt $ThresholdWarn) {
        $status = "警告"
        $action = "记录"
    }

    $procIds = ($memInfo.Processes | ForEach-Object { if ($_.ProcessId) { $_.ProcessId } else { $_.Id } }) -join ","
    Write-Log "RSS=$totalMB MB | 进程数=$processCount | 状态=$status | 动作=$action | PIDs=$procIds"

    exit 0

} catch {
    Write-Log "[ERROR] 内存监控出错: $_" "ERROR"
    exit 1
}