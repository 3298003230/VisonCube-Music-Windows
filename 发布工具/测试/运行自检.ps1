#Requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [string]$WindowsArtifacts,
    [string]$AndroidArtifacts,
    [string]$AndroidFixtureFiles,
    [string]$PythonCommand = 'python',
    [string]$SelfTestWorkRoot
)

$ErrorActionPreference = 'Stop'
$toolRoot = Split-Path -Parent $PSScriptRoot
$module = Import-Module (Join-Path $toolRoot '内部/MusicRelease.psm1') -Force -PassThru
$testRun = @{ Name = 'selftest-' + [guid]::NewGuid().ToString('N') }
& $module {
    param($configPath, $windowsArtifacts, $androidArtifacts, $androidFixtureFiles, $selfTestWorkRoot, $testRun)
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Expect-Failure([scriptblock]$Action, [string]$Pattern) {
        $caught = $false
        try { $null = & $Action } catch {
            if ($_.Exception.Message -notmatch $Pattern) { throw }
            $caught = $true
        }
        Check $caught "本应拒绝 $Pattern"
    }

    $config = Get-MusicConfig $configPath
    $selfTestRoot = if ($selfTestWorkRoot) { $selfTestWorkRoot } else { $config.WorkRoot }
    $testRun.Parent = [IO.Path]::GetFullPath($selfTestRoot, $PWD.ProviderPath)
    $scratch = Join-Path $testRun.Parent $testRun.Name
    $testRun.Path = (New-Item -ItemType Directory -Path $scratch -ErrorAction Stop).FullName
    $context = @{ Config = $config; Work = $scratch; Log = ''; Id = 'fixture'; Steps = [Collections.Generic.List[object]]::new() }
    $projects = @(Get-MusicVersionPlan $config @('Windows', 'Android') '' 'Upgrade')
    Check ($projects[0].Target -eq $projects[1].Target) 'Windows 和 Android 的自动版本号不同'
    Check ($projects[1].TargetCode -eq ($projects[1].VersionCode + 1)) 'Android 基础版本码未递增'
    $same = @(Get-MusicVersionPlan $config @('Android') '' 'Keep')
    Check ($same[0].VersionCode -eq $same[0].TargetCode) '沿用当前版本时修改了 Android 版本码'
    $lower = @(Get-MusicVersionPlan $config @('Android') '1.0.1' 'Downgrade')
    Check ($lower[0].Target -eq '1.0.1' -and $lower[0].VersionCode -eq $lower[0].TargetCode) '降版未保留默认的 Android 版本码'
    $package = @(Get-MusicVersionPlan $config @('Android') '1.0.1' 'Package' 70)
    Check ($package[0].Target -eq '1.0.1' -and $package[0].TargetCode -eq 70) '打包时未保留自定义版本和版本码'
    Expect-Failure { Get-MusicVersionPlan $config @('Android') '1.0.1' 'Upgrade' } '升版目标'

    $dependencySeed = Join-Path $scratch 'seed/node_modules'
    $dependencyStage = Join-Path $scratch 'dependency-stage'
    foreach ($relative in 'native/android/.cxx/config', 'native/android/.gradle/config', 'native/android/src/native.cpp') {
        $path = Join-Path $dependencySeed $relative
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        Write-MusicFile $path 'fixture'
    }
    [void][IO.Directory]::CreateDirectory($dependencyStage)
    $fixtureLock = '{"version":"1.0.0","lockfileVersion":3,"packages":{"":{"version":"1.0.0"}}}'
    Write-MusicFile (Join-Path (Split-Path -Parent $dependencySeed) 'package-lock.json') $fixtureLock
    Write-MusicFile (Join-Path $dependencyStage 'package-lock.json') $fixtureLock
    Check (Copy-MusicDependencies $dependencySeed $dependencyStage -Android) '未复制锁文件匹配的 Android 依赖'
    $moduleDirectory = Join-Path $dependencyStage 'node_modules/native/android'
    Check (Test-Path -LiteralPath (Join-Path $moduleDirectory 'src/native.cpp') -PathType Leaf) '复制 Android 依赖时遗漏源码'
    Check (-not (Test-Path -LiteralPath (Join-Path $moduleDirectory '.cxx'))) '复制了旧 Android CMake 目录'
    Check (-not (Test-Path -LiteralPath (Join-Path $moduleDirectory '.gradle'))) '复制了旧 Android Gradle 目录'
    Write-Host '[通过] Android 复用锁定依赖并重新生成原生构建缓存'

    $versionFixture = Join-Path $scratch 'version-source'
    foreach ($platform in 'Windows', 'Android') {
        foreach ($file in 'package.json', 'package-lock.json', 'CHANGELOG.md', 'publish/changeLog.md',
            'publish/version.json', 'publish/index.js', 'publish/utils/updateChangeLog.js') {
            $path = Join-Path $versionFixture "$platform/$file"
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
            [IO.File]::Copy((Join-Path $config.MusicRoot "$platform/$file"), $path)
        }
    }
    $fixture = $config.Clone()
    $fixture.MusicRoot = $versionFixture
    $fixture.BackupRoot = Join-Path $scratch 'backups'
    $context.Config = $fixture
    $plan = @(Get-MusicVersionPlan $fixture @('Windows', 'Android') '' 'Upgrade')
    Update-MusicVersionFiles $context $plan 'Fixture release notes'
    $updated = Get-MusicProject $fixture 'Android'
    Check ($updated.Version -eq $plan[1].Target -and $updated.VersionCode -eq $plan[1].TargetCode) '真实元数据入口不同步'
    Check ((Read-MusicJson (Join-Path $versionFixture 'Windows/publish/version.json')).version -eq $plan[0].Target) '发布元数据不同步'
    $downgradeContext = $context.Clone()
    $downgradeContext.Id = 'fixture-downgrade'
    $downgradeContext.Work = Join-Path $scratch 'downgrade'
    $downPlan = @(Get-MusicVersionPlan $fixture @('Windows', 'Android') '1.0.1' 'Downgrade' 70)
    Update-MusicVersionFiles $downgradeContext $downPlan ''
    Check ((Get-MusicProject $fixture 'Windows').Version -eq '1.0.1') '自定义降版未更新 Windows 版本'
    Check ((Get-MusicProject $fixture 'Android').VersionCode -eq 70) '自定义降版未更新 Android 版本码'
    $downMetadata = Read-MusicJson (Join-Path $versionFixture 'Windows/publish/version.json')
    Check ($downMetadata.version -eq '1.0.1' -and -not $downMetadata.desc) '缺少本版发布说明时使用了其他版本的说明'
    $context.Config = $config
    Write-Host '[通过] Windows 和 Android 升版、降版、自定义版本码、沿用版本和发布说明'

    $localSourceText = "/*`n * @name 本地测试源`n * @version 1.2.3`n */`nvoid 1;`n"
    $linkedSourceText = "/*`n * @name 链接测试源`n * @version 2.0.0`n */`nvoid 2;`n"
    Write-MusicFile (Join-Path $scratch 'fixture.js') $localSourceText
    function Get-MusicLinkedSource([uri]$Uri) {
        Check ($Uri.AbsoluteUri -eq 'https://example.test/source.js') '订阅链接与输入不符'
        return ,([Text.Encoding]::UTF8.GetBytes($linkedSourceText))
    }
    $changes = Get-MusicSourceChanges $config @(
        @{ operation = 'update'; source_id = 'local'; script = './fixture.js' },
        @{ operation = 'remove'; source_id = 'old' },
        @{ operation = 'add'; source_id = 'linked'; url = 'https://example.test/source.js' }
    ) $scratch
    Check ($changes.local.sha256 -eq (Get-MusicHash (Join-Path $scratch 'fixture.js'))) '本地脚本 SHA-256 不符'
    Check ($changes.local.version -eq '1.2.3' -and $changes.linked.name -eq '链接测试源') '脚本元数据读取不符'
    Check ($changes.old.operation -eq 'remove' -and -not $changes.old.ContainsKey('data')) '删除操作不应提供脚本'
    Check (([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($changes.linked.data))) -ceq $linkedSourceText) '链接内容未正确传给服务器'
    Expect-Failure { Get-MusicSourceChanges $config @(@{ operation = 'add'; source_id = 'invalid'; url = 'http://example.test/source.js' }) $scratch } 'HTTPS'
    Write-MusicFile (Join-Path $scratch 'bad-source.js') "/* Fixture */`nconst = broken;`n"
    Expect-Failure { Get-MusicSourceChanges $config @(@{ source_id = 'invalid'; version = '1.0'; script = './bad-source.js' }) $scratch } '脚本语法'
    Write-Host '[通过] 本地 JS、订阅链接、删除操作和无效输入'

    & {
        $answers = [Collections.Generic.Queue[string]]::new()
        foreach ($answer in @('1', 'linked', '2', 'https://example.test/source.js', '', '', '2', 'local', '1', './fixture.js', '', '3', 'old', '4')) {
            $answers.Enqueue($answer)
        }
        function Read-Host([string]$Prompt) { $answers.Dequeue() }
        $existing = @(
            @{ source_id = 'local'; order = 1; name = 'Local'; version = '1' },
            @{ source_id = 'old'; order = 2; name = 'To remove'; version = '1' }
        )
        $selected = @(Select-MusicSourceOperations $existing)
        Check (($selected.operation -join ',') -ceq 'add,update,remove') '交互菜单未返回全部选定操作'
        Check ($selected[0].url -and $selected[1].script -and $selected[2].source_id -ceq 'old') '交互菜单未保留链接、文件或删除目标'
        Write-Host '[通过] 交互菜单支持一个批次选择添加、更新和删除'
    }

    if ($windowsArtifacts) {
        $win = Get-MusicProject $config 'Windows'
        $bundle = @(Get-MusicReleaseBundles $config @($win) $windowsArtifacts)
        Check ($bundle[0].assets.Count -eq 4) 'Windows 旧包附件清单不完整'
        $bad = Join-Path $scratch 'bad-windows/Windows'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $bad))
        Copy-Item -LiteralPath $bundle[0].folder -Destination $bad -Recurse
        $list = Join-Path $bad 'SHA256SUMS.txt'
        $text = Get-Content -LiteralPath $list -Raw
        [IO.File]::WriteAllText($list, [regex]::Replace($text, '(?m)^[0-9a-fA-F]{64}', ('0' * 64)))
        Expect-Failure { Get-MusicReleaseBundles $config @($win) $bad } 'SHA-256'
        Write-Host '[通过] 真实 Windows EXE 复用和哈希不符拒绝'
    }
    if ($androidArtifacts) {
        $apk = Get-MusicProject $config 'Android'
        $bundle = @(Get-MusicReleaseBundles $config @($apk) $androidArtifacts)
        Check ($bundle[0].primary.EndsWith('-universal.apk')) '缺少通用包'
        Write-Host '[通过] 真实正式签名 Android 通用包'
    }
    if ($androidFixtureFiles) {
        $apk = Get-MusicProject $config 'Android'
        Expect-Failure { Get-MusicAssets $config $apk $androidFixtureFiles -Complete } '签名与现有发行证书不符'
        $androidTools = Get-MusicAndroidTools $config
        $keytool = Join-Path $androidTools.Java 'bin/keytool.exe'
        $debugKey = Join-Path $config.MusicRoot 'Android/android/app/debug.keystore'
        $pem = Invoke-MusicNative $keytool @('-exportcert', '-rfc', '-keystore', $debugKey, '-alias', 'androiddebugkey', '-storepass', 'android') '读取测试 APK 的公开证书' -Quiet
        $certDir = Join-Path $versionFixture 'Android/signing'
        [void][IO.Directory]::CreateDirectory($certDir)
        $cert = [regex]::Match($pem, '(?s)-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----')
        Check $cert.Success '无法读取测试公开证书'
        Write-MusicFile (Join-Path $certDir 'visoncube-music-release-cert.pem') $cert.Value
        $priorCert = $script:AndroidCertificate
        try {
            $script:AndroidCertificate = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Convert]::FromBase64String($cert.Groups[1].Value)))
            $five = Get-MusicAssets $fixture $apk $androidFixtureFiles -Complete
        } finally {
            $script:AndroidCertificate = $priorCert
        }
        Check ($five.assets.Count -eq 5) 'Android 应验证 5 个实际 APK'
        Write-Host '[通过] 五个 Android APK 的版本码、实际架构和测试签名。真实发布配置拒绝测试证书。'
    }

    $git = Get-MusicToolPath $config.Git.Command 'Git'
    $repoPath = Join-Path $scratch 'git-base'
    $barePath = Join-Path $scratch 'git-remote'
    $codePath = Join-Path $scratch 'git-snapshot'
    $null = Invoke-MusicNative $git @('init', '-b', 'main', $repoPath) '创建测试 Git 仓库' -Quiet
    $null = Invoke-MusicNative $git @('init', '--bare', '-b', 'main', $barePath) '创建测试 Git 目标' -Quiet
    [void][IO.Directory]::CreateDirectory($codePath)
    $prefix = @('-C', $repoPath)
    $null = Invoke-MusicNative $git ($prefix + @('config', 'user.name', 'Release QA')) '配置测试提交人' -Quiet
    $null = Invoke-MusicNative $git ($prefix + @('config', 'user.email', 'qa@example.test')) '配置测试提交地址' -Quiet
    Write-MusicFile (Join-Path $repoPath 'package.json') '{"version":"1.2.2"}'
    Write-MusicFile (Join-Path $repoPath 'removed.txt') 'fixture'
    Write-MusicFile (Join-Path $codePath 'package.json') '{"name":"visoncube-music-desktop","version":"1.2.3","displayVersion":"1.2.3"}'
    Write-MusicFile (Join-Path $codePath 'package-lock.json') '{"version":"1.2.3","lockfileVersion":3,"packages":{"":{"version":"1.2.3"}}}'
    $portableConfig = $config.Clone()
    $portableConfig.MusicRoot = $codePath
    Check ((@(Get-MusicAvailablePlatforms $portableConfig) -join ',') -ceq 'Windows') '单端仓库无法识别当前平台'
    [void][IO.Directory]::CreateDirectory((Join-Path $repoPath '发布工具'))
    Write-MusicFile (Join-Path $repoPath '发布工具/发布配置.local.psd1') '# test placeholder'
    [void][IO.Directory]::CreateDirectory((Join-Path $repoPath '发布工具/launcher'))
    Write-MusicFile (Join-Path $repoPath '发布工具/launcher/pwsh.local.txt') 'test placeholder'
    $null = Invoke-MusicNative $git ($prefix + @('add', '.')) '暂存测试基线' -Quiet
    $null = Invoke-MusicNative $git ($prefix + @('commit', '-m', 'Test baseline')) '提交测试基线' -Quiet
    $null = Invoke-MusicNative $git ($prefix + @('remote', 'add', 'origin', $barePath)) '配置本地测试目标' -Quiet
    $null = Invoke-MusicNative $git ($prefix + @('push', 'origin', 'main')) '建立测试基础分支' -Quiet
    $project = @{ Platform = 'Windows'; Version = '1.2.3'; Root = $codePath }
    $commit = Publish-MusicGit $context @{ Tool = $git; Args = $prefix; Branch = 'main'; Name = 'local-test' } $project @(Get-MusicSourceFiles $codePath)
    $targetPrefix = @('-C', $barePath)
    $branchCommit = Invoke-MusicNative $git ($targetPrefix + @('rev-parse', 'refs/heads/candidate/music-1.2.3-fixture')) '验证测试候选分支' -Quiet
    Check ($commit -eq $branchCommit.Trim()) '候选分支提交不匹配'
    $mainVersion = Invoke-MusicNative $git ($targetPrefix + @('show', 'main:package.json')) '验证正式分支未受到候选影响' -Quiet
    Check (($mainVersion | ConvertFrom-Json).version -eq '1.2.2') '候选步骤修改了主分支'
    $tracked = @((Invoke-MusicNative $git ($targetPrefix + @('-c', 'core.quotePath=false', 'ls-tree', '-r', '--name-only', $commit)) '核对候选提交的打包工具' -Quiet) -split '\r?\n')
    foreach ($file in '发布工具/00-配置发布工具.bat', '发布工具/02-打包安装包.bat', '发布工具/launcher/start.ps1', '发布工具/发布配置示例.psd1',
        '发布工具/测试/发布传输自检.ps1', '发布工具/测试/GitHub发布自检.ps1', '发布工具/测试/订阅接口自检.ps1', '发布工具/测试/BAT发布验收.ps1') {
        Check ($file -cin $tracked) "候选提交缺少打包工具 $file"
    }
    Check ('发布工具/发布配置.local.psd1' -cnotin $tracked -and '发布工具/launcher/pwsh.local.txt' -cnotin $tracked) '候选提交包含本机专用配置'
    $clone = Join-Path $scratch 'git-candidate-clone'
    $null = Invoke-MusicNative $git @('clone', '--branch', 'candidate/music-1.2.3-fixture', $barePath, $clone) '克隆测试候选分支' -Quiet
    $buildPreview = Invoke-MusicNative (Join-Path $clone '发布工具/02-打包安装包.bat') @('-WhatIf') '从单端克隆预演打包' -Quiet
    Check ($buildPreview -match '打包版本 Windows 1\.2\.3' -and $buildPreview -match '预演完成' -and $buildPreview -notmatch 'Android') '克隆的单端仓库无法直接运行打包工具'
    Write-Host '[通过] Git 候选包含打包工具及模板，排除本机配置，克隆单端仓库可直接预演打包'

    $cloneArgs = @('-C', $clone)
    foreach ($setting in @(@('user.name', 'Release QA'), @('user.email', 'qa@example.test'))) {
        $null = Invoke-MusicNative $git ($cloneArgs + @('config', $setting[0], $setting[1])) '配置重跑测试提交人' -Quiet
    }
    $null = Invoke-MusicNative $git ($cloneArgs + @('tag', 'v1.2.3', $commit)) '创建本地版本标签' -Quiet
    $null = Invoke-MusicNative $git ($cloneArgs + @('push', 'origin', 'refs/tags/v1.2.3')) '推送本地测试标签' -Quiet
    Write-MusicFile (Join-Path $clone '发布工具/使用说明.md') 'Updated portable release tooling fixture'
    $null = Invoke-MusicNative $git ($cloneArgs + @('add', '发布工具/使用说明.md')) '暂存工具修复' -Quiet
    $null = Invoke-MusicNative $git ($cloneArgs + @('commit', '-m', 'Fix release tooling fixture')) '提交工具修复' -Quiet
    $toolsCommit = (Invoke-MusicNative $git ($cloneArgs + @('rev-parse', 'HEAD')) '取得工具修复提交' -Quiet).Trim()
    $testRepo = @{ Tool = $git; Args = $cloneArgs; Name = 'local-test' }
    Check ((Resolve-MusicReleaseTagCommit $context $testRepo 'v1.2.3' $commit $toolsCommit) -ceq $commit) '仅工具变化时未复用原版本标签'
    Write-MusicFile (Join-Path $clone 'package.json') '{"name":"visoncube-music-desktop","version":"1.2.4"}'
    $null = Invoke-MusicNative $git ($cloneArgs + @('add', 'package.json')) '暂存不同应用源码' -Quiet
    $null = Invoke-MusicNative $git ($cloneArgs + @('commit', '-m', 'Change application fixture')) '提交不同应用源码' -Quiet
    $changedCommit = (Invoke-MusicNative $git ($cloneArgs + @('rev-parse', 'HEAD')) '取得不同应用提交' -Quiet).Trim()
    Expect-Failure { Resolve-MusicReleaseTagCommit $context $testRepo 'v1.2.3' $commit $changedCommit } '不同的应用源码'
    Check ((Invoke-MusicNative $git ($targetPrefix + @('rev-parse', 'refs/tags/v1.2.3')) '核对原标签未移动' -Quiet).Trim() -ceq $commit) '重跑移动了原标签'
    Write-Host '[通过] 真实 Git 重跑复用工具变更前的原标签，应用源码变化时拒绝，已有标签保持不动'

    $payload = [Text.Encoding]::ASCII.GetBytes('payload')
    $asset = @{ name = 'fixture.exe'; size = $payload.Length; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($payload)).ToLowerInvariant() }
    $androidUpdate = @{ client_id = 'music-android'; version = '2.13.11'; file_name = 'fixture.apk'; download_url = 'https://example.test/fixture.apk'; sha256 = $asset.sha256 }
    $mock = @{ State = 'good'; Writes = 0; Rollbacks = 0; PublicRequests = [Collections.Generic.List[string]]::new() }
    function Invoke-MusicWebRequest($Uri, $Method, $Headers, $OutFile) {
        $mock.PublicRequests.Add("$Method $Uri")
        if ($Uri.AbsolutePath -eq '/api/releases/music-android') { return @{ StatusCode = 200; Content = ($androidUpdate | ConvertTo-Json) } }
        if ($Method -eq 'Head') { return @{ StatusCode = 200; Headers = @{ 'Content-Length' = $payload.Length } } }
        if ($Headers -and $Headers['Range']) { return @{ StatusCode = 206; Headers = @{ 'Content-Range' = "bytes 0-0/$($payload.Length)" } } }
        if ($mock.State -eq 'bad') { [IO.File]::WriteAllBytes($OutFile, [Text.Encoding]::ASCII.GetBytes('fake!!!')) }
        else { [IO.File]::WriteAllBytes($OutFile, $payload) }
        @{ StatusCode = 200 }
    }
    Check (Test-MusicPublicAsset $context ([uri]'https://example.test/fixture.exe') $asset -Range) '公网文件完整性验证失败'
    $publication = @{ platform = 'Android'; primary = 'fixture.apk'; assets = @(@{ name = 'fixture.apk'; size = $asset.size; sha256 = $asset.sha256 }) }
    Test-MusicLiveRelease $context @{ 'music-android' = $androidUpdate } @($publication)
    Check ($mock.PublicRequests -contains 'Get https://example.test/fixture.apk') '线上验收没有验证实际下载地址'
    $mock.State = 'bad'
    Expect-Failure { Test-MusicPublicAsset $context ([uri]'https://example.test/fixture.exe') $asset -Range } 'SHA-256'
    function Invoke-MusicSshJob($Config, $Job) {
        switch ($Job.operation) {
            'read' { @{ expected = 'fixture'; records = @{ 'music-windows' = @{ version = '2.13.11'; sha256 = ('0' * 64) } } } }
            'activate' { $mock.Writes++; @{ changed = $true } }
            'rollback' { $mock.Rollbacks++; @{ restored = $true; backup = '/fixture/backup' } }
        }
    }
    function Publish-MusicCos($Context, $Bundles) { throw '测试上传失败' }
    $releaseBundle = @{ platform = 'Windows'; version = '2.13.13'; primary = 'fixture.exe'; cosPath = 'fixture'; publicUrl = 'https://example.test/fixture'; assets = @($asset) }
    Expect-Failure { Publish-MusicVersion $context @() @($releaseBundle) @('COS', 'Live') @{ Windows = 'fixture notes' } } '测试上传失败'
    Check ($mock.Writes -eq 0) '上传失败后错误地切换了线上清单'
    $job = @{ operation = 'read'; kind = 'release'; run = 'fixture' }
    Expect-Failure { Invoke-MusicManifestActivation $context $job { throw '模拟线上验证失败' } } '模拟线上验证失败'
    Check ($mock.Writes -eq 1 -and $mock.Rollbacks -eq 1) '线上验证失败后未恢复清单'
    Write-Host '[通过] Range、哈希不符、上传失败和线上恢复'
} $ConfigPath $WindowsArtifacts $AndroidArtifacts $AndroidFixtureFiles $SelfTestWorkRoot $testRun

