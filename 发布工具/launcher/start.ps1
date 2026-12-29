[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$ConfigPath,
    [string]$Platforms,
    [string]$Channels,
    [string]$Version,
    [string]$PackageVersion,
    [string]$VersionCode,
    [string]$NotesFile,
    [string]$ExistingArtifacts,
    [string]$ChangesPath,
    [string]$SourceRoot,
    [string]$OutputDirectory,
    [string]$SigningDirectory,
    [switch]$KeepVersion,
    [switch]$Downgrade,
    [switch]$SkipBuild,
    [switch]$List,
    [switch]$WhatIf,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$action = $env:VISONCUBE_RELEASE_ACTION
$allowed = @{
    Settings = @()
    Version = 'Platforms', 'Version', 'VersionCode', 'NotesFile', 'KeepVersion', 'Downgrade'
    Build = 'Platforms', 'Version', 'VersionCode', 'NotesFile', 'SourceRoot', 'OutputDirectory', 'SigningDirectory'
    Release = 'Platforms', 'Channels', 'Version', 'VersionCode', 'NotesFile', 'ExistingArtifacts'
    Sources = 'ChangesPath', 'List'
    All = 'Platforms', 'Channels', 'Version', 'PackageVersion', 'VersionCode', 'NotesFile', 'ExistingArtifacts', 'OutputDirectory', 'SigningDirectory', 'KeepVersion', 'Downgrade', 'SkipBuild'
}

try {
    if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw '请使用 PowerShell 7.4 或更新版本运行发布工具。' }
    if (-not $action -or -not $allowed.ContainsKey($action)) { throw '请从发布工具目录打开编号为 00 至 05 的 BAT 脚本。' }
    $valid = @('ConfigPath', 'WhatIf', 'Apply') + $allowed[$action]
    $unexpected = @($PSBoundParameters.Keys | Where-Object { $_ -notin $valid })
    if ($unexpected.Count) { throw "当前脚本不支持这些参数 $($unexpected -join '、')。" }
    if ($PSBoundParameters.ContainsKey('VersionCode')) {
        $code = 0
        if (-not [int]::TryParse($VersionCode, [ref]$code) -or $code -lt 1 -or $code -gt 2099999) {
            throw 'Android 基础版本码应在 1 到 2099999 之间。'
        }
        $PSBoundParameters['VersionCode'] = $code
    }
    foreach ($parameterName in 'Platforms', 'Channels') {
        if ($PSBoundParameters.ContainsKey($parameterName)) {
            $PSBoundParameters[$parameterName] = @($PSBoundParameters[$parameterName] -split '[,，]' | ForEach-Object { $_.Trim() })
        }
    }
    $toolRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $toolRoot '内部/MusicRelease.psm1')
    exit (Invoke-MusicTool -Action $action @PSBoundParameters)
} catch {
    $detail = $_.Exception.Message
    $message = if ($_.FullyQualifiedErrorId -ceq $detail -and $detail -match '[\u3400-\u9fff]') { $detail }
        elseif ($_.Exception -is [Management.Automation.ParameterBindingException]) { '参数或选项无效。请核对平台、渠道和当前脚本支持的参数。' }
        else { '发布工具启动失败。请检查 PowerShell 版本和发布工具目录。' }
    Write-Host "[失败] $message" -ForegroundColor Red
    exit 1
} finally {
    if ($env:VISONCUBE_RELEASE_PAUSE) {
        Write-Host ''
        Write-Host '按任意键关闭窗口。'
    }
}
