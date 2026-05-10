#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$LogsDir = "$OpenClawDir\logs"
$BackupDir = "$OpenClawDir\workspace\backups\config"
$SessionLogDir = "$OpenClawDir\sessions"

$SessionLogRetentionDays = 30
$BackupRetentionDays = 7

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

function Compress-LogFile {
    param([string]$FilePath)
    try {
        $gzipPath = "$FilePath.gz"
        $content = Get-Content -Path $FilePath -Raw -Encoding UTF8
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($content)
        $ms = New-Object System.IO.MemoryStream
        $gzip = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress)
        $gzip.Write($bytes, 0, $bytes.Length)
        $gzip.Close()
        [System.IO.File]::WriteAllBytes($gzipPath, $ms.ToArray())
        Remove-Item $FilePath -Force
        return $gzipPath
    } catch {
        Write-Log "[WARN] 压缩失败: $FilePath - $_" "WARN"
        return $null
    }
}

try {
    Write-Log "=== 日志清理开始 ==="

    $totalDeleted = 0
    $totalCompressed = 0
    $totalFreedMB = 0

    # 1. 清理 session 日志
    if (Test-Path $SessionLogDir) {
        Write-Log "检查 Session 日志目录..."
        $sessionFiles = Get-ChildItem -Path $SessionLogDir -Recurse -Include "*.jsonl","*.trajectory.jsonl" -ErrorAction SilentlyContinue
        $cutoffDate = (Get-Date).AddDays(-$SessionLogRetentionDays)

        foreach ($file in $sessionFiles) {
            if ($file.LastWriteTime -lt $cutoffDate) {
                $sizeMB = [math]::Round($file.Length / 1MB, 2)
                Remove-Item $file.FullName -Force
                $totalDeleted++
                $totalFreedMB += $sizeMB
            }
        }
    }

    # 2. 清理旧备份
    if (Test-Path $BackupDir) {
        Write-Log "检查配置文件备份..."
        $backupFiles = Get-ChildItem -Path $BackupDir -Include "*.bak.*" -ErrorAction SilentlyContinue
        $backupCutoff = (Get-Date).AddDays(-$BackupRetentionDays)

        foreach ($file in $backupFiles) {
            if ($file.LastWriteTime -lt $backupCutoff) {
                $sizeMB = [math]::Round($file.Length / 1MB, 2)
                $metaFile = "$($file.FullName).meta"
                if (Test-Path $metaFile) { Remove-Item $metaFile -Force }
                Remove-Item $file.FullName -Force
                $totalDeleted++
                $totalFreedMB += $sizeMB
            }
        }
    }

    # 3. 统计报告
    Write-Log ""
    Write-Log "=== 清理报告 ==="
    Write-Log "删除文件数: $totalDeleted"
    Write-Log "压缩文件数: $totalCompressed"
    Write-Log "释放空间: $([math]::Round($totalFreedMB, 2)) MB"
    Write-Log "=== 清理完成 ==="

} catch {
    Write-Log "[ERROR] 清理出错: $_" "ERROR"
    exit 1
}