& $PythonCommand -B (Join-Path $PSScriptRoot '服务器事务测试.py')
if ($LASTEXITCODE -ne 0) { throw '服务器事务自检失败。' }
& (Join-Path $PSScriptRoot '订阅接口自检.ps1')
& (Join-Path $PSScriptRoot '发布传输自检.ps1') -PythonCommand $PythonCommand
& (Join-Path $PSScriptRoot 'GitHub发布自检.ps1')
& (Join-Path $PSScriptRoot 'COS诊断自检.ps1') -PythonCommand $PythonCommand
& $PythonCommand -B (Join-Path $PSScriptRoot 'SSH公钥配置测试.py')
if ($LASTEXITCODE -ne 0) { throw 'SSH 公钥配置回归失败。' }

# 只回收本次成功的隔离自检。失败时保留现场，禁止跟随链接。
$created = Get-Item -LiteralPath $testRun.Path -Force
$expected = Join-Path $testRun.Parent $testRun.Name
if ($created.Name -cnotmatch '^selftest-[a-f0-9]{32}$' -or
    (Resolve-Path -LiteralPath $created.FullName).ProviderPath -ne $expected) {
    throw '自检目录与创建记录不符，已保留。'
}
for ($ancestor = $created; $ancestor; $ancestor = $ancestor.Parent) {
    if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '自检目录经过链接，已保留。' }
}
if (Get-ChildItem -LiteralPath $created.FullName -Recurse -Force -Attributes ReparsePoint -ErrorAction Stop) {
    throw '自检目录含链接，已保留。'
}
Remove-Item -LiteralPath $created.FullName -Recurse -Force -ErrorAction Stop
Write-Host '[通过] 发布工具自检完成'
