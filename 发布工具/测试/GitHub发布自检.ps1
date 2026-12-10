#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Expect-Failure([scriptblock]$Action, [string]$Pattern) {
        $caught = $false
        try { $null = & $Action } catch { if ($_.Exception.Message -notmatch $Pattern) { throw }; $caught = $true }
        Check $caught "本应阻止：$Pattern"
    }
    $config = Get-MusicConfig ''
    $fixture = @{ Permission = 'true'; FailPush = $false; FailList = $false; Calls = [Collections.Generic.List[string]]::new(); Cos = 0; Creates = 0; Git = 0 }
    $context = @{ Config = $config; Id = 'fixture'; Work = [IO.Path]::GetTempPath(); Steps = [Collections.Generic.List[object]]::new(); Log = '' }
    $project = @{ Platform = 'Windows'; Root = '/fixture'; Version = '1.2.3' }
    $bundle = @{ platform = 'Windows'; version = '1.2.3'; source = @(@{ path = 'fixture'; sha256 = ('0' * 64) }); assets = @(); primary = 'fixture.exe' }
    $repo = @{ Name = 'fixture/windows'; Tool = 'git.exe'; Args = @('-C', '/fixture'); Checkout = '/fixture' }
    $originalPrepare = ${function:Prepare-MusicGitHubRelease}
    function Get-MusicGitRepo($Config, $Platform) { $repo }
    function Get-MusicToolPath($Command, $Label) { if ($Label -eq 'GitHub CLI') { return 'gh.exe' }; $Command }
    function Assert-MusicGitSnapshot($Project, $Files) { }
    function Publish-MusicCos($Context, $Bundles) { $fixture.Cos++ }
    function Publish-MusicGit($Context, $Repo, $Project, $Files) { $fixture.Git++; 'fixture-commit' }
    function Prepare-MusicGitHubRelease($Context, $Repo, $Bundle, $Commit, $Notes) { @{ Tool = 'gh.exe'; Args = @(); Tag = 'v1.2.3'; Draft = $false } }
    function Invoke-MusicNative($Executable, $Arguments, $Label, [switch]$Quiet) {
        $fixture.Calls.Add($Label)
        if ('--dry-run' -in $Arguments) {
            if ($fixture.FailPush) { throw 'Git 推送认证检查失败' }
            return ''
        }
        if ('.permissions.push' -in $Arguments) { return $fixture.Permission }
        if ($Label -eq '查询 GitHub Release 列表') {
            if ($fixture.FailList) { throw 'GitHub 列表网络连接失败' }
            return 'v1.2.3'
        }
        if ($Label -eq '读取 GitHub Release') { return '{"isDraft":false,"assets":[]}' }
        if ($Label -eq '核对版本标签') { return "fixture-commit`trefs/tags/v1.2.3" }
        if ($Label -eq '创建 GitHub Release 草稿') { $fixture.Creates++; throw '测试意外尝试创建 Release' }
        throw "测试遇到意外命令：$Label"
    }
    $fixture.Permission = 'false'
    Expect-Failure { Publish-MusicVersion $context @($project) @($bundle) @('COS', 'GitHubRelease') @{ Windows = 'fixture' } } '没有.*写入权限'
    Check ($fixture.Cos -eq 0) 'GitHub 写权限不足时仍然上传了 COS'
    $fixture.Permission = 'true'; $fixture.FailPush = $true
    Expect-Failure { Publish-MusicVersion $context @($project) @($bundle) @('COS', 'Git') @{ Windows = 'fixture' } } '推送认证检查失败'
    Check ($fixture.Cos -eq 0 -and $fixture.Git -eq 0) 'Git 认证失败时仍然上传或推送了源码'
    $fixture.FailPush = $false
    Publish-MusicVersion $context @($project) @($bundle) @('COS', 'Git', 'GitHubRelease') @{ Windows = 'fixture' }
    Check ($fixture.Cos -eq 1 -and $fixture.Git -eq 1) '权限通过后没有继续所选渠道'
    $fixture.Calls.Clear()
    Publish-MusicVersion $context @() @($bundle) @('COS') @{ Windows = 'fixture' }
    Check ($fixture.Calls.Count -eq 0 -and $fixture.Cos -eq 2) '只选 COS 时错误地检查或调用了 GitHub'
    Write-Host '[通过] GitHub 实际写入权限、Git 只读推送检查在上传前执行；只选 COS 不依赖 GitHub'

    $fixture.FailList = $true
    Expect-Failure { & $originalPrepare $context $repo $bundle 'fixture-commit' 'fixture' } '列表网络连接失败'
    Check ($fixture.Creates -eq 0) 'GitHub 网络失败被误认为 Release 不存在'
    $fixture.FailList = $false
    $result = & $originalPrepare $context $repo $bundle 'fixture-commit' 'fixture'
    Check ($result.Tag -ceq 'v1.2.3' -and $fixture.Creates -eq 0) '已存在的 Release 被重复创建'
    Write-Host '[通过] GitHub Release 使用稳定的原生调用；网络失败不触发创建草稿'
}

