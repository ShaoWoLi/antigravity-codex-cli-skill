---
name: codex-cli
description: >-
  Invoke the local OpenAI Codex CLI (`codex.exe`) silently and token-efficiently
  to execute coding, reasoning, or Q&A tasks with specified models (such as
  gpt-6.2-sol, gpt-6.1-sol, gpt-6.2-astra) and reasoning effort levels. Use this
  skill whenever the user asks to run, delegate to, or collaborate with Codex or
  Codex CLI on this computer.
---

# Local Codex CLI Token-Efficient Invocation

Follow these rules to delegate work to the local Codex CLI in **one turn** with minimal context token usage:

## 1. Zero-Probing Execution

Do **not** search for `codex.exe`, run `codex --help`, or read `models_cache.json` unless a model slug fails. Run the helper script directly:

- Helper script: [invoke-codex.ps1](./scripts/invoke-codex.ps1)
- Binary auto-detection: `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe`, `PATH` (`codex`), or `%LOCALAPPDATA%\OpenAI\Codex\bin\*\codex.exe`.
- Model slug convention: lowercase hyphenated (e.g., `GPT-6.2-Sol` -> `gpt-6.2-sol`, `GPT-6.1-Sol` -> `gpt-6.1-sol`, `GPT-6.2-Astra` -> `gpt-6.2-astra`). The helper normalizes spaces and casing automatically.
- Reasoning efforts (`-Effort`): `low`, `medium`, `high`, `xhigh`, `max`, `ultra` (or `none` for non-reasoning models).

## 2. Standard Command Patterns (PowerShell 5.1)

Short single-line prompt:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\skills\codex-cli\scripts\invoke-codex.ps1" `
  -Model "gpt-6.2-sol" `
  -Effort "high" `
  -Sandbox "workspace-write" `
  -WorkDir "<target_directory>" `
  -Prompt "<task_instructions>"
```

Long / multi-line prompt (preferred whenever the prompt contains code snippets, quotes, or backticks — avoids PowerShell escaping errors):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\skills\codex-cli\scripts\invoke-codex.ps1" `
  -Model "gpt-6.2-sol" `
  -Effort "high" `
  -Sandbox "workspace-write" `
  -WorkDir "<target_directory>" `
  -PromptFile "<path_to_utf8_prompt_file>"
```

- For pure Q&A or read-only tasks without web access, pass `-Sandbox "read-only" -DisableWebSearch`.
- **Tiered `NotificationTimeoutSeconds` on `run_command`** (prevents wasteful periodic wake-ups):
  - Quick Q&A / small edits: `180`
  - Medium coding / unit tests: `600`
  - Heavy simulations / FPGA synthesis / long builds: `1800`–`3600` (or omit to wait purely for completion)

## 3. Context & Token Saving Rules

1. **Milestone commentary output**: `invoke-codex.ps1` uses `codex exec --json` in **milestone mode** by default: it prints only Codex's high-signal phase commentary (`💬`), compact reconnect/error alerts (`✖`), and sparse heartbeats (`-HeartbeatSeconds`, default `300`s; pass `-VerboseSteps` only if per-command traces are needed). Full raw JSONL/diffs are redirected to `%TEMP%\agy-codex\` (auto-deleted on success unless `-KeepLog` is passed; kept on failure).
2. **Enforce concise final replies from Codex**: Unless the user needs full prose output, append a short instruction to Codex's prompt asking for a structured final reply under ~15 lines (changed files, key test/simulation metrics, error summary; no large code blocks). `invoke-codex.ps1` also caps stdout replies at `-MaxReplyChars` (default `4000` chars), preserving any overflow to disk.
3. **Lightweight verification**: After Codex writes or edits large files, verify via lightweight checks (file existence/size, test suites, build/lint commands, or syntax checks) instead of reading the entire generated source file into the conversation context, unless the user asks to review the code or a check fails.
