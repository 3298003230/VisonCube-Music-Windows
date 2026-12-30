#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('music-scope-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temporary)
    $fixture = @{ Current = @(); Scope = @(); Downloads = 0; Calls = 0; Corrupt = $false }
    $bytes = [Text.Encoding]::UTF8.GetBytes("/* Fixture */`nconst fixture=true;`n")
    $checksum = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $expected = @(foreach ($id in 'main', 'other', 'inactive') {
        @{ source_id = $id; name = $id; version = '1'; revision = 1; sha256 = $checksum; max_size = 2097152; schema_version = 1
           order = switch ($id) { main { 1 }; other { 2 }; inactive { 3 } }; enabled = $id -ne 'inactive'
           is_default = $id -eq 'main'; assigned_users = 1; content_url = "https://example.test/content/$id" }
    })
    $config = Get-MusicConfig ''
    $config.Server.ApiBaseUrl = 'https://example.test'
    $config.Sources.ManifestEndpoint = '/api/music-sources'
    $context = @{ Config = $config; Work = $temporary; Id = 'fixture' }
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Expect-Failure([scriptblock]$Action, [string]$Pattern) {
        $caught = $false
        try { & $Action } catch { if ($_.Exception.Message -notmatch $Pattern) { throw }; $caught = $true }
        Check $caught "本应阻止：$Pattern"
    }
    function Invoke-MusicWebRequest($Uri, $Method, $Headers, $OutFile) {
        $fixture.Calls++
        if ($OutFile) {
            Check ($Headers.Authorization -eq 'Bearer fixture-token') '同源内容请求没有携带验收会话'
            [IO.File]::WriteAllBytes($OutFile, $(if ($fixture.Corrupt) { [byte[]]@(0,1) } else { $bytes }))
            $fixture.Downloads++
            return @{ StatusCode = 200 }
        }
        if ($Uri.AbsolutePath -eq '/api/auth/me') { return @{ StatusCode = 200; Content = '{"id":17}' } }
        if ($Uri.AbsolutePath -eq '/api/music-sources') {
            return @{ StatusCode = 200; Content = (ConvertTo-Json -Depth 10 -Compress -InputObject @{ schema_version = 1; sources = @($fixture.Current) }) }
        }
        if ($Uri.AbsolutePath -eq '/api/music-source') {
            return @{ StatusCode = 200; Content = (ConvertTo-Json -Depth 10 -Compress -InputObject $fixture.Current[0]) }
        }
        throw '测试发现意外的接口请求'
    }
    function Invoke-MusicSshJob($Config, $Job) {
        Check ($Job.operation -eq 'verify' -and $Job.verificationUserId -eq 17) 'SSH 验收没有按当前账号取范围'
        @{ sources = @($fixture.Scope) }
    }
    try {
        $fixture.Scope = $fixture.Current = @($expected[0], $expected[1])
        Test-MusicSourceEndpoint $config fixture-token $expected $context
        Check ($fixture.Downloads -eq 2) '默认账号没有核验全部启用源'
        Write-Host '[通过] 新接口按启用列表核验全部可见源，排除停用源'

        $personal = @{}; foreach ($key in $expected[2].Keys) { $personal[$key] = $expected[2][$key] }; $personal.order = 1
        $fixture.Scope = $fixture.Current = @($personal)
        Test-MusicSourceEndpoint $config fixture-token $expected $context
        Check ($fixture.Downloads -eq 3) '独立分配没有按账号排序核验'
        Write-Host '[通过] 保留个人分配范围，个人源在账号清单中的排序为 1'

        $fixture.Scope = @($expected[0], $expected[1]); $fixture.Current = @($expected[0])
        Expect-Failure { Test-MusicSourceEndpoint $config fixture-token $expected $context } '应收到的 2 个源'
        $fixture.Current = $expected
        Expect-Failure { Test-MusicSourceEndpoint $config fixture-token $expected $context } '应收到的 2 个源'
        Write-Host '[通过] 缺少可见源或额外返回停用源时拒绝验收'

        $fixture.Scope = $fixture.Current = @($expected[0], $expected[1]); $fixture.Corrupt = $true
        Expect-Failure { Test-MusicSourceEndpoint $config fixture-token $expected $context } '下载校验失败'
        $fixture.Corrupt = $false
        Write-Host '[通过] 实际下载内容不符时拒绝验收'

        $config.Sources.ManifestEndpoint = '/api/music-source'; $fixture.Current = @($personal)
        Test-MusicSourceEndpoint $config fixture-token $expected $context
        Write-Host '[通过] 配置为旧接口时保留旧账号单源兼容'

        $config.Sources.ManifestEndpoint = 'https://unexpected.test'; $calls = $fixture.Calls
        Expect-Failure { Test-MusicSourceEndpoint $config fixture-token $expected $context } '接口路径'
        Check ($calls -eq $fixture.Calls) '非法验收地址不应发出带会话的请求'
        Write-Host '[通过] 非法接口路径在请求前被阻止'
    } finally {
        foreach ($path in [IO.Directory]::EnumerateFiles($temporary)) { [IO.File]::Delete($path) }
        [IO.Directory]::Delete($temporary)
    }
}
