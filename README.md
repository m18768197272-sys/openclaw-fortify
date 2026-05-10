# OpenClaw Fortify

OpenClaw Gateway 稳定性加固框架 for Windows。

## 功能列表

| 模块 | 脚本 | 说明 |
|------|------|------|
| **进程守护** | `gateway-watchdog.ps1` | 检测 Gateway 存活，崩溃后自动重启，断路器保护 |
| **配置安全** | `config-backup.ps1` | 自动备份配置，保留最近 20 份 |
| | `config-validate.ps1` | JSON 语法 + 必填字段校验 |
| | `config-apply.ps1` | 安全写入：备份→验证→写入→检查→失败回滚 |
| **内存监控** | `mem-watchdog.ps1` | 1.5GB 警告 / 2.5GB 压缩 / 3.5GB 重启 |
| **升级回滚** | `safe-upgrade.ps1` | 备份→停Gateway→npm升级→验证→失败自动回滚 |
| | `rollback.ps1` | 指定版本或自动回滚到最新备份 |
| **日志管理** | `log-cleanup.ps1` | 清理 30 天前 session 日志、7 天前备份，支持 gzip |
| **健康检查** | `healthcheck.ps1` | 进程 / 端口 / Ollama / 磁盘 / 日志错误 / 配置 / 模型 |
| **一键部署** | `fortify-deploy.ps1` | 环境检查 → 建目录 → 注册计划任务 → 验证 |
| | `fortify-uninstall.ps1` | 移除计划任务和脚本，保留备份 |

## 一键部署

PowerShell 中运行（无需克隆）：

```powershell
iwr https://raw.githubusercontent.com/m18768197272-sys/openclaw-fortify/main/scripts/fortify-deploy.ps1 -OutFile "$env:TEMP\fortify-deploy.ps1"; & "$env:TEMP\fortify-deploy.ps1"
```

或手动部署：

```powershell
# 1. 克隆仓库
git clone https://github.com/m18768197272-sys/openclaw-fortify.git "$env:USERPROFILE\.openclaw\workspace\scripts"
cd "$env:USERPROFILE\.openclaw\workspace\scripts"

# 2. 一键部署
.\fortify-deploy.ps1
```

## 手动运行

```powershell
# 健康检查
.\healthcheck.ps1

# 手动备份配置
.\config-backup.ps1

# 验证配置
.\config-validate.ps1

# 内存监控
.\mem-watchdog.ps1

# 安全升级
.\safe-upgrade.ps1

# 回滚（自动选最新备份）
.\rollback.ps1

# 日志清理
.\log-cleanup.ps1

# 重置断路器
.\circuit-breaker-reset.ps1

# 卸载
.\fortify-uninstall.ps1
```

## 计划任务

部署后自动注册 Windows 计划任务 `OpenClaw-Gateway-Watchdog`：

- **触发器 1**：系统启动时运行
- **触发器 2**：每 2 分钟检查一次

## 目录结构

```
~/.openclaw/
├── openclaw.json              # 配置文件
├── workspace/
│   ├── scripts/              # 加固脚本
│   │   ├── gateway-watchdog.ps1
│   │   ├── mem-watchdog.ps1
│   │   ├── config-*.ps1
│   │   ├── healthcheck.ps1
│   │   ├── safe-upgrade.ps1
│   │   ├── rollback.ps1
│   │   ├── log-cleanup.ps1
│   │   ├── circuit-breaker-reset.ps1
│   │   ├── fortify-deploy.ps1
│   │   └── fortify-uninstall.ps1
│   └── backups/
│       ├── config/           # 配置文件备份（保留20份）
│       └── fullbackup/       # 完整备份（升级前）
└── logs/
    ├── watchdog.log           # 看门狗日志
    ├── memory.log             # 内存日志
    └── healthcheck.log        # 健康检查日志
```

## 环境要求

- Windows 10/11
- PowerShell 5.1+
- Node.js 18+
- OpenClaw 已安装（openclaw 或 qclaw 命令可用）

## 许可

MIT