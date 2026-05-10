#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$WorkspaceDir = "$OpenClawDir\workspace"
$ScriptsDir = "$WorkspaceDir\scripts"
$BackupDir = "$WorkspaceDir\backups\config"
$LogsDir = "$OpenClawDir\logs"
$TaskName = "OpenClaw-Gateway-Watchdog"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

function Test-CommandExists {
    param([string]$Command)
    $null -ne (Get-Command $Command -ErrorAction SilentlyContinue)
}

function New-DirectoryIfNotExists {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        Write-Log "[OK] 创建目录: $Path"
    }
}

try {
    Write-Log ""
    Write-Log "=========================================="
    Write-Log "  OpenClaw 稳定性加固 - 一键部署"
    Write-Log "=========================================="
    Write-Log ""

    # ========== 环境检查 ==========
    Write-Log "[Step 0] 环境检查..."

    $envOk = $true

    # 检查 Node.js
    if (-not (Test-CommandExists "node")) {
        Write-Log "[FAIL] Node.js 未安装" "FAIL"
        $envOk = $false
    } else {
        $nodeVersion = node --version
        Write-Log "[OK] Node.js: $nodeVersion"
    }

    # 检查 npm
    if (-not (Test-CommandExists "npm")) {
        Write-Log "[FAIL] npm 未安装" "FAIL"
        $envOk = $false
    } else {
        $npmVersion = npm --version
        Write-Log "[OK] npm: v$npmVersion"
    }

    # 检查 OpenClaw
    $openclawCmd = $null
    foreach ($cmd in @("openclaw", "qclaw")) {
        if (Test-CommandExists $cmd) {
            $openclawCmd = $cmd
            $openclawVersion = & $cmd --version 2>&1
            Write-Log "[OK] OpenClaw ($cmd): $openclawVersion"
            break
        }
    }
    if (-not $openclawCmd) {
        Write-Log "[FAIL] OpenClaw 未安装" "FAIL"
        $envOk = $false
    }

    if (-not $envOk) {
        Write-Log ""
        Write-Log "[FAIL] 环境检查未通过，请先安装依赖" "FAIL"
        exit 1
    }

    # ========== 创建目录结构 ==========
    Write-Log ""
    Write-Log "[Step 1] 创建目录结构..."

    $dirs = @(
        $ScriptsDir,
        $BackupDir,
        $LogsDir,
        "$OpenClawDir\workspace\backups\fullbackup"
    )

    foreach ($dir in $dirs) {
        New-DirectoryIfNotExists -Path $dir
    }

    # ========== 检查脚本是否存在 ==========
    Write-Log ""
    Write-Log "[Step 2] 检查脚本文件..."

    $requiredScripts = @(
        "config-backup.ps1",
        "config-validate.ps1",
        "config-apply.ps1",
        "gateway-watchdog.ps1",
        "circuit-breaker-reset.ps1",
        "mem-watchdog.ps1",
        "safe-upgrade.ps1",
        "rollback.ps1",
        "log-cleanup.ps1",
        "healthcheck.ps1"
    )

    $missingScripts = @()
    foreach ($script in $requiredScripts) {
        $scriptPath = Join-Path $ScriptsDir $script
        if (Test-Path $scriptPath) {
            Write-Log "[OK] $script"
        } else {
            Write-Log "[MISSING] $script" "WARN"
            $missingScripts += $script
        }
    }

    if ($missingScripts.Count -gt 0) {
        Write-Log ""
        Write-Log "[FAIL] 缺少脚本: $($missingScripts -join ', ')" "FAIL"
        Write-Log "请确认所有脚本已放置到 $ScriptsDir"
        exit 1
    }

    # ========== 注册计划任务 ==========
    Write-Log ""
    Write-Log "[Step 3] 注册 Windows 计划任务..."

    $watchdogScript = Join-Path $ScriptsDir "gateway-watchdog.ps1"

    # 检查是否已存在
    $existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existingTask) {
        Write-Log "[INFO] 任务已存在，先移除旧任务..." "INFO"
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }

    # 创建任务动作
    $action = New-ScheduledTaskAction -Execute "powershell.exe" `
        -Argument "-ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File `"$watchdogScript`""

    # 触发器1：系统启动时运行
    $triggerStartup = New-ScheduledTaskTrigger -AtStartup

    # 触发器2：每 2 分钟（用于检查进程）
    $triggerInterval = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 2) -RepetitionDuration (New-TimeSpan -Days 9999)

    # 任务设置
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -RunOnlyIfNetworkAvailable:$false `
        -DontStopOnIdleEnd

    # 任务主体（SYSTEM 权限最高）
    $principal = New-ScheduledTaskPrincipal `
        -UserId "SYSTEM" `
        -LogonType ServiceAccount `
        -RunLevel Highest

    # 注册任务
    $task = Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $action `
        -Trigger @($triggerStartup, $triggerInterval) `
        -Settings $settings `
        -Principal $principal `
        -Description "OpenClaw Gateway 看门狗 - 自动监控并恢复 Gateway 进程"

    # 启动任务
    $task | Start-ScheduledTask
    Start-Sleep -Seconds 2

    # 验证任务状态
    $taskStatus = Get-ScheduledTask -TaskName $TaskName
    if ($taskStatus.State -eq "Running") {
        Write-Log "[OK] 计划任务已创建并启动 (状态: Running)" "OK"
    } else {
        Write-Log "[WARN] 计划任务已创建但状态异常: $($taskStatus.State)" "WARN"
    }

    # ========== 运行初步验证 ==========
    Write-Log ""
    Write-Log "[Step 4] 运行初步验证..."

    $validateScript = Join-Path $ScriptsDir "config-validate.ps1"
    & $validateScript
    if ($LASTEXITCODE -eq 0) {
        Write-Log "[OK] 配置文件验证通过" "OK"
    } else {
        Write-Log "[WARN] 配置文件验证失败，请检查" "WARN"
    }

    # ========== 首次备份 ==========
    Write-Log ""
    Write-Log "[Step 5] 执行首次配置备份..."
    $backupScript = Join-Path $ScriptsDir "config-backup.ps1"
    & $backupScript

    # ========== 完成 ==========
    Write-Log ""
    Write-Log "=========================================="
    Write-Log "  部署完成！"
    Write-Log "=========================================="
    Write-Log ""
    Write-Log "脚本目录: $ScriptsDir"
    Write-Log "备份目录: $BackupDir"
    Write-Log "日志目录: $LogsDir"
    Write-Log ""
    Write-Log "计划任务: $TaskName (开机自启 + 每2分钟检查)"
    Write-Log ""
    Write-Log "运行健康检查: powershell -ExecutionPolicy Bypass -File `"$ScriptsDir\healthcheck.ps1`""
    Write-Log "=========================================="

} catch {
    Write-Log ""
    Write-Log "[ERROR] 部署失败: $_" "ERROR"
    Write-Log "堆栈: $($_.ScriptStackTrace)"
    exit 1
}