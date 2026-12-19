# Antigravity Codex CLI Skill (`codex-cli`)

Token-efficient Google Antigravity global skill for invoking local OpenAI Codex CLI (`codex.exe`) on Windows with live streaming progress and periodic heartbeats.

用于在 Windows 上通过 Google Antigravity 高效、省 Token 地调度本机 OpenAI Codex CLI 的全局技能（Skill）。

## 核心特性 / Features

- **0 探测直达（Zero-Probing）**：自动定位本机 `codex.exe`（依次检查 `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe`、`PATH` 与 `%LOCALAPPDATA%\OpenAI\Codex\bin`），免去反复查找路径与参数。
- **极致省 Token（Context-Safe）**：基于 `codex exec --json` 异步逐行解析事件，终端只输出单行精简进度与最终摘要，彻底阻断几百行代码 `diff` 灌入 Antigravity 上下文。
- **极简阶段汇报（Milestone Mode）**：默认不刷屏命令明细和计数行，只完整输出 Codex 的高信息密度阶段说明（`💬`）与紧凑网络重连/异常提示（`✖`）；长任务无新进展时默认每 300 秒输出一次极简心跳（需要逐条命令细节时可加 `-VerboseSteps`）。
- **防爆上下文保护**：支持 `-PromptFile` 直接传入长提示词避免转义返工；内置 `-MaxReplyChars`（默认 `4000` 字符）防止 Codex 最终回复过长撑爆上下文（超出时自动截断并保留全文到临时文件）；`SKILL.md` 内置长任务超时分档策略，避免频繁空等唤醒。
- **无头防挂起**：自动以 UTF-8 管道闭合 `stdin`，并禁用仅限桌面端使用的 `node_repl` / `computer-use` / `browser` 管道服务，避免后台子进程挂起或无效重试。
- **干净的日志管理**：完整原始 JSONL 日志保存在系统临时目录 `%TEMP%\agy-codex\`，不污染项目文件夹；运行成功自动清理，失败自动保留便于排错（支持 `-KeepLog` 手动保留）。

## 安装方法 / Installation (Windows)

将本仓库中的 `SKILL.md` 和 `scripts/` 复制到 Antigravity 的全局技能目录：

```text
%USERPROFILE%\.gemini\config\skills\codex-cli\
├── SKILL.md
└── scripts\
    └── invoke-codex.ps1
```

放置完成后，所有新开的项目和新开的 Antigravity 对话都会自动识别该技能（渐进式加载：平时仅占 1~2 行描述，仅在提到 Codex 时激活完整指南）。

## 使用方式 / Usage

在 Antigravity 对话中直接用自然语言委派任务即可，例如：

> 用 Codex 的 `gpt-6.2-sol` high 在当前目录完成：`<你的任务>`

如需手动在 PowerShell 中调用封装脚本：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\skills\codex-cli\scripts\invoke-codex.ps1" `
  -Model "gpt-6.2-sol" `
  -Effort "high" `
  -Sandbox "workspace-write" `
  -WorkDir "C:\path\to\project" `
  -Prompt "你的具体任务说明"
```

### 参数说明 / Parameters

| 参数 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `-Prompt` | *(二选一)* | 交给 Codex 的任务提示词文本 |
| `-PromptFile` | *(二选一)* | UTF-8 提示词文件路径（长任务/含代码块与引号时推荐，防转义出错） |
| `-Model` | `gpt-6.2-sol` | 模型 ID（自动将大小写与空格规范化，如 `GPT-6.2-Sol` → `gpt-6.2-sol`） |
| `-Effort` | `high` | 推理强度：`none` / `low` / `medium` / `high` / `xhigh` / `max` / `ultra` |
| `-WorkDir` | 当前目录 | Codex 工作目录 |
| `-Sandbox` | `workspace-write` | 沙箱模式：`read-only` / `workspace-write` / `danger-full-access` |
| `-DisableWebSearch` | 关闭 | 禁用 Codex 联网搜索 |
| `-HeartbeatSeconds` | `300` | 无新阶段汇报时的心跳间隔（秒，设 `0` 可关闭） |
| `-MaxReplyChars` | `4000` | 最终回复最大输出字符数（超出自动截断并保留完整回复文件，设 `0` 不限制） |
| `-VerboseSteps` | 关闭 | 开启后切换为逐条命令/文件明细模式（自动剥离 PowerShell 外壳前缀） |
| `-KeepLog` | 关闭 | 成功后依然保留 `%TEMP%\agy-codex\` 下的完整原始日志 |

## License

[MIT](./LICENSE)
