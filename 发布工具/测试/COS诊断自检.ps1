#Requires -Version 7.4
param([string]$PythonCommand = 'python')
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    param($pythonCommand)
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    $python = Get-MusicToolPath $pythonCommand 'Python 3'
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('music-cos-test-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temporary)
    $context = @{ Work = $temporary }
    $probe = @'
import pathlib,sys
root=pathlib.Path(sys.argv[sys.argv.index('--log-path')+1])
pathlib.Path(sys.argv[1]).write_text(str(root),encoding='utf-8')
(root/'coscli.log').write_text('level=error msg="Head https://example.test: EOF; Head https://example.test: EOF" password=cos-diagnostic-sentinel',encoding='utf-8')
sys.exit(1)
'@
    try {
        $location = Join-Path $temporary 'raw-location.txt'
        $caught = $false
        try { $null = Invoke-MusicCosCommand $context $python @('-c', $probe, $location) '测试 COS 上传' } catch {
            Check ($_.Exception.Message -match '连接提前结束.*脱敏诊断') 'COS 只有日志中的错误未能正确显示为中文原因'
            $caught = $true
        }
        Check $caught 'COS 失败被当成了成功'
        $raw = [IO.File]::ReadAllText($location)
        Check (-not [IO.Directory]::Exists($raw)) 'COS 原始日志没有清理'
        $diagnostics = @(Get-ChildItem -LiteralPath $temporary -Filter 'COS-脱敏诊断-*.json')
        Check ($diagnostics.Count -eq 1) 'COS 没有保留脱敏诊断'
        $recordText = [IO.File]::ReadAllText($diagnostics[0].FullName)
        $record = ConvertFrom-Json -InputObject $recordText -AsHashtable
        Check ($record.category -ceq 'network_eof' -and $recordText -notmatch 'cos-diagnostic-sentinel') 'COS 诊断分类或脱敏失败'
        $success = Invoke-MusicCosCommand $context $python @('-c', 'import sys;assert "--disable-log" not in sys.argv;print("fixture-ok")') '测试 COS 成功返回'
        Check ($success -ceq 'fixture-ok') 'COS 成功返回内容被修改'
        Write-Host '[通过] 实际子进程仅写日志的 COS 失败得到中文 EOF 原因，保留脱敏诊断并清除原始日志；成功返回保持原样'
    } finally {
        $resolved = [IO.Path]::GetFullPath($temporary)
        if ($resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved).StartsWith('music-cos-test-')) { [IO.Directory]::Delete($resolved, $true) }
    }
} $PythonCommand
