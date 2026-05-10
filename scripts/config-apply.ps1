#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

param(
    [Parameter(Mandatory=$true, ParameterSetName="FilePath")]
    [string]$NewConfigPath,

    [Parameter(Mandatory=$true, ParameterSetName="JsonString")]
    [string]$JsonString
)

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$ScriptsDir = "$OpenClawDir\workspace\scripts"
$ConfigFile = "$OpenClawDir\openclaw.json"
$BackupScript = "$ScriptsDir\config-backup.ps1"
$ValidateScript = "$ScriptsDir\config-validate.ps1"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

try {
    Write-Log "=== 开始安全写入配置 ==="

    # Step 1: 备份
    Write-Log "Step 1: 备份当前配置..."
    if (Test-Path $BackupScript) {
        & $BackupScript
        if ($LASTEXITCODE -ne 0) { throw "备份失败" }
    } else {
        Write-Log "[WARN] 备份脚本不存在，手动备份..." "WARN"
        $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $backupDir = "$OpenClawDir\workspace\backups\config"
        if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
        Copy-Item $ConfigFile "$backupDir\openclaw.json.bak.$timestamp" -Force
    }

    # Step 2: 准备新配置
    Write-Log "Step 2: 准备新配置..."
    if ($NewConfigPath) {
        if (-not (Test-Path $NewConfigPath)) { throw "新配置文件不存在: $NewConfigPath" }
        $newContent = Get-Content -Path $NewConfigPath -Raw -Encoding UTF8
    } else {
        $newContent = $JsonString
    }

    # Step 3: 验证 JSON 语法
    Write-Log "Step 3: 验证新配置..."
    try {
        $tempConfig = $newContent | ConvertFrom-Json
    } catch {
        Write-Log "[FAIL] 新配置 JSON 语法错误: $_" "FAIL"
        exit 1
    }

    $requiredTopFields = @("agents", "channels", "bindings", "models")
    $hasErrors = $false
    foreach ($field in $requiredTopFields) {
        if ($tempConfig.PSObject.Properties.Name -notcontains $field) {
            Write-Log "缺少必填字段: $field" "FAIL"
            $hasErrors = $true
        }
    }
    if ($hasErrors) { exit 1 }

    # Step 4: 写入临时文件
    Write-Log "Step 4: 写入配置文件..."
    $tempFile = "$ConfigFile.tmp"
    [System.IO.File]::WriteAllText($tempFile, $newContent, (New-Object System.Text.UTF8Encoding $true))

    # Step 5: 原子替换
    Remove-Item $ConfigFile -Force -ErrorAction SilentlyContinue
    Move-Item $tempFile $ConfigFile -Force
    Write-Log "配置已写入: $ConfigFile"

    # Step 6: 等待配置生效
    Write-Log "Step 5: 等待配置生效 (5秒)..."
    Start-Sleep -Seconds 5

    # Step 7: 验证
    Write-Log "Step 6: 验证新配置..."
    if (Test-Path $ValidateScript) {
        $validationOutput = & $ValidateScript 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "[FAIL] 验证失败，正在回滚..." "FAIL"

            $backupDir = "$OpenClawDir\workspace\backups\config"
            $latestBackup = Get-ChildItem -Path $backupDir -Filter "openclaw.json.bak.*" |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1

            if ($latestBackup) {
                Copy-Item $latestBackup.FullName $ConfigFile -Force
                Write-Log "[ROLLBACK] 已回滚到: $($latestBackup.Name)"
            }

            Write-Log "[FAIL] 回滚完成，请检查配置问题" "FAIL"
            exit 1
        }
    }

    Write-Log "=== 配置写入成功 ===" "PASS"

} catch {
    Write-Log "[ERROR] 写入失败: $_" "ERROR"
    exit 1
}