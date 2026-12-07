# register_to_dsh.ps1
# 把 Origin 画图插件注册到 DSH（v2.7.4 profile 无关版）：
#   1) MCP 插件条目写入 profile patch（幂等，自动备份）
#   2) origin-plotting skill 安装到 DSH skill 根目录（幂等）
# 用法:  pwsh -File register_to_dsh.ps1                       # 自动探测当前 profile
#        pwsh -File register_to_dsh.ps1 -Profile desktop      # 指定 profile
#        pwsh -File register_to_dsh.ps1 -VenvPython C:\py312\python.exe
# 卸载:  运行 unregister_from_dsh.ps1，或手动删除 cordis.patch.yml 中
#         "# --- dsh-origin-plugin" 到 "# --- end dsh-origin-plugin" 段。
# 注意:  必须用 UTF-8 无 BOM 写回（本脚本用 .NET WriteAllText）。
#
# v2.7.4：profile 名不再写死为 web。
#   探测顺序：-Profile 参数 → $env:DSH_PROFILE → 若 %USERPROFILE%\.dsh\profiles
#   下只有一个目录就用它 → 回退 web。
#   server / skill 路径也改为相对该 profile 目录解析，因此 desktop、web 或任何
#   自定义 profile 名都能装。
# v2.0.2：写 config-only 覆盖而非完整 insert —— bundle 安装时 DSH 已自动注册
#   mcp-origin。这里只用同一 id 把 command/args 覆盖成你本机独立 venv 的绝对路径
#   （层级叠加，不会重复）。旧版完整 insert 与 bundle 层撞成两条 mcp-origin 会触发
#   DSH 启动失败：duplicate loader entry id: mcp-origin。
# v2.0.4：args 加 -u + env 加 PYTHONUNBUFFERED=1（配合同步传输，双重 flush 保险）。

[CmdletBinding()]
param(
    [string] $Profile,
    [string] $VenvPython,
    [string] $DshHome
)

$ErrorActionPreference = "Stop"

# ---------- 0) 解析 DSH home / profile / 依赖路径 ----------
if (-not $DshHome) {
    $DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE ".dsh" }
}
if (-not (Test-Path $DshHome)) { throw "未找到 DSH home: $DshHome（本机是否装过 DeepSeek Harness？）" }

$profilesRoot = Join-Path $DshHome "profiles"
if (-not $Profile) {
    if ($env:DSH_PROFILE) {
        $Profile = $env:DSH_PROFILE
    } elseif (Test-Path $profilesRoot) {
        $dirs = @(Get-ChildItem $profilesRoot -Directory -ErrorAction SilentlyContinue)
        if ($dirs.Count -eq 1) {
            $Profile = $dirs[0].Name
            Write-Host "[0/2] 未指定 profile，自动探测到唯一 profile: $Profile"
        } else {
            $Profile = "web"
            Write-Host "[0/2] 无法唯一确定 profile，回退默认值: web（可用 -Profile 指定）"
        }
    } else {
        $Profile = "web"
    }
}

$profileDir    = Join-Path $profilesRoot $Profile
$profilePatch  = Join-Path $profileDir "cordis.patch.yml"
$skillFile     = Join-Path $profileDir "node_modules\dsh-origin-plugin\skills\origin-plotting\SKILL.md"
$serverScript  = Join-Path $profileDir "node_modules\dsh-origin-plugin\origin_mcp_server.py"

if (-not $VenvPython) {
    $candidate = Join-Path $env:USERPROFILE "dsh_origin_plugin\.venv\Scripts\python.exe"
    $VenvPython = if (Test-Path $candidate) { $candidate } else { "python" }
}

Write-Host "[0/2] DSH home     : $DshHome"
Write-Host "[0/2] profile      : $Profile"
Write-Host "[0/2] profile patch: $profilePatch"
Write-Host "[0/2] python       : $VenvPython"

if (-not (Get-Command $VenvPython -ErrorAction SilentlyContinue) -and -not (Test-Path $VenvPython)) {
    Write-Warning "未找到 python 可执行文件 '$VenvPython' —— 请先创建 venv 并安装依赖（见 README）"
}
if (-not (Test-Path $serverScript)) {
    throw "未找到 $serverScript —— 请先在 DSH 插件市场（或 dsh plugin add）安装 dsh-origin-plugin 到 profile '$Profile'"
}
if (-not (Test-Path $profilePatch)) {
    throw "未找到 profile patch: $profilePatch —— 该 profile 是否已初始化？"
}

# ---------- 1) MCP 插件条目（幂等；config-only 覆盖，避免 duplicate id） ----------
$content = [System.IO.File]::ReadAllText($profilePatch, [System.Text.Encoding]::UTF8)
if ($content -match "dsh-origin-plugin") {
    Write-Host "[1/2] patch 已包含 dsh-origin-plugin 覆盖段，跳过写入（如需改 python 路径请先跑 unregister_from_dsh.ps1）。"
} else {
    $bak = "$profilePatch.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
    Copy-Item $profilePatch $bak
    Write-Host "[1/2] 已备份原配置 -> $bak"

    $pyPath     = $VenvPython -replace "\\", "/"
    $serverPath = $serverScript -replace "\\", "/"

    $block = @"

# --- dsh-origin-plugin (Origin 画图 MCP 服务器；config-only 覆盖 bundle 默认条目) ---
# 由 register_to_dsh.ps1 写入；卸载时删除本段即可。
# 注意：这是 config-only 覆盖（不带 name、不带 insert），与 bundle 层的 mcp-origin
# 合并；覆盖会整体替换 config，因此必须带上 serverName/transport 等完整字段。
# 请勿改写成完整 insert（会导致 duplicate loader entry id: mcp-origin 启动失败）。
- id: mcp-origin
  config:
    serverName: origin
    transport: stdio
    command: '$pyPath'
    args: ['-u', '-X', 'utf8', '$serverPath']
    cwd: '$(($profileDir) -replace "\\", "/")/node_modules/dsh-origin-plugin'
    env:
      PYTHONIOENCODING: utf-8
      PYTHONUNBUFFERED: '1'
    failOnStartupError: false
    toolCallTimeoutMs: 120000
# --- end dsh-origin-plugin ---
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($profilePatch, $content + "`r`n" + $block, $utf8NoBom)
    Write-Host "[1/2] 已写入 mcp-origin 的 config-only 覆盖 -> $profilePatch"
}

# ---------- 2) origin-plotting skill（幂等，装到 DSH skill 根目录） ----------
if (-not (Test-Path $skillFile)) {
    Write-Warning "未找到 skill 文件: $skillFile（bundle 是否完整安装？跳过 skill 安装）"
} else {
    $skillRoot = Join-Path $DshHome "skills"
    $dst = Join-Path $skillRoot "origin-plotting\SKILL.md"
    New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
    Copy-Item $skillFile $dst -Force
    Write-Host "[2/2] skill 已安装 -> $dst"
}

Write-Host ""
Write-Host "完成。下一步：重启 Harness（菜单 Harness -> Restart Harness 或 Ctrl+Shift+R）。"
Write-Host "验证：新建对话说 用 Origin 画 y=x^2 折线图并导出 PNG，模型加载 origin-plotting skill 后即可直接画图。"
