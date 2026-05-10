#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$BackupDir = "$OpenClawDir\workspace\backups\config"
$ConfigFile = "$OpenClawDir\openclaw.json"
$MaxBackups = 20

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] $Message"
}

try {
    Write-Log "开始备份配置文件..."

    if (-not (Test-Path $ConfigFile)) {
        Write-Log "[ERROR] 配置文件不存在: $ConfigFile"
        exit 1
    }

    if (-not (Test-Path $BackupDir)) {
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
    }

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backupFileName = "openclaw.json.bak.$timestamp"
    $backupPath = Join-Path $BackupDir $backupFileName

    Copy-Item -Path $ConfigFile -Destination $backupPath -Force

    # 元数据
    $metaPath = "$backupPath.meta"
    @{
        timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        source = $ConfigFile
        version = try { (Get-Content $ConfigFile | ConvertFrom-Json).version } catch { "unknown" }
    } | ConvertTo-Json | Set-Content -Path $metaPath -Encoding UTF8

    Write-Log "备份成功: $backupPath"

    # 清理旧备份
    $allBackups = Get-ChildItem -Path $BackupDir -Filter "openclaw.json.bak.*" |
        Sort-Object LastWriteTime -Descending

    if ($allBackups.Count -gt $MaxBackups) {
        $toDelete = $allBackups | Select-Object -Skip $MaxBackups
        foreach ($file in $toDelete) {
            $metaFile = "$($file.FullName).meta"
            if (Test-Path $metaFile) { Remove-Item $metaFile -Force }
            Remove-Item $file.FullName -Force
            Write-Log "已删除旧备份: $($file.Name)"
        }
    }

    Write-Log "备份完成，当前备份数量: $((Get-ChildItem -Path $BackupDir -Filter "openclaw.json.bak.*").Count) / $MaxBackups"

} catch {
    Write-Log "[ERROR] 备份失败: $_"
    exit 1
}