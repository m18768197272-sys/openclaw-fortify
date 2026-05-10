#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

param(
    [string]$Version,
    [string]$BackupPath
)

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$BackupDir = "$OpenClawDir\workspace\backups\fullbackup"
$ConfigFile = "$OpenClawDir\openclaw.json"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

try {
    Write-Log "=== OpenClaw 回滚流程 ==="

    # 确定备份路径
    if (-not $BackupPath) {
        $latestBackup = Get-ChildItem -Path $BackupDir -Directory |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1

        if (-not $latestBackup) {
            Write-Log "[FAIL] 未找到备份目录" "FAIL"
            exit 1
        }

        $BackupPath = $latestBackup.FullName
        Write-Log "使用最新备份: $BackupPath"
    }

    if (-not (Test-Path $BackupPath)) {
        Write-Log "[FAIL] 备份目录不存在: $BackupPath" "FAIL"
        exit 1
    }

    $versionInfoPath = Join-Path $BackupPath "version-info.json"
    if (Test-Path $versionInfoPath) {
        $versionInfo = Get-Content -Path $versionInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $Version -and $versionInfo.version) {
            $Version = $versionInfo.version
        }
    }

    # Step 1: 停止
    Write-Log "Step 1: 停止 Gateway..."
    $stopCmds = @("openclaw gateway stop", "qclaw gateway stop")
    foreach ($cmd in $stopCmds) { try { Invoke-Expression $cmd 2>&1 | Out-Null } catch {} }
    Start-Sleep -Seconds 5

    # Step 2: 恢复配置
    Write-Log "Step 2: 恢复配置文件..."
    $backupConfig = Join-Path $BackupPath "openclaw.json"
    if (Test-Path $backupConfig) {
        Copy-Item $backupConfig $ConfigFile -Force
        Write-Log "[OK] 配置文件已恢复"
    }

    # Step 3: npm 回滚
    if ($Version) {
        Write-Log "Step 3: 恢复 npm 包到版本 $Version..."
        npm install -g openclaw@$Version 2>&1 | Out-Null
        Write-Log "[OK] npm 包已回滚"
    }

    # Step 4: 重启
    Write-Log "Step 4: 重启 Gateway..."
    $startCmds = @("openclaw gateway start", "qclaw gateway start")
    foreach ($cmd in $startCmds) { try { Invoke-Expression $cmd 2>&1 | Out-Null } catch {} }

    Write-Log ""
    Write-Log "=== 回滚完成 ==="
    if ($Version) { Write-Log "已回滚到版本: $Version" }
    Write-Log "备份来源: $BackupPath"

} catch {
    Write-Log "[ERROR] 回滚失败: $_" "ERROR"
    exit 1
}