& $module {
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('music-github-read-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temporary)
    $config = Get-MusicConfig ''
    $context = @{ Config = $config; Work = $temporary; Log = ''; Steps = [Collections.Generic.List[object]]::new() }
    $fixture = @{ Failures = 2; Calls = 0; Details = 'Get "https://api.github.com/repos/fixture/windows": EOF'; Delays = [Collections.Generic.List[int]]::new() }
    function Get-MusicToolPath($Command, $Label) { 'gh.exe' }
    function Start-Sleep([int]$Seconds) { $fixture.Delays.Add($Seconds) }
    function Invoke-MusicNative($Executable, $Arguments, $Label, [switch]$Quiet) {
        $fixture.Calls++
        if ($fixture.Calls -le $fixture.Failures) { throw (New-MusicNativeError $Label 1 $fixture.Details) }
        'true'
    }
    $read = @('api', 'repos/fixture/windows', '--jq', '.permissions.push')
    function Expect-ReadFailure([string[]]$Arguments, [string]$Pattern, [int]$Calls) {
        $fixture.Calls = 0; $fixture.Delays.Clear()
        $caught = $false
        try { $null = Invoke-MusicGitHubRead $context $Arguments '测试 GitHub 只读查询' } catch {
            Check ($_.Exception.Message -match $Pattern) "错误原因不正确：$($_.Exception.Message)"
            $caught = $true
        }
        Check $caught "本应拒绝：$Pattern"
        Check ($fixture.Calls -eq $Calls) "查询次数错误：$($fixture.Calls)"
    }
    try {
        $result = Invoke-MusicGitHubRead $context $read '测试 GitHub 只读查询'
        Check ($result -ceq 'true' -and $fixture.Calls -eq 3 -and ($fixture.Delays -join ',') -ceq '1,2') '短暂 EOF 后没有在有界重试内恢复'
        Write-Host '[通过] GitHub 只读查询连续两次 EOF 后恢复，最多三次、间隔 1/2 秒'

        $fixture.Failures = 10
        Expect-ReadFailure $read '连接提前结束.*脱敏诊断' 3
        Check (($fixture.Delays -join ',') -ceq '1,2') '持续网络失败超过了重试上限'
        $fixture.Details = 'HTTP 401: Bad credentials'
        Expect-ReadFailure $read 'GitHub 登录不可用' 1
        Check ($fixture.Delays.Count -eq 0) '登录失败仍进行了重试'
        $fixture.Details = 'HTTP 403: Resource not accessible by integration'
        Expect-ReadFailure $read '写入权限' 1
        Check ($fixture.Delays.Count -eq 0) '权限失败仍进行了重试'
        $fixture.Details = 'tls: failed to verify certificate: x509: certificate signed by unknown authority'
        Expect-ReadFailure $read '证书校验未通过' 1
        Write-Host '[通过] 持续网络错误三次后停止；登录、权限和证书错误立即停止'

        $fixture.Details = 'unrecognized transport failure password=diagnostic-sentinel token="diagnostic-sentinel" Bearer diagnostic-sentinel https://user:diagnostic-sentinel@example.test/path?key=diagnostic-sentinel'
        Expect-ReadFailure $read '未分类错误.*脱敏诊断' 1
        $diagnostics = @(Get-ChildItem -LiteralPath $temporary -Filter 'GitHub-脱敏诊断-*.json')
        Check ($diagnostics.Count -eq 9) '失败尝试没有逐次记录脱敏诊断'
        foreach ($file in $diagnostics) {
            $text = [IO.File]::ReadAllText($file.FullName)
            Check ($text -notmatch 'diagnostic-sentinel') '诊断文件泄漏了凭据或 URL 查询参数'
            $null = ConvertFrom-Json -InputObject $text -AsHashtable
        }
        $safe = ConvertTo-MusicSafeDiagnostic ("-----BEGIN PRIVATE KEY-----`nprivate-material`n-----END PRIVATE KEY-----`n" + ('a' * 50))
        Check ($safe -notmatch 'private-material|a{50}') '诊断文件没有清除私钥或长令牌'
        Write-Host '[通过] 未分类错误保留脱敏诊断；密码、令牌、认证头、含凭据的 URL 和私钥不进入日志'

        foreach ($arguments in @(
            @('release', 'create', 'v1.2.3'), @('release', 'edit', 'v1.2.3'), @('release', 'upload', 'v1.2.3', 'fixture.exe'),
            @('api', 'repos/fixture/windows', '-XPOST'), @('api', 'repos/fixture/windows', '--method=POST'),
            @('api', 'repos/fixture/windows', '-Ffield=value'), @('api', 'repos/fixture/windows', '--input', 'body.json'),
            @('release', 'view', 'v1.2.3', '--web')
        )) { Expect-ReadFailure $arguments '只接受已允许的只读查询' 0 }
        Write-Host '[通过] 发布、上传、编辑和带写入参数的 API 无法进入自动重试入口'
    } finally {
        $resolved = [IO.Path]::GetFullPath($temporary)
        if ($resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved).StartsWith('music-github-read-')) {
            [IO.Directory]::Delete($resolved, $true)
        }
    }
}
