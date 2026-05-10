#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$LogsDir = "$OpenClawDir\logs"
$CrashLog = "$LogsDir\crash-count.log"
$MaxCrashesPerInterval = 5
$CheckIntervalMinutes = 10

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logLine = "[$timestamp] [$Level] $Message"
    Write-Host $logLine
    "$logLine" | Add-Content -Path "$LogsDir\watchdog.log" -Encoding UTF8
}

function Get-GatewayProcess {
    try {
        $processes = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
            $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
            ($cmdLine -like "*openclaw*gateway*" -or
             $cmdLine -like "*qclaw*gateway*" -or
             $cmdLine -like "*openclaw*" -or
             $cmdLine -like "*qclaw*")
        }
        if (-not $processes -or @($processes).Count -eq 0) {
            return Get-Process -Name "node" -ErrorAction SilentlyContinue
        }
        return $processes
    } catch {
        return Get-Process -Name "node" -ErrorAction SilentlyContinue
    }
}

function Get-CrashCount-LastMinutes {
    param([int]$Minutes)

    if (-not (Test-Path $CrashLog)) { return 0 }

    $cutoff = (Get-Date).AddMinutes(-$Minutes)
    $crashes = Get-Content -Path $CrashLog -Encoding UTF8 |
        Where-Object { $_ -match "^\d{4}-\d{2}-\d{2}" } |
        ForEach-Object {
            if ($_ -match "^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})") {
                try { [DateTime]::ParseExact($matches[1], "yyyy-MM-dd HH:mm:ss", $null) } catch { $null }
            }
        } |
        Where-Object { $_ -ne $null -and $_ -gt $cutoff }

    return ($crashes | Measure-Object).Count
}

function Add-CrashRecord {
    param([string]$Reason = "unknown")

    if (-not (Test-Path $LogsDir)) { New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null }

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    "$timestamp | $Reason" | Add-Content -Path $CrashLog -Encoding UTF8
}

function Start-GatewayIfNeeded {
    try {
        Write-Log "正在启动 OpenClaw Gateway..."

        $startupMethods = @(
            { Start-Process "openclaw" -ArgumentList "gateway start" -NoNewWindow },
            { Start-Process "qclaw" -ArgumentList "gateway start" -NoNewWindow },
            { Start-Process "node" -ArgumentList "$env:APPDATA\npm\node_modules\openclaw\dist\gateway.js" -NoNewWindow }
        )

        foreach ($method in $startupMethods) {
            try {
                & $method
                Start-Sleep -Seconds 3
                $checkProcess = Get-GatewayProcess
                if ($checkProcess) {
                    Write-Log "[OK] Gateway 启动成功 (PID: $($checkProcess[0].ProcessId))" "OK"
                    return $true
                }
            } catch { continue }
        }

        Write-Log "[WARN] 未能确认 Gateway 启动状态" "WARN"
        return $true

    } catch {
        Write-Log "[ERROR] 启动 Gateway 失败: $_" "ERROR"
        return $false
    }
}

# === 主逻辑 ===
try {
    Write-Log "=== OpenClaw Gateway 看门狗检查 ==="

    $gatewayProcess = Get-GatewayProcess

    if ($gatewayProcess) {
        $firstProcess = $gatewayProcess[0]
        $procId = if ($firstProcess.ProcessId) { $firstProcess.ProcessId } elseif ($firstProcess.Id) { $firstProcess.Id } else { "?" }
        $mem = if ($firstProcess.WorkingSetSize) { [math]::Round($firstProcess.WorkingSetSize/1MB, 1) } elseif ($firstProcess.WorkingSet64) { [math]::Round($firstProcess.WorkingSet64/1MB, 1) } else { "?" }
        Write-Log "[OK] Gateway 进程运行中 (PID: $procId, 内存: $mem MB)"
        exit 0
    }

    Write-Log "[WARN] Gateway 进程未运行"

    $recentCrashes = Get-CrashCount-LastMinutes -Minutes $CheckIntervalMinutes
    Write-Log "最近 $CheckIntervalMinutes 分钟内崩溃次数: $recentCrashes / $MaxCrashesPerInterval"

    if ($recentCrashes -ge $MaxCrashesPerInterval) {
        Write-Log "[CIRCUIT-BREAKER] 检测到频繁崩溃，停止自动重启" "ERROR"

        try {
            $sourceExists = Get-EventLog -LogName Application -Source "OpenClaw" -ErrorAction SilentlyContinue
            if (-not $sourceExists) {
                New-EventLog -LogName Application -Source "OpenClaw" -ErrorAction SilentlyContinue
            }
            Write-EventLog -LogName Application -Source "OpenClaw" -EventId 1001 -EntryType Error `
                -Message "OpenClaw Gateway 已连续崩溃 $recentCrashes 次。断路器已触发，停止自动重启。请检查日志。"
        } catch {
            Write-Log "[WARN] 写入系统事件日志失败: $_" "WARN"
        }

        exit 2
    }

    Add-CrashRecord -Reason "process-not-found-restart"
    $started = Start-GatewayIfNeeded

    if ($started) {
        Write-Log "看门狗操作完成"
    }

    exit 0

} catch {
    Write-Log "[ERROR] 看门狗执行出错: $_" "ERROR"
    exit 1
}