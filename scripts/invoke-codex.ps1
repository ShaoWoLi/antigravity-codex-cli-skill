param(
    [string]$Prompt = "",

    [string]$PromptFile = "",

    [string]$Model = "gpt-6.2-sol",

    [ValidateSet("none", "low", "medium", "high", "xhigh", "max", "ultra")]
    [string]$Effort = "high",

    [string]$WorkDir = (Get-Location).Path,

    [ValidateSet("read-only", "workspace-write", "danger-full-access")]
    [string]$Sandbox = "workspace-write",

    [switch]$DisableWebSearch,

    [int]$HeartbeatSeconds = 300,

    [int]$MaxReplyChars = 4000,

    [switch]$VerboseSteps,

    [switch]$KeepLog
)

$ErrorActionPreference = "Stop"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::InputEncoding = [Console]::OutputEncoding = $utf8NoBom

# Resolve prompt content from -PromptFile or -Prompt
if (-not [string]::IsNullOrWhiteSpace($PromptFile)) {
    if (-not (Test-Path $PromptFile)) {
        throw "PromptFile not found: $PromptFile"
    }
    $effectivePrompt = [System.IO.File]::ReadAllText((Resolve-Path $PromptFile).Path, $utf8NoBom)
} elseif (-not [string]::IsNullOrWhiteSpace($Prompt)) {
    $effectivePrompt = $Prompt
} else {
    throw "Either -Prompt or -PromptFile must be provided."
}

function Write-ProgressLine {
    param([string]$Message)
    $ts = (Get-Date).ToString("HH:mm:ss")
    [Console]::Out.WriteLine("[$ts] $Message")
    [Console]::Out.Flush()
}

function Format-Duration {
    param([int]$TotalSeconds)
    if ($TotalSeconds -lt 60) { return "${TotalSeconds}s" }
    $hours = [int][Math]::Floor($TotalSeconds / 3600)
    $mins = [int][Math]::Floor(($TotalSeconds % 3600) / 60)
    $secs = $TotalSeconds % 60
    if ($hours -gt 0) { return "${hours}h ${mins}m ${secs}s" }
    return "${mins}m ${secs}s"
}

function Format-OneLine {
    param([string]$Text, [int]$MaxLen = 80)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $clean = ($Text -replace '\r?\n', ' ' -replace '\s+', ' ').Trim()
    if ($clean.Length -gt $MaxLen) {
        return $clean.Substring(0, $MaxLen - 3) + "..."
    }
    return $clean
}

function Format-CommandPreview {
    param([string]$Command, [int]$MaxLen = 72)
    if ([string]::IsNullOrWhiteSpace($Command)) { return "" }
    $s = ($Command -replace '\r?\n', ' ' -replace '\s+', ' ').Trim()
    $s = $s -replace '^(?i)"?[^"\s]*?(?:powershell|pwsh)(?:\.exe)?"?\s+(?:-(?:NoProfile|NoLogo|NonInteractive|ExecutionPolicy\s+\S+)\s+)*-(?:Command|c)\s+', ''
    $s = $s -replace '^(?i)"?[^"\s]*?cmd(?:\.exe)?"?\s+(?:/[ds]\s+)*/c\s+', ''
    $s = $s -replace '^(?i)"?[^"\s]*?(?:bash|sh)(?:\.exe)?"?\s+-[a-z]*c\s+', ''
    $s = $s.Trim()
    if (($s.StartsWith('"') -and $s.EndsWith('"')) -or ($s.StartsWith("'") -and $s.EndsWith("'"))) {
        if ($s.Length -ge 2) {
            $s = $s.Substring(1, $s.Length - 2).Trim()
        }
    }
    return Format-OneLine -Text $s -MaxLen $MaxLen
}

function Format-ErrorLine {
    param([string]$Message)
    $oneLine = ($Message -replace '\r?\n', ' ' -replace '\s+', ' ').Trim()
    if ($oneLine -match '^Reconnecting\.\.\.\s*(\d+/\d+)\s*\((.+)\)?$') {
        $step = $matches[1]
        $reason = Format-OneLine -Text ($matches[2].TrimEnd(')')) -MaxLen 55
        return "✖ 重连 $step ($reason)"
    }
    return "✖ 错误: $(Format-OneLine -Text $oneLine -MaxLen 100)"
}

