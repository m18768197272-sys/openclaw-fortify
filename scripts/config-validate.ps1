#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# === 变量定义 ===
$OpenClawDir = "$env:USERPROFILE\.openclaw"
$ConfigFile = "$OpenClawDir\openclaw.json"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

try {
    Write-Log "开始验证配置文件..."

    # Step 1: 文件是否存在
    if (-not (Test-Path $ConfigFile)) {
        Write-Log "[FAIL] 配置文件不存在: $ConfigFile" "FAIL"
        exit 1
    }

    # Step 2: JSON 语法
    $rawContent = Get-Content -Path $ConfigFile -Raw -Encoding UTF8
    try {
        $config = $rawContent | ConvertFrom-Json
    } catch {
        Write-Log "[FAIL] JSON 语法错误: $_" "FAIL"
        exit 1
    }

    # Step 3: 必填顶层字段
    $requiredTopFields = @("agents", "channels", "bindings", "models")
    $hasErrors = $false
    foreach ($field in $requiredTopFields) {
        if ($config.PSObject.Properties.Name -notcontains $field) {
            Write-Log "缺少必填字段: $field" "FAIL"
            $hasErrors = $true
        }
    }
    if ($hasErrors) { exit 1 }

    # Step 4: agents.list（支持对象或数组）
    $agentsList = $config.agents.list
    if ($null -eq $agentsList) {
        Write-Log "[FAIL] agents.list 不能为空" "FAIL"
        exit 1
    }

    $agentIds = @()
    if ($agentsList -is [System.Collections.ArrayList] -or $agentsList.GetType().IsArray) {
        foreach ($agent in $agentsList) {
            if ($agent.PSObject.Properties.Name -contains "id") {
                $agentIds += $agent.id
            }
        }
    } else {
        if ($agentsList.PSObject.Properties.Name -contains "id") {
            $agentIds += $agentsList.id
        }
    }

    if ($agentIds.Count -eq 0) {
        Write-Log "[FAIL] 找不到任何有效的 agent id" "FAIL"
        exit 1
    }

    Write-Log "检测到 Agent IDs: $($agentIds -join ', ')"

    # Step 5: bindings 数量
    if ($config.bindings) {
        $bindingsList = @()
        if ($config.bindings -is [System.Object[]] -or $config.bindings.GetType().IsArray) {
            $bindingsList = $config.bindings
        } else {
            $bindingsList = @($config.bindings)
        }
        Write-Log "Bindings 数量: $($bindingsList.Count)"
    }

    # Step 6: models.providers 不为空
    $providers = $config.models.providers
    if ($null -eq $providers) {
        Write-Log "[FAIL] models.providers 不能为空" "FAIL"
        exit 1
    }

    $providerCount = 0
    try {
        if ($providers.PSObject -and $providers.PSObject.Properties) {
            $providerCount = @($providers.PSObject.Properties).Length
        }
        if ($providerCount -eq 0 -and $null -ne $providers.Count) {
            $providerCount = $providers.Count
        }
        if ($providerCount -eq 0 -and $providers -is [Array]) {
            $providerCount = $providers.Length
        }
    } catch {
        $providerCount = 0
    }

    if ($providerCount -eq 0) {
        Write-Log "[FAIL] models.providers 不能为空" "FAIL"
        exit 1
    }

    Write-Log "Provider count: $providerCount"
    Write-Log "[PASS] 配置文件验证通过" "PASS"
    Write-Log "Agents 数量: $($agentIds.Count)"
    Write-Log "Providers 数量: $providerCount"

    exit 0

} catch {
    Write-Log "[FAIL] 验证过程出错: $_" "FAIL"
    exit 1
}