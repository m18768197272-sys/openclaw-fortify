#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$LogsDir = "$OpenClawDir\logs"
$HealthLog = "$LogsDir\healthcheck.log"
$ConfigFile = "$OpenClawDir\openclaw.json"

$MinDiskGB = 20
$GatewayPort = 18789
$OllamaPort = 11434
$RecentLogMinutes = 5

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logLine = "[$timestamp] [$Level] $Message"
    Write-Host $logLine
    "$logLine" | Add-Content -Path $HealthLog -Encoding UTF8
}

function Test-Item {
    param([string]$Name, [scriptblock]$Test, [string]$SuccessMsg, [string]$FailMsg)
    $result = & $Test
    if ($result) {
        Write-Log "[OK] [CHECK] $Name - $SuccessMsg" "PASS"
        return @{ Name = $Name; Status = "PASS"; Message = $SuccessMsg }
    } else {
        Write-Log "[FAIL] [CHECK] $Name - $FailMsg" "FAIL"
        return @{ Name = $Name; Status = "FAIL"; Message = $FailMsg }
    }
}

try {
    Write-Log ""
    Write-Log "========== OpenClaw 健康检查 =========="
    Write-Log "检查时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    Write-Log ""

    $checks = @()
    $overallPass = $true

    # 1. Gateway 进程
    $gatewayProcess = $null
    try {
        $gatewayProcess = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
            $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
            ($cmdLine -like "*openclaw*gateway*" -or
             $cmdLine -like "*qclaw*gateway*" -or
             $cmdLine -like "*openclaw*" -or
             $cmdLine -like "*qclaw*")
        }
        if (-not $gatewayProcess -or @($gatewayProcess).Count -eq 0) {
            $gatewayProcess = Get-Process -Name "node" -ErrorAction SilentlyContinue
        }
    } catch {
        $gatewayProcess = Get-Process -Name "node" -ErrorAction SilentlyContinue
    }

    $processCount = if ($gatewayProcess) { @($gatewayProcess).Count } else { 0 }
    $firstProcess = if ($gatewayProcess -and $processCount -gt 0) { $gatewayProcess[0] } else { $null }

    $memInfo = "N/A"
    if ($firstProcess) {
        $procId = if ($firstProcess.ProcessId) { $firstProcess.ProcessId } elseif ($firstProcess.Id) { $firstProcess.Id } else { "?" }
        $mem = if ($firstProcess.WorkingSetSize) { [math]::Round($firstProcess.WorkingSetSize/1MB, 1) } elseif ($firstProcess.WorkingSet64) { [math]::Round($firstProcess.WorkingSet64/1MB, 1) } else { "?" }
        $memInfo = "PID: $procId, 内存: $mem MB"
    }

    $checks += Test-Item -Name "Gateway 进程" -Test {
        return $null -ne $gatewayProcess -and $processCount -gt 0
    } -SuccessMsg "运行中 ($memInfo)" -FailMsg "未运行"

    # 2. Gateway 端口
    $portCheck = Get-NetTCPConnection -LocalPort $GatewayPort -ErrorAction SilentlyContinue
    $checks += Test-Item -Name "Gateway 端口 ($GatewayPort)" -Test {
        return $null -ne $portCheck -and $portCheck.Count -gt 0
    } -SuccessMsg "监听中" -FailMsg "未监听"

    # 3. Ollama 服务
    $checks += Test-Item -Name "Ollama 服务 (端口 $OllamaPort)" -Test {
        try {
            $response = Invoke-WebRequest -Uri "http://localhost:$OllamaPort/api/tags" -TimeoutSec 3 -ErrorAction SilentlyContinue
            return $response.StatusCode -eq 200
        } catch { return $false }
    } -SuccessMsg "运行正常" -FailMsg "未运行或无响应"

    # 4. C盘空间
    $disk = Get-PSDrive -Name "C" -ErrorAction SilentlyContinue
    $freeGB = [math]::Round($disk.Free / 1GB, 1)
    $checks += Test-Item -Name "C盘剩余空间" -Test {
        return $freeGB -gt $MinDiskGB
    } -SuccessMsg "剩余 ${freeGB} GB" -FailMsg "剩余 ${freeGB} GB（低于 ${MinDiskGB} GB）"

    # 5. 最近日志错误
    $recentLogs = Get-ChildItem -Path $LogsDir -Filter "*.log" -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-$RecentLogMinutes) }

    $hasErrors = $false
    foreach ($log in $recentLogs) {
        $content = Get-Content -Path $log.FullName -Raw -Encoding UTF8
        if ($content -match "(error|crash|fail|exception)" -and $content -notmatch "INFO.*\[PASS\]") {
            $hasErrors = $true
            break
        }
    }
    $checks += Test-Item -Name "最近日志错误" -Test { return -not $hasErrors } `
      -SuccessMsg "无错误" -FailMsg "发现错误关键字，请检查日志"

    # 6. 配置文件有效性
    $configValid = $false
    if (Test-Path $ConfigFile) {
        try {
            $raw = Get-Content -Path $ConfigFile -Raw -Encoding UTF8
            $null = $raw | ConvertFrom-Json
            $configValid = $true
        } catch {}
    }
    $checks += Test-Item -Name "配置文件有效性" -Test { return $configValid } `
      -SuccessMsg "JSON 有效" -FailMsg "JSON 格式错误"

    # 7. 模型可用性
    $modelOk = $false
    try {
        foreach ($cmd in @("openclaw", "qclaw")) {
            $modelList = & $cmd models list 2>&1
            if ($LASTEXITCODE -eq 0 -and $modelList -notmatch "error") {
                $modelOk = $true
                break
            }
        }
    } catch { $modelOk = $false }
    $checks += Test-Item -Name "模型列表" -Test { return $modelOk } `
      -SuccessMsg "可获取" -FailMsg "无法获取，可能配置问题"

    # 汇总
    Write-Log ""
    Write-Log "========== 检查汇总 =========="
    $passCount = ($checks | Where-Object { $_.Status -eq "PASS" }).Count
    $failCount = ($checks | Where-Object { $_.Status -eq "FAIL" }).Count

    foreach ($check in $checks) {
        $overallPass = $overallPass -and ($check.Status -eq "PASS")
    }

    if ($overallPass) {
        Write-Log "[SUMMARY] 全部通过 ($passCount/$($checks.Count))" "PASS"
    } else {
        Write-Log "[SUMMARY] 发现问题 ($failCount 个失败)" "FAIL"
    }

    Write-Log "==================================="

    exit $(if ($overallPass) { 0 } else { 1 })

} catch {
    Write-Log "[ERROR] 健康检查出错: $_" "ERROR"
    exit 1
}