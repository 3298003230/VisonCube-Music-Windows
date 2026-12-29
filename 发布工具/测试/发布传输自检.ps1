#Requires -Version 7.4
[CmdletBinding()]
param([string]$PythonCommand = 'python')

$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    param($pythonCommand)
    $python = Get-MusicToolPath $pythonCommand 'Python 3'
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('music-transport-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temporary)
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Expect-Failure([scriptblock]$Action, [string]$Pattern) {
        $caught = $false
        try { $null = & $Action } catch {
            $message = Get-MusicErrorMessage $_
            Check ($message -match $Pattern) "错误没有准确分类：$message"
            Check ($message -notmatch 'private-sentinel|secret-sentinel') '错误提示泄漏了命令输出'
            $caught = $true
        }
        Check $caught "本应拒绝：$Pattern"
    }
    $originalNative = ${function:Invoke-MusicNative}
    try {
        $inputJson = ConvertTo-Json -Compress -InputObject @{ text = (('中文`"测试' + "`n") * 10000); path = 'C:\目录 空格\说明.txt' }
        $roundTrip = Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("warning\n"*10000);sys.stdout.write(sys.stdin.read())') '大段任务输入' -InputText $inputJson -Quiet
        Check ($roundTrip -ceq $inputJson) '大段中文输入或标准输出在传输中被修改'
        $quiet = Invoke-MusicNative $python @('-c', 'print("quiet-ok")') '静默进程启动' -Quiet
        Check ($quiet -ceq 'quiet-ok') '不带标准输入的静默 EXE 启动失败'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("Permission denied (publickey). private-sentinel\n");sys.exit(255)') 'SSH 检查' -InputText '' -Quiet } 'SSH 登录被拒绝'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("Connection timed out private-sentinel\n");sys.exit(255)') 'SSH 检查' -Quiet } '网络或代理连接未建立'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("Get https://api.github.com/repos/fixture/windows: EOF\n");sys.exit(1)') 'GitHub 检查' -Quiet } '连接提前结束'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("tls: handshake failure\n");sys.exit(1)') 'GitHub 检查' -Quiet } '网络或代理连接未建立'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import time;time.sleep(10)') 'GitHub 检查' -Quiet -TimeoutSeconds 1 } '查询等待超时'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.exit(7)') '构建故障检查' } '退出码 7'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("HTTP 403: Resource not accessible private-sentinel\n");sys.exit(1)') 'GitHub 检查' -Quiet } '写入权限'
        Expect-Failure { Invoke-MusicNative $python @('-c', 'import sys;sys.stderr.write("refusing workflow without workflow scope private-sentinel\n");sys.exit(1)') 'GitHub 检查' -Quiet } 'workflow 权限'
        Expect-Failure { Invoke-MusicNative (Join-Path $temporary '不存在.exe') @() 'SSH 检查' -InputText '' -Quiet } '无法在本机启动'
        Expect-Failure { throw '输入失败 password=secret-sentinel' } '^操作失败'
        Write-Host '[通过] 大段 UTF-8 输入、独立标准错误管道、静默 EXE 和中文错误分类'

        $catalog = Join-Path $temporary '发布清单.json'
        Write-MusicJson $catalog @{ 'music-windows' = @{ version = '2.13.15'; changelog = '四源更新'; sha256 = ('a' * 64) } }
        $expected = Get-MusicHash $catalog
        $fixture = @{ Mode = 'read'; Calls = 0; ArgumentLength = 0; InputLength = 0 }
        function Invoke-MusicNative($Executable, $Arguments, $Label, $InputText, [switch]$Quiet) {
            $fixture.Calls++
            $fixture.ArgumentLength = ($Arguments -join ' ').Length
            $fixture.InputLength = $InputText.Length
            Check ($fixture.ArgumentLength -lt 2000) '服务器事务脚本仍通过过长命令行传送'
            Check ($fixture.InputLength -gt 32767) '没有覆盖原始的超长任务数据'
            $envelope = ConvertFrom-Json -InputObject $InputText -AsHashtable -Depth 100
            Check ($envelope.job.operation -ceq 'read') '只读传输测试意外请求了服务器写入'
            Check ($envelope.helper -ceq [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../内部/服务器事务.py')))) '传输测试没有使用实际事务脚本'
            switch ($fixture.Mode) {
                'empty' { return '' }
                'malformed' { return 'unexpected response' }
                'incomplete' { return '{"wrong":true}' }
            }
            $remoteCommand = $Arguments[-1]
            Check ($remoteCommand.StartsWith("python3 -B -c '") -and $remoteCommand.EndsWith("'")) '远程入口格式无效'
            $bootstrap = $remoteCommand.Substring(15, $remoteCommand.Length - 16)
            # 只读任务不使用锁；Windows 测试仅补齐 Linux fcntl 模块的导入。
            $prefix = 'import sys,types;sys.stdout.reconfigure(encoding="utf-8");sys.stderr.reconfigure(encoding="utf-8");sys.stderr.write("ssh banner\n");sys.modules["fcntl"]=types.SimpleNamespace(flock=lambda *args:None,LOCK_EX=2);'
            if ($fixture.Mode -eq 'permission') { $prefix += 'import pathlib;pathlib.Path.read_bytes=lambda self:(_ for _ in ()).throw(PermissionError());' }
            if ($fixture.Mode -eq 'missing') { $prefix += 'import pathlib;pathlib.Path.read_bytes=lambda self:(_ for _ in ()).throw(FileNotFoundError());' }
            & $originalNative $python @('-B', '-c', ($prefix + $bootstrap)) $Label -InputText $InputText -Quiet
        }
        $config = Get-MusicConfig ''
        $job = @{ operation = 'read'; kind = 'release'; path = $catalog; entriesKey = ''; clients = @('music-windows') }
        $result = Invoke-MusicSshJob $config $job
        Check ($result.expected -ceq $expected -and $result.records['music-windows'].changelog -ceq '四源更新') '远程短入口没有正确执行实际清单读取'
        Check ((Get-MusicHash $catalog) -ceq $expected) '只读清单检查意外修改了数据'
        foreach ($case in @(
            @('empty', '没有返回清单结果'), @('malformed', '不是有效的清单结果'), @('incomplete', '不完整的清单结果'),
            @('permission', 'SSH 登录用户没有读取或修改'), @('missing', '服务器上找不到清单')
        )) {
            $fixture.Mode = $case[0]
            Expect-Failure { Invoke-MusicSshJob $config $job } $case[1]
        }
        Write-Host "[通过] 实际服务器事务的短入口读取、中文清单、空响应、异常响应和服务器文件权限；命令行 $($fixture.ArgumentLength) 字符，标准输入 $($fixture.InputLength) 字符"
    } finally {
        # 删除范围严格限定为本次在系统临时目录中新建的测试目录。
        $resolved = [IO.Path]::GetFullPath($temporary)
        if ($resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved).StartsWith('music-transport-')) {
            [IO.Directory]::Delete($resolved, $true)
        }
    }
} $PythonCommand
