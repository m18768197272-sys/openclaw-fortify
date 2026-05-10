#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$WorkspaceDir = "$OpenClawDir\workspace"
$ScriptsDir = "$WorkspaceDir\scripts"
$TaskName = "OpenClaw-Gateway-Watchdog"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

try {
    Write-Log ""
    Write-Log "=========================================="
    Write-Log "  OpenClaw 稳定性加固 - 卸载"
    Write-Log "=========================================="
    Write-Log ""

    # Step 1: 移除计划任务
    Write-Log "[Step 1] 移除计划任务..."
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Log "[OK] 计划任务已移除" "OK"
    } else {
        Write-Log "[INFO] 计划任务不存在，跳过" "INFO"
    }

    # Step 2: 删除脚本
    Write-Log ""
    Write-Log "[Step 2] 删除脚本文件..."

    if (Test-Path $ScriptsDir) {
        $scripts = Get-ChildItem -Path $ScriptsDir -Filter "*.ps1" -ErrorAction SilentlyContinue
        foreach ($s in $scripts) {
            Write-Log "  删除: $($s.Name)"
            Remove-Item $s.FullName -Force
        }
        Write-Log "[OK] 脚本文件已删除" "OK"
    } else {
        Write-Log "[INFO] 脚本目录不存在" "INFO"
    }

    # Step 3: 保留备份数据提示
    Write-Log ""
    Write-Log "[Step 3] 备份数据保留位置:"
    Write-Log "  - 配置文件备份: $OpenClawDir\workspace\backups\config"
    Write-Log "  - 完整备份: $OpenClawDir\workspace\backups\fullbackup"
    Write-Log "  - 日志文件: $OpenClawDir\logs"
    Write-Log ""
    Write-Log "[INFO] 如需彻底清理，可手动删除上述目录" "INFO"

    Write-Log ""
    Write-Log "=========================================="
    Write-Log "  卸载完成"
    Write-Log "=========================================="

} catch {
    Write-Log ""
    Write-Log "[ERROR] 卸载失败: $_" "ERROR"
    exit 1
}