function Quote-WinArg {
    param([string]$Arg)
    if ($Arg.Length -eq 0) { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $backslashes = 0
    foreach ($ch in $Arg.ToCharArray()) {
        if ($ch -eq '\') {
            $backslashes++
        } elseif ($ch -eq '"') {
            [void]$sb.Append('\', $backslashes * 2 + 1)
            [void]$sb.Append('"')
            $backslashes = 0
        } else {
            if ($backslashes -gt 0) {
                [void]$sb.Append('\', $backslashes)
                $backslashes = 0
            }
            [void]$sb.Append($ch)
        }
    }
    if ($backslashes -gt 0) {
        [void]$sb.Append('\', $backslashes * 2)
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# Resolve Codex CLI binary
$codex = Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin\codex.exe"
if (-not (Test-Path $codex)) {
    $cmdInfo = Get-Command codex -ErrorAction SilentlyContinue
    if ($cmdInfo -and $cmdInfo.Source) {
        $codex = $cmdInfo.Source
    } else {
        $codexRoot = Join-Path $env:LOCALAPPDATA "OpenAI\Codex\bin"
        $fallback = Get-ChildItem $codexRoot -Recurse -Filter "codex.exe" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($fallback) {
            $codex = $fallback.FullName
        } else {
            throw "codex.exe not found on this machine. Please install OpenAI Codex CLI or add it to PATH."
        }
    }
}

# Normalize display model names (e.g. "GPT-6.2-Sol" -> "gpt-6.2-sol")
$normalizedModel = ($Model.Trim().ToLowerInvariant() -replace '\s+', '-')

if (-not (Test-Path $WorkDir)) {
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
}
$resolvedWorkDir = (Resolve-Path $WorkDir).Path

$runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
$tempDir = Join-Path $env:TEMP "agy-codex"
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
$replyFile = Join-Path $tempDir "reply-$runId.txt"
$logFile   = Join-Path $tempDir "run-$runId.log"

$cliArgs = @(
    "exec",
    "-m", $normalizedModel,
    "-c", "model_reasoning_effort=$Effort",
    "-c", "approval_policy=never",
    "-c", "notify=[]",
    "-c", "mcp_servers.node_repl.enabled=false",
    "-c", 'plugins."unified-computer-use@openai-bundled".enabled=false',
    "-c", 'plugins."computer-use@openai-bundled".enabled=false',
    "-c", 'plugins."browser@openai-bundled".enabled=false',
    "--skip-git-repo-check",
    "--ephemeral",
    "--json",
    "-s", $Sandbox,
    "-C", $resolvedWorkDir,
    "-o", $replyFile,
    "-"
)

if ($DisableWebSearch) {
    $cliArgs = @("exec", "-c", "web_search=disabled") + $cliArgs[1..($cliArgs.Length - 1)]
}

$argLine = ($cliArgs | ForEach-Object { Quote-WinArg $_ }) -join ' '

$startTime = Get-Date
$lastOutputTime = $startTime
$usageSummary = ""

Write-ProgressLine "▶ 启动 Codex ($normalizedModel / $Effort) | 日志: $logFile"

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $codex
$psi.Arguments = $argLine
$psi.WorkingDirectory = $resolvedWorkDir
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = $utf8NoBom
$psi.StandardErrorEncoding = $utf8NoBom

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
[void]$proc.Start()

# Write UTF-8 prompt and immediately close stdin so codex exec does not wait
$stdinWriter = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8NoBom)
$stdinWriter.Write($effectivePrompt)
$stdinWriter.Flush()
$stdinWriter.Close()

$logWriter = New-Object System.IO.StreamWriter($logFile, $false, $utf8NoBom)
$logWriter.AutoFlush = $true

$stderrTask = $proc.StandardError.ReadToEndAsync()
$stdoutTask = $proc.StandardOutput.ReadLineAsync()

try {
    while ($true) {
        if ($stdoutTask.Wait(1000)) {
            $line = $stdoutTask.Result
            if ($null -eq $line) { break }

            $logWriter.WriteLine($line)

            if ($line.StartsWith("{")) {
                try {
                    $evt = $line | ConvertFrom-Json
                    $evtType = $evt.type

                    if ($evtType -eq "item.started" -and $evt.item) {
                        $item = $evt.item
                        if ($VerboseSteps) {
                            switch ($item.type) {
                                "command_execution" {
                                    $cmd = Format-CommandPreview -Command $item.command -MaxLen 72
                                    Write-ProgressLine "⚙ 执行命令: $cmd"
                                    $lastOutputTime = Get-Date
                                }
                                "mcp_tool_call" {
                                    $toolName = if ($item.server -and $item.tool) { "$($item.server)/$($item.tool)" } else { "$($item.tool)" }
                                    Write-ProgressLine "🔌 调用工具: $toolName"
                                    $lastOutputTime = Get-Date
                                }
                                "web_search" {
                                    $q = Format-OneLine -Text $item.query -MaxLen 60
                                    Write-ProgressLine "🔍 联网搜索: $q"
                                    $lastOutputTime = Get-Date
                                }
                            }
                        }
                    } elseif ($evtType -eq "item.completed" -and $evt.item) {
                        $item = $evt.item
                        switch ($item.type) {
                            "file_change" {
                                if ($VerboseSteps -and $item.changes) {
                                    $summary = ($item.changes | ForEach-Object {
                                        $leaf = Split-Path -Path $_.path -Leaf
                                        if ($_.kind) { "$leaf ($($_.kind))" } else { $leaf }
                                    }) -join ", "
                                    Write-ProgressLine "✎ 修改文件: $(Format-OneLine -Text $summary -MaxLen 80)"
                                    $lastOutputTime = Get-Date
                                }
                            }
                            "command_execution" {
                                if ($VerboseSteps -and $null -ne $item.exit_code -and $item.exit_code -ne 0) {
                                    Write-ProgressLine "⚠ 命令退出码: $($item.exit_code)"
                                    $lastOutputTime = Get-Date
                                }
                            }
                            "agent_message" {
                                if ($item.phase -eq "commentary" -and $item.text) {
                                    $msg = ($item.text -replace '\r?\n', ' ' -replace '\s+', ' ').Trim()
                                    Write-ProgressLine "💬 $msg"
                                    $lastOutputTime = Get-Date
                                }
                            }
                        }
                    } elseif ($evtType -eq "turn.completed") {
                        if ($evt.usage) {
                            $inTok = $evt.usage.input_tokens
                            $outTok = $evt.usage.output_tokens
                            $usageSummary = " | tokens: in=$inTok, out=$outTok"
                        }
                    } elseif ($evtType -eq "turn.failed" -or $evtType -eq "error") {
                        $errMsg = if ($evt.error -and $evt.error.message) { $evt.error.message } elseif ($evt.message) { $evt.message } else { "未知错误" }
                        Write-ProgressLine (Format-ErrorLine -Message $errMsg)
                        $lastOutputTime = Get-Date
                    }
                } catch {
                    # Ignore malformed JSON lines; raw line is already saved to $logFile
                }
            }

            $stdoutTask = $proc.StandardOutput.ReadLineAsync()
        } else {
            if ($HeartbeatSeconds -gt 0 -and ((Get-Date) - $lastOutputTime).TotalSeconds -ge $HeartbeatSeconds) {
                $elapsedStr = Format-Duration ([int]((Get-Date) - $startTime).TotalSeconds)
                Write-ProgressLine "… 运行中 (总耗时 $elapsedStr)"
                $lastOutputTime = Get-Date
            }
        }
    }

    $proc.WaitForExit()
    $exitCode = $proc.ExitCode
    $stderrText = $stderrTask.Result
    if (-not [string]::IsNullOrWhiteSpace($stderrText)) {
        $logWriter.WriteLine("--- STDERR ---")
        $logWriter.WriteLine($stderrText)
    }
} finally {
    $logWriter.Close()
    $proc.Dispose()
}

$totalStr = Format-Duration ([int]((Get-Date) - $startTime).TotalSeconds)

if ($exitCode -ne 0) {
    Write-ProgressLine "✖ 失败 (退出码 $exitCode, 耗时 $totalStr) | 日志已保留: $logFile"
    if (-not [string]::IsNullOrWhiteSpace($stderrText)) {
        $tailErr = ($stderrText -split '\r?\n' | Select-Object -Last 20) -join "`n"
        Write-Error $tailErr
    }
    exit $exitCode
}

Write-ProgressLine "✔ 完成 (耗时 $totalStr$usageSummary)"

if (Test-Path $replyFile) {
    $reply = [System.IO.File]::ReadAllText($replyFile, $utf8NoBom).Trim()
    if (-not $KeepLog) {
        Remove-Item $logFile -Force -ErrorAction SilentlyContinue
    }
    [Console]::Out.WriteLine("---")
    if ($MaxReplyChars -gt 0 -and $reply.Length -gt $MaxReplyChars) {
        [Console]::Out.WriteLine($reply.Substring(0, $MaxReplyChars))
        [Console]::Out.WriteLine("`n...[回复超过 $MaxReplyChars 字符已截断，完整内容已保留: $replyFile]")
    } else {
        Remove-Item $replyFile -Force -ErrorAction SilentlyContinue
        [Console]::Out.WriteLine($reply)
    }
    [Console]::Out.Flush()
} else {
    Write-Output "(Codex completed with exit code 0, but no final message was written. Log: $logFile)"
}
