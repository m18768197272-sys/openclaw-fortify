#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$WorkspaceDir = "$OpenClawDir\workspace"
$BackupDir = "$WorkspaceDir\backups\fullbackup"
$ScriptsDir = "$WorkspaceDir\scripts"
$ConfigFile = "$OpenClawDir\openclaw.json"
$RollbackScript = "$ScriptsDir\rollback.ps1"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

function Get-CurrentVersion {
    foreach ($cmd in @("openclaw", "qclaw")) {
        try {
            $output = & $cmd --version 2>&1
            if ($output -match "\d+\.\d+\.\d+") {
                return @{ cmd = $cmd; version = $matches[0] }
            }
        } catch {}
    }
    return @{ cmd = "openclaw"; version = "unknown" }
}

function Stop-Gateway {
    $stopCommands = @("openclaw gateway stop", "qclaw gateway stop")
    foreach ($cmd in $stopCommands) {
        try { Invoke-Expression $cmd 2>&1 | Out-Null } catch {}
    }
    Start-Sleep -Seconds 10

    try {
        $processes = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
            $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
            ($cmdLine -like "*openclaw*gateway*" -or $cmdLine -like "*qclaw*gateway*")
        }
        if (-not $processes) { $processes = Get-Process -Name "node" -ErrorAction SilentlyContinue }
        if ($processes) {
            $procId = if ($processes[0].ProcessId) { $processes[0].ProcessId } else { $processes[0].Id }
            Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Start-Gateway {
    $startCommands = @("openclaw gateway start", "qclaw gateway start")
    foreach ($cmd in $startCommands) {
        try { Invoke-Expression $cmd 2>&1 | Out-Null } catch {}
    }
}

# === 主流程 ===
try {
    Write-Log "=== OpenClaw 安全升级流程 ==="
    Write-Log ""

    # Step 1: 备份
    Write-Log "[Step 1] 备份..."
    $info = Get-CurrentVersion
    $currentVersion = $info.version
    $openclawCmd = $info.cmd

    Write-Log "当前版本: $currentVersion (命令: $openclawCmd)"

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $thisBackupDir = "$BackupDir\backup-$timestamp-v$currentVersion"

    if (-not (Test-Path $thisBackupDir)) {
        New-Item -ItemType Directory -Path $thisBackupDir -Force | Out-Null
    }

    $excludePatterns = @("node_modules", "workspace\tijian-hangzhou", "logs", "*.log", "workspace\scripts")
    Write-Log "正在备份 .openclaw 目录到: $thisBackupDir"

    $items = Get-ChildItem -Path $OpenClawDir -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $skip = $false
        foreach ($pattern in $excludePatterns) {
            if ($_.FullName -like "*$pattern*") { $skip = $true; break }
        }
        -not $skip
    }

    foreach ($item in $items) {
        $relativePath = $item.FullName.Substring($OpenClawDir.Length + 1)
        $destPath = Join-Path $thisBackupDir $relativePath
        $destFolder = Split-Path $destPath -Parent
        if (-not (Test-Path $destFolder)) { New-Item -ItemType Directory -Path $destFolder -Force | Out-Null }
        if (-not $item.PSIsContainer) { Copy-Item $item.FullName -Destination $destPath -Force }
    }

    Copy-Item $ConfigFile "$thisBackupDir\openclaw.json" -Force -ErrorAction SilentlyContinue

    @{ version = $currentVersion; timestamp = $timestamp; path = $thisBackupDir } | ConvertTo-Json |
        Set-Content "$thisBackupDir\version-info.json" -Encoding UTF8

    Write-Log "[OK] 备份完成: $thisBackupDir"

    # Step 2: 停止
    Write-Log ""
    Write-Log "[Step 2] 优雅停止 Gateway..."
    Stop-Gateway

    # Step 3: 升级
    Write-Log ""
    Write-Log "[Step 3] 执行 npm 升级..."
    $npmOutput = npm update -g openclaw 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Log "[WARN] npm update 失败，尝试安装: $npmOutput" "WARN"
        npm install -g openclaw 2>&1 | Out-Null
    }

    $newInfo = Get-CurrentVersion
    $newVersion = $newInfo.version
    Write-Log "升级后版本: $newVersion"

    # Step 4: 验证
    Write-Log ""
    Write-Log "[Step 4] 验证升级结果..."
    Start-Gateway
    Write-Log "等待 15 秒让 Gateway 启动..."
    Start-Sleep -Seconds 15

    $runningProcess = $null
    try {
        $runningProcess = Get-CimInstance -ClassName Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
            $cmdLine = if ($_.CommandLine) { $_.CommandLine } else { "" }
            ($cmdLine -like "*openclaw*gateway*" -or $cmdLine -like "*qclaw*gateway*")
        }
    } catch {}
    if (-not $runningProcess) { $runningProcess = Get-Process -Name "node" -ErrorAction SilentlyContinue }

    if (-not $runningProcess) {
        Write-Log "[FAIL] Gateway 启动失败，开始回滚..." "FAIL"
        if (Test-Path $RollbackScript) {
            & $RollbackScript -BackupPath $thisBackupDir -Version $currentVersion
        } else {
            Write-Log "[ERROR] 回滚脚本不存在，需要手动恢复" "ERROR"
            Write-Log "备份位置: $thisBackupDir"
        }
        exit 1
    }

    $procId = if ($runningProcess[0].ProcessId) { $runningProcess[0].ProcessId } else { $runningProcess[0].Id }
    Write-Log "[OK] Gateway 运行正常 (PID: $procId)" "OK"

    # Step 5: doctor
    Write-Log ""
    Write-Log "[Step 5] 运行诊断检查..."
    try {
        $doctorCmd = if ($newInfo.cmd) { "$($newInfo.cmd) doctor --non-interactive" } else { "openclaw doctor --non-interactive" }
        Invoke-Expression $doctorCmd 2>&1 | Out-Null
    } catch {
        Write-Log "[WARN] doctor 检查出错: $_" "WARN"
    }

    Write-Log ""
    Write-Log "=== 升级完成 ==="
    Write-Log "旧版本: $currentVersion"
    Write-Log "新版本: $newVersion"
    Write-Log "备份位置: $thisBackupDir"
    Write-Log "如需回滚: .\$($RollbackScript -replace '.*\\', '') -BackupPath `"$thisBackupDir`" -Version `"$currentVersion`""

} catch {
    Write-Log "[ERROR] 升级过程出错: $_" "ERROR"
    exit 1
}