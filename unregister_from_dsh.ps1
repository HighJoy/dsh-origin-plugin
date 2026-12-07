# unregister_from_dsh.ps1
# 从 DSH profile 移除 Origin 画图 MCP 插件（自动备份）。
# 用法:  pwsh -File unregister_from_dsh.ps1                  # 自动探测当前 profile
#        pwsh -File unregister_from_dsh.ps1 -Profile desktop
#
# v2.7.4：profile 名不再写死为 web，路径也改回真实布局
#   <DSH_HOME>/profiles/<profile>/cordis.patch.yml
# （旧版用 %APPDATA%\dsh-desktop\harness\profiles\web\...，与实际安装位置不符）。

[CmdletBinding()]
param(
    [string] $Profile,
    [string] $DshHome
)

$ErrorActionPreference = "Stop"

if (-not $DshHome) {
    $DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE ".dsh" }
}

$profilesRoot = Join-Path $DshHome "profiles"
if (-not $Profile) {
    if ($env:DSH_PROFILE) {
        $Profile = $env:DSH_PROFILE
    } elseif (Test-Path $profilesRoot) {
        $dirs = @(Get-ChildItem $profilesRoot -Directory -ErrorAction SilentlyContinue)
        $Profile = if ($dirs.Count -eq 1) { $dirs[0].Name } else { "web" }
    } else {
        $Profile = "web"
    }
}

$profilePatch = Join-Path $profilesRoot (Join-Path $Profile "cordis.patch.yml")
if (-not (Test-Path $profilePatch)) { throw "未找到 $profilePatch" }

$content = [System.IO.File]::ReadAllText($profilePatch, [System.Text.Encoding]::UTF8)
if ($content -notmatch "dsh-origin-plugin") {
    Write-Host "未发现 dsh-origin-plugin 段，无需卸载。"
    exit 0
}

$bak = "$profilePatch.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
Copy-Item $profilePatch $bak
Write-Host "已备份 -> $bak"

$pattern = "(?s)\r?\n# --- dsh-origin-plugin.*?# --- end dsh-origin-plugin ---\r?\n?"
$new = [System.Text.RegularExpressions.Regex]::Replace($content, $pattern, "`r`n")
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($profilePatch, $new, $utf8NoBom)
Write-Host "已移除 dsh-origin-plugin 段（profile: $Profile）。重启 Harness 生效。"
