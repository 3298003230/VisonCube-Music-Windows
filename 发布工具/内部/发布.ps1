function Get-MusicReleaseBundles([hashtable]$Config, [object[]]$Projects, [string]$Directory, [switch]$UseRecordedVersion, [string]$ExpectedVersion, [int]$ExpectedCode) {
    if (-not $Directory) { throw '请选择含 Windows 或 Android 子目录的产物目录（-ExistingArtifacts）。' }
    $root = Get-MusicLocalDirectory $Directory
    if (-not $root) { throw "找不到安装包目录 $Directory。请指定实际的构建目录。" }
    $recordPath = Join-Path $root '构建记录.json'
    $record = if (Test-Path -LiteralPath $recordPath -PathType Leaf) { Read-MusicJson $recordPath }
    foreach ($project in $Projects) {
        $platform = $project.Platform
        $folder = Join-Path $root $platform
        if (-not (Test-Path -LiteralPath $folder -PathType Container) -and (Split-Path -Leaf $root) -eq $platform) { $folder = $root }
        $buildRecord = if ($record) { $record.platforms[$platform] }
        $selected = [ordered]@{}
        foreach ($key in $project.Keys) { $selected[$key] = $project[$key] }
        if ($project['Target']) { $selected.Version = $project.Target; $selected.VersionCode = $project.TargetCode }
        if ($UseRecordedVersion -and $buildRecord) {
            $selected.Version = $buildRecord.version
            $selected.VersionCode = $buildRecord.versionCode
        }
        if ($ExpectedVersion) { $selected.Version = (Assert-MusicVersion $ExpectedVersion).ToString() }
        if ($ExpectedCode -and $platform -eq 'Android') { $selected.VersionCode = $ExpectedCode }
        if ($record -and (-not $buildRecord -or $buildRecord.version -ne $selected.Version -or $buildRecord.versionCode -ne $selected.VersionCode)) {
            throw "$platform 产物版本与本次选择的 $($selected.Version) 不一致，请选择对应的构建目录。"
        }
        $selected.Remove('Target')
        $selected.Remove('TargetCode')
        if ($buildRecord -and $record['run'] -match '^music-\d{8}-\d{6}-[0-9a-f]{8}$') {
            $snapshot = Get-MusicBuildSourceRoot $Config.WorkRoot $record.run $platform
            if (Test-Path -LiteralPath (Join-Path $snapshot 'package.json') -PathType Leaf) {
                $snapshotPackage = Read-MusicJson (Join-Path $snapshot 'package.json')
                if ($snapshotPackage.version -eq $selected.Version -and $snapshotPackage['versionCode'] -eq $selected.VersionCode) {
                    $selected.Root = $snapshot
                    $selected.FromBuildSnapshot = $true
                }
            }
        }
        $verified = Get-MusicAssets $Config $selected $folder -CheckChecksums
        if ($buildRecord) {
            foreach ($asset in $verified.assets) {
                $recorded = @($buildRecord.assets | Where-Object { $_.name -ceq $asset.name })
                if ($recorded.Count -ne 1 -or $recorded[0].sha256 -ne $asset.sha256 -or $recorded[0].size -ne $asset.size) {
                    throw "构建记录与实际产物不一致 $($asset.name)"
                }
            }
            if ($buildRecord.assets.Count -ne $verified.assets.Count) { throw "$platform 缺少构建记录中的产物。" }
        }
        $checksums = Get-Item -LiteralPath (Join-Path $folder 'SHA256SUMS.txt')
        $assets = @($verified.assets) + @([ordered]@{
            name = $checksums.Name
            size = $checksums.Length
            sha256 = Get-MusicHash $checksums.FullName
        })
        # 版本目录下用整组产物的摘要区分候选，避免重跑覆盖旧版 Windows feed。
        $identity = ($assets | Sort-Object { $_.name } | ForEach-Object { "$($_.name) $($_.sha256)" }) -join "`n"
        $key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($identity))).ToLowerInvariant()
        $prefix = $Config.Cos.Prefix.Trim('/')
        foreach ($segment in $prefix.Split('/')) { $null = Get-MusicSafeName $segment }
        $path = "$prefix/$platform/$($selected.Version)/$key"
        $base = (Get-MusicHttpsUrl $Config.Cos.PublicBaseUrl).AbsoluteUri.TrimEnd('/')
        [ordered]@{
            platform = $platform; version = $selected.Version; folder = $folder
            source = if ($buildRecord) { $buildRecord['source'] }
            project = $selected; primary = $verified.primary; assets = $assets
            apkVersionCodes = $verified.apkVersionCodes
            cosPath = $path; publicUrl = "$base/$path"
        }
    }
}

function Invoke-MusicGitHubRead([hashtable]$Context, [string[]]$Arguments, [string]$Label) {
    # 只允许读取元数据；上传、创建、编辑、删除和 Git 推送不走自动重试。
    $apiRead = $Arguments.Count -ge 2 -and $Arguments[0] -ceq 'api' -and $Arguments[1] -cmatch '^repos/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/(?:commits/[0-9a-fA-F]+|releases\?per_page=100))?$'
    if ($apiRead) {
        for ($index = 2; $index -lt $Arguments.Count; $index++) {
            if ($Arguments[$index] -ceq '--paginate') { continue }
            if ($Arguments[$index] -cin @('--jq', '-q') -and $index + 1 -lt $Arguments.Count -and $Arguments[$index + 1] -cin @('.permissions.push', '.sha', '.[].tag_name')) { $index++; continue }
            $apiRead = $false; break
        }
    }
    $releaseRead = $Arguments.Count -eq 7 -and $Arguments[0] -ceq 'release' -and $Arguments[1] -ceq 'view' -and $Arguments[2] -cmatch '^v\d+\.\d+\.\d+$' -and
        $Arguments[3] -ceq '--json' -and $Arguments[4] -ceq 'isDraft,assets' -and $Arguments[5] -ceq '-R' -and $Arguments[6] -cmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
    if (-not ($apiRead -or $releaseRead)) { throw 'GitHub 自动重试入口只接受已允许的只读查询。' }
    $gh = Get-MusicToolPath $Context.Config.Git.GitHubCommand 'GitHub CLI'
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try { return Invoke-MusicNative $gh $Arguments $Label -Quiet -TimeoutSeconds 30 } catch {
            if (-not $_.Exception.Data.Contains('MusicNativeCategory')) { throw }
            $failure = $_.Exception
            $diagnostic = ''
            if ($Context.Work -and (Test-Path -LiteralPath $Context.Work -PathType Container)) {
                $diagnostic = Join-Path $Context.Work ("GitHub-脱敏诊断-" + [guid]::NewGuid().ToString('N') + '.json')
                try {
                    Write-MusicJson $diagnostic @{ time = [DateTimeOffset]::Now.ToString('o'); step = $Label; attempt = $attempt
                        exitCode = $failure.Data['MusicNativeCode']; category = $failure.Data['MusicNativeCategory']; detail = $failure.Data['MusicNativeDiagnostic'] }
                } catch { $diagnostic = '' }
            }
            if ($failure.Data['MusicNativeTransient'] -and $attempt -lt 3) {
                $detail = $failure.Message + " 等待 $attempt 秒后进行第 $($attempt + 1)/3 次只读查询。"
                if ($diagnostic) { $detail += " 脱敏诊断 $diagnostic" }
                Write-MusicStatus $Context '重试' $Label $detail
                Start-Sleep -Seconds $attempt
                continue
            }
            $message = $failure.Message
            if ($diagnostic) { $message += " 脱敏诊断：$diagnostic" }
            throw $message
        }
    }
}

function Invoke-MusicWebRequest([uri]$Uri, [string]$Method = 'Get', [hashtable]$Headers = @{}, [string]$OutFile, [string]$Body) {
    $arguments = @{
        Uri = $Uri; Method = $Method; Headers = $Headers; MaximumRedirection = 0
        SkipHttpErrorCheck = $true; ConnectionTimeoutSeconds = 12; OperationTimeoutSeconds = 120
    }
    if ($OutFile) { $arguments.OutFile = $OutFile; $arguments.PassThru = $true }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $arguments.Body = [Text.Encoding]::UTF8.GetBytes($Body)
        $arguments.ContentType = 'application/json; charset=utf-8'
    }
    try { Invoke-WebRequest @arguments } catch { throw "无法读取 $($Uri.IdnHost) 的文件或接口。请检查网络和服务状态。" }
}

function Test-MusicPublicAsset([hashtable]$Context, [uri]$Url, [System.Collections.IDictionary]$Asset, [switch]$AllowMissing, [switch]$Range, [switch]$ProbeOnly) {
    $head = Invoke-MusicWebRequest $Url 'Head'
    if ($AllowMissing -and $head.StatusCode -eq 404) { return $false }
    if ($head.StatusCode -ne 200 -or ($head.Headers['Content-Length'] -join '') -ne [string]$Asset.size) {
        throw "公开下载文件状态或大小不匹配 $($Asset.name)（HTTP $($head.StatusCode)）"
    }
    if ($Range) {
        $slice = Invoke-MusicWebRequest $Url 'Get' @{ Range = 'bytes=0-0' }
        if ($slice.StatusCode -ne 206 -or ($slice.Headers['Content-Range'] -join '') -ne "bytes 0-0/$($Asset.size)") {
            throw "下载地址的 Range 响应不正确 $($Asset.name)"
        }
    }
    if ($ProbeOnly) { return $true }
    $temp = Join-Path $Context.Work "$([guid]::NewGuid().ToString('N')).download"
    try {
        $download = Invoke-MusicWebRequest $Url 'Get' -OutFile $temp
        if ($download.StatusCode -ne 200 -or (Get-Item -LiteralPath $temp).Length -ne $Asset.size -or (Get-MusicHash $temp) -ne $Asset.sha256) {
            throw "公开下载文件的 SHA-256 不匹配 $($Asset.name)"
        }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
    $true
}

function Invoke-MusicCosCommand([hashtable]$Context, [string]$Executable, [string[]]$Arguments, [string]$Label) {
    # COSCLI 的 --disable-log 会同时隐藏失败原因。只在临时目录启用日志，结束后清除原文。
    $rawRoot = Join-Path ([IO.Path]::GetTempPath()) ('music-cos-log-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($rawRoot)
    try {
        try { return Invoke-MusicNative $Executable ($Arguments + @('--log-path', $rawRoot)) $Label -Quiet } catch {
            $failure = $_.Exception
            if (-not $failure.Data.Contains('MusicNativeCode')) { throw }
            $details = [string]$failure.Data['MusicNativeDiagnostic']
            foreach ($file in Get-ChildItem -LiteralPath $rawRoot -File -Recurse | Where-Object { $_.Length -lt 2097152 -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }) {
                $details += "`n" + (ConvertTo-MusicSafeDiagnostic ([IO.File]::ReadAllText($file.FullName)))
            }
            $nativeError = New-MusicNativeError $Label $failure.Data['MusicNativeCode'] $details
            $message = $nativeError.Message
            if ($Context.Work -and (Test-Path -LiteralPath $Context.Work -PathType Container)) {
                $diagnostic = Join-Path $Context.Work ('COS-脱敏诊断-' + [guid]::NewGuid().ToString('N') + '.json')
                try {
                    Write-MusicJson $diagnostic @{ time = [DateTimeOffset]::Now.ToString('o'); step = $Label; exitCode = $nativeError.Data['MusicNativeCode']
                        category = $nativeError.Data['MusicNativeCategory']; detail = $nativeError.Data['MusicNativeDiagnostic'] }
                    $message += " 脱敏诊断：$diagnostic"
                } catch { $message += ' 脱敏诊断文件未能写入，请检查本地工作目录。' }
            }
            throw $message
        }
    } finally {
        $resolved = [IO.Path]::GetFullPath($rawRoot)
        if ($resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved).StartsWith('music-cos-log-')) {
            [IO.Directory]::Delete($resolved, $true)
        }
    }
}

function Publish-MusicCos([hashtable]$Context, [object[]]$Bundles) {
    $config = $Context.Config.Cos
    $cli = Get-MusicToolPath $config.Command '腾讯云 COSCLI'
    $bucket = Get-MusicSafeName $config.BucketAlias
    $options = @()
    if ($Context.Config.Network.ProxyUrl) { $options += '--proxy', $Context.Config.Network.ProxyUrl }
    if ($config.ConfigPath) {
        if (-not (Test-Path -LiteralPath $config.ConfigPath -PathType Leaf)) { throw '找不到配置的 COSCLI 配置文件。' }
        $options += '-c', $config.ConfigPath
    }
    foreach ($bundle in $Bundles) {
        # latest.yml 和校验清单最后上传。同一目标存在时只接受经校验的相同内容。
        $ordered = $bundle.assets | Sort-Object { if ($_.name -in 'latest.yml', 'SHA256SUMS.txt') { 1 } else { 0 } }
        foreach ($asset in $ordered) {
            $url = [uri]"$($bundle.publicUrl)/$($asset.name)"
            $range = $asset.name -match '\.(exe|apk)$'
            if (Test-MusicPublicAsset $Context $url $asset -AllowMissing -Range:$range) {
                Write-MusicStatus $Context '跳过' $asset.name '远端文件已核验。'
                continue
            }
            $path = Join-Path $bundle.folder $asset.name
            if ((Get-MusicHash $path) -ne $asset.sha256) { throw "上传前本地文件发生变化 $($asset.name)" }
            $null = Invoke-MusicCosCommand $Context $cli (@('cp', $path, "cos://$bucket/$($bundle.cosPath)/$($asset.name)") + $options) "上传 $($asset.name)"
            $null = Test-MusicPublicAsset $Context $url $asset -Range:$range
            Write-MusicStatus $Context '成功' $asset.name '已上传并核验公网下载。'
        }
    }
}

function Invoke-MusicSshJob([hashtable]$Config, [hashtable]$Job) {
    $ssh = Get-MusicToolPath $Config.Server.SshCommand 'OpenSSH'
    $target = $Config.Server.Target
    if ($target -notmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw 'Server.Target 需要是 SSH 主机别名或 user@host。' }
    $argsList = @('-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=12')
    if ($Config.Server.SshConfig) {
        if (-not (Test-Path -LiteralPath $Config.Server.SshConfig -PathType Leaf)) { throw '找不到配置的 SSH 文件。' }
        $argsList += '-F', $Config.Server.SshConfig
    }
    $helper = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '服务器事务.py')))
    $command = 'python3 -B -c ''import base64,io,json,sys;p=json.load(sys.stdin);sys.stdin=io.StringIO(json.dumps(p["job"],ensure_ascii=False));exec(compile(base64.b64decode(p["helper"]),"<visoncube-release>","exec"),{"__name__":"__main__"})'''
    $payload = @{ helper = $helper; job = $Job }
    $output = Invoke-MusicNative $ssh ($argsList + @($target, $command)) 'SSH 清单操作' -InputText (ConvertTo-Json -InputObject $payload -Depth 100 -Compress) -Quiet
    $last = @($output -split '\r?\n' | Where-Object { $_.Trim() }) | Select-Object -Last 1
    if (-not $last) { throw 'SSH 已结束，但服务器没有返回清单结果。请检查远程 Python 3 和 SSH 命令入口。' }
    try { $response = $last | ConvertFrom-Json -AsHashtable -Depth 100 }
    catch { throw 'SSH 返回内容不是有效的清单结果。请检查远程 Python 3 和 SSH 命令入口。' }
    if ($response -isnot [System.Collections.IDictionary] -or -not $response.Contains('ok')) { throw '服务器返回了不完整的清单结果。' }
    if (-not $response.ok) { throw "服务器清单操作失败 $($response.error)" }
    $response.result
}

function Test-MusicLiveRelease([hashtable]$Context, [hashtable]$Updates, [object[]]$Bundles) {
    foreach ($base in @($Context.Config.Server.ApiBaseUrl, $Context.Config.Server.WebsiteApiBaseUrl) | Select-Object -Unique) {
        $endpoint = (Get-MusicHttpsUrl $base).AbsoluteUri.TrimEnd('/')
        foreach ($item in $Updates.GetEnumerator()) {
            $response = Invoke-MusicWebRequest ([uri]"$endpoint/api/releases/$($item.Key)") 'Get' @{ 'Cache-Control' = 'no-cache' }
            if ($response.StatusCode -ne 200) { throw "发布接口返回 HTTP $($response.StatusCode) $($item.Key)" }
            $current = $response.Content | ConvertFrom-Json -AsHashtable
            if ($current['client_id'] -cne $item.Key) { throw "发布接口返回了不同的客户端 ID $($item.Key)" }
            foreach ($key in 'version', 'file_name', 'download_url', 'sha256') {
                if ($current[$key] -ne $item.Value[$key]) { throw "发布接口的 $key 未生效 $($item.Key)" }
            }
            if ($item.Key -eq 'music-windows' -and $current.feed_url.TrimEnd('/') -ne $item.Value.feed_url.TrimEnd('/')) {
                throw 'Windows 的版本专用 feed 未生效。'
            }
        }
    }
    foreach ($bundle in $Bundles) {
        $record = $Updates[$script:ClientIds[$bundle.platform]]
        $asset = $bundle.assets | Where-Object { $_.name -ceq $bundle.primary } | Select-Object -First 1
        $null = Test-MusicPublicAsset $Context ([uri]$record.download_url) $asset -Range -ProbeOnly
        if ($bundle.platform -eq 'Windows') {
            $feed = $bundle.assets | Where-Object { $_.name -ceq 'latest.yml' } | Select-Object -First 1
            $null = Test-MusicPublicAsset $Context ([uri]"$($record.feed_url)latest.yml") $feed
        }
    }
}

function Invoke-MusicManifestActivation([hashtable]$Context, [hashtable]$Job, [scriptblock]$Verify) {
    $Job.operation = 'activate'
    try {
        $result = Invoke-MusicSshJob $Context.Config $Job
        if ($result['backup']) { Write-MusicStatus $Context '成功' '清单备份' $result.backup }
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try { & $Verify $result; return } catch {
                if ($attempt -eq 3) { throw }
                Start-Sleep -Seconds 2
            }
        }
    } catch {
        $cause = Get-MusicErrorMessage $_
        $Job.operation = 'rollback'
        $Job.Remove('changes')
        try {
            $restored = Invoke-MusicSshJob $Context.Config $Job
            if ($restored.restored) { Write-MusicStatus $Context '成功' '已恢复原清单' $restored.backup }
        } catch { throw "$cause 恢复失败，请检查批次 $($Job.run)。$(Get-MusicErrorMessage $_)" }
        throw $cause
    }
}

function Get-MusicReleaseNotes([object[]]$Projects, [string]$NotesText) {
    $notes = @{}
    foreach ($project in $Projects) {
        $version = $project['Target'] ?? $project.Version
        $notes[$project.Platform] = if ($NotesText) { $NotesText } else {
            (Get-MusicNotes (Join-Path $project.Root 'publish/changeLog.md') $version) ?? (Get-MusicNotes (Join-Path $project.Root 'CHANGELOG.md') $version)
        }
        if (-not $notes[$project.Platform]) { throw "$($project.Platform) $version 缺少发布说明。请先补齐，或使用 -NotesFile。" }
    }
    $notes
}

function Get-MusicGitRepo([hashtable]$Config, [string]$Platform) {
    $repo = $Config.Git[$Platform]
    if (-not $repo.Checkout -or -not (Test-Path -LiteralPath (Join-Path $repo.Checkout '.git'))) { throw "请配置 $Platform 的已有 Git 工作副本。当前源码目录没有 Git 元数据。" }
    if ($repo.Repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'GitHub 仓库需要采用 owner/repo 格式。' }
    $git = Get-MusicToolPath $Config.Git.Command 'Git'
    $path = $repo.Checkout.Replace('\', '/')
    $prefix = @('-c', "safe.directory=$path", '-C', $path)
    $remote = Invoke-MusicNative $git ($prefix + @('remote', 'get-url', '--all', 'origin')) '读取 Git 仓库地址' -Quiet
    $push = Invoke-MusicNative $git ($prefix + @('remote', 'get-url', '--push', '--all', 'origin')) '读取 Git 推送地址' -Quiet
    $pattern = '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)' + [regex]::Escape($repo.Repository) + '(?:\.git)?$'
    if ($remote -notmatch $pattern -or $push -notmatch $pattern) { throw "$Platform 的 origin 读取或推送地址与配置的 GitHub 仓库不符。" }
    $null = Invoke-MusicNative $git ($prefix + @('check-ref-format', "refs/heads/$($repo.BaseBranch)")) '校验 Git 基础分支' -Quiet
    @{ Tool = $git; Args = $prefix; Name = $repo.Repository; Branch = $repo.BaseBranch; Checkout = $path }
}

function Assert-MusicGitSnapshot([System.Collections.IDictionary]$Project, [object[]]$Files) {
    if (-not $Files -or -not $Files.Count) { throw '源码提交和 GitHub Release 需要可核对的构建记录。已有安装包可选择 COS 或线上更新。' }
    $expected = @{}
    foreach ($file in $Files) { $expected[$file.path] = $file.sha256 }
    $actual = @(Get-MusicSourceFiles $Project.Root)
    if ($Project['FromBuildSnapshot']) { $actual = @($actual | Where-Object { $expected.ContainsKey($_.path) }) }
    if ($actual.Count -ne $expected.Count -or @($actual | Where-Object { $expected[$_.path] -ne $_.sha256 }).Count) {
        throw "$($Project.Platform) 当前源码与安装包构建时的快照不一致。"
    }
}

function Copy-MusicGitTools([string]$Worktree) {
    $files = @(
        '.gitignore', '使用说明.md', '发布配置示例.psd1', '订阅源变更示例.json',
        '00-配置发布工具.bat', '01-提升版本.bat', '02-打包安装包.bat',
        '03-发布版本.bat', '04-更新订阅源.bat', '05-一键更新并发布.bat',
        'launcher/start.bat', 'launcher/start.ps1', 'launcher/runtime-missing.txt',
        '内部/MusicRelease.psm1', '内部/公共.ps1', '内部/设置.ps1', '内部/构建.ps1',
        '内部/发布.ps1', '内部/订阅源.ps1', '内部/入口.ps1', '内部/服务器事务.py',
        '内部/SSH配置.ps1', '内部/配置服务器公钥.py',
        '测试/运行自检.ps1', '测试/服务器事务测试.py', '测试/订阅接口自检.ps1',
        '测试/发布传输自检.ps1', '测试/GitHub发布自检.ps1', '测试/BAT发布验收.ps1', '测试/COS诊断自检.ps1',
        '测试/SSH公钥配置测试.py', '测试/SSH配置入口自检.ps1', '测试/后端发布契约测试.py', '测试/发布后端集成验收.ps1'
    )
    $toolDirectory = Join-Path $Worktree '发布工具'
    foreach ($directory in $toolDirectory, (Join-Path $toolDirectory 'launcher'), (Join-Path $toolDirectory '内部'), (Join-Path $toolDirectory '测试')) {
        if (Test-Path -LiteralPath $directory) {
            $item = Get-Item -LiteralPath $directory -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "候选仓库的发布工具目录不可用 $directory。"
            }
        } else { [void][IO.Directory]::CreateDirectory($directory) }
    }
    $obsolete = @('发布配置.local.psd1', 'launcher/pwsh.local.txt', '01-提升版本.ps1', '02-打包安装包.ps1',
        '03-发布版本.ps1', '04-更新订阅源.ps1', '05-一键更新并发布.ps1')
    foreach ($file in $obsolete) {
        $target = Join-Path $toolDirectory $file
        if (Test-Path -LiteralPath $target -PathType Leaf) { Remove-Item -LiteralPath $target -Force }
    }
    foreach ($file in $files) {
        $target = Join-Path $toolDirectory $file
        if (Test-Path -LiteralPath $target) {
            $item = Get-Item -LiteralPath $target -Force
            if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "候选仓库中存在异常工具文件 $file。" }
        }
        [IO.File]::Copy((Join-Path $script:ToolRoot $file), $target, $true)
        "发布工具/$file"
    }
}

function Publish-MusicGit([hashtable]$Context, [hashtable]$Repo, [System.Collections.IDictionary]$Project, [object[]]$Snapshot) {
    Assert-MusicGitSnapshot $Project $Snapshot
    $git = $Repo.Tool
    $null = Invoke-MusicNative $git ($Repo.Args + @('fetch', '--no-tags', 'origin', "refs/heads/$($Repo.Branch)")) '读取 GitHub 基础分支' -Quiet
    $worktree = Join-Path $Context.Work "git-$($Project.Platform)"
    $null = Invoke-MusicNative $git ($Repo.Args + @('worktree', 'add', '--detach', $worktree, 'FETCH_HEAD')) '创建 Git 候选工作副本' -Quiet
    $prefix = @('-C', $worktree)
    $wanted = @{}
    foreach ($file in $Snapshot) { $wanted[$file.path] = $file.sha256 }
    $extra = @(Get-MusicSourceFiles $worktree | Where-Object { -not $wanted.ContainsKey($_.path) })
    foreach ($file in $extra) {
        $obsolete = (Resolve-Path -LiteralPath (Join-Path $worktree $file.path)).Path
        if (-not (Test-MusicUnderPath $worktree $obsolete)) { throw 'Git 候选文件超出了工作副本。' }
        Remove-Item -LiteralPath $obsolete -Force
    }
    if ($extra.Count) { Write-MusicStatus $Context '成功' '同步候选快照' "候选分支移除了源目录中已不存在的 $($extra.Count) 个文件。" }
    foreach ($file in $Snapshot) {
        $target = Join-Path $worktree $file.path
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
        [IO.File]::Copy((Join-Path $Project.Root $file.path), $target, $true)
        if ((Get-MusicHash $target) -ne $file.sha256) { throw "准备候选分支时源码变化 $($file.path)" }
    }
    $portableTools = @(Copy-MusicGitTools $worktree)
    $null = Invoke-MusicNative $git ($prefix + @('add', '-A')) '暂存候选源码和发布工具' -Quiet
    $indexed = @((Invoke-MusicNative $git ($prefix + @('-c', 'core.quotePath=false', 'ls-files')) '核对暂存文件' -Quiet) -split '\r?\n')
    foreach ($file in $Snapshot) {
        if ($file.path -cnotin $indexed) { throw "候选提交缺少构建源码 $($file.path)" }
    }
    foreach ($file in $portableTools) {
        if ($file -cnotin $indexed) { throw "候选提交缺少发布工具 $file。请检查 Git 忽略规则。" }
    }
    Write-MusicStatus $Context '成功' '已纳入便携发布工具' "$($portableTools.Count) 个文件"
    $changed = Invoke-MusicNative $git ($prefix + @('status', '--porcelain')) '检查候选源码' -Quiet
    if ($changed) {
        $null = Invoke-MusicNative $git ($prefix + @('commit', '-m', "release: VisonCube Music $($Project.Platform) $($Project.Version)")) '提交候选源码' -Quiet
    }
    $commit = (Invoke-MusicNative $git ($prefix + @('rev-parse', 'HEAD')) '获取候选提交' -Quiet).Trim()
    $branch = "candidate/music-$($Project.Version)-$($Context.Id)"
    $null = Invoke-MusicNative $git ($prefix + @('push', 'origin', "${commit}:refs/heads/$branch")) '推送 GitHub 候选分支' -Quiet
    Write-MusicStatus $Context '成功' '候选分支' "$($Repo.Name) $branch $commit"
    $commit
}

function Resolve-MusicReleaseTagCommit([hashtable]$Context, [hashtable]$Repo, [string]$Tag, [string]$ExistingCommit, [string]$CandidateCommit) {
    if ($ExistingCommit -eq $CandidateCommit) { return $ExistingCommit }
    $null = Invoke-MusicNative $Repo.Tool ($Repo.Args + @('fetch', '--no-tags', 'origin', "refs/tags/$Tag")) '读取已有版本标签的源码' -Quiet
    $fetched = (Invoke-MusicNative $Repo.Tool ($Repo.Args + @('rev-parse', 'FETCH_HEAD^{commit}')) '核对已有标签提交' -Quiet).Trim()
    if ($fetched -cne $ExistingCommit) { throw "$Tag 在核对期间发生变化，已停止。" }
    $changes = Invoke-MusicNative $Repo.Tool ($Repo.Args + @('-c', 'core.quotePath=false', 'diff', '--name-only', '--no-renames', $ExistingCommit, $CandidateCommit)) '核对重复发布的应用源码差异' -Quiet
    if (@($changes -split '\r?\n' | Where-Object { $_ -and -not $_.StartsWith('发布工具/', [StringComparison]::Ordinal) }).Count) {
        throw "$Tag 已指向不同的应用源码，请提升版本；不会移动已有标签。"
    }
    Write-MusicStatus $Context '跳过' '复用已有版本标签' "$Tag 应用源码一致；工具更新保留在本次候选分支，原标签不移动。"
    $ExistingCommit
}

function Prepare-MusicGitHubRelease([hashtable]$Context, [hashtable]$Repo, [System.Collections.IDictionary]$Bundle, [string]$Commit, [string]$Notes) {
    $gh = Get-MusicToolPath $Context.Config.Git.GitHubCommand 'GitHub CLI'
    $tag = "v$($Bundle.version)"
    $base = @('-R', $Repo.Name)
    if (-not $Commit) {
        $state = Invoke-MusicNative $Repo.Tool ($Repo.Args + @('status', '--porcelain')) '检查 Git 工作副本' -Quiet
        if ($state) { throw "$($Bundle.platform) 工作副本存在未提交修改。请先选择 GitHub 源码提交或提供与构建快照一致的提交。" }
        Assert-MusicGitSnapshot @{ Root = $Repo.Checkout; Platform = $Bundle.platform } $Bundle.source
        $Commit = (Invoke-MusicNative $Repo.Tool ($Repo.Args + @('rev-parse', 'HEAD')) '读取已核对提交' -Quiet).Trim()
        $remoteSha = Invoke-MusicGitHubRead $Context @('api', "repos/$($Repo.Name)/commits/$Commit", '-q', '.sha') '核对 GitHub 上的源码提交'
        if ($remoteSha.Trim() -ne $Commit) { throw 'GitHub 上找不到与安装包一致的提交。' }
    }
    $refs = Invoke-MusicNative $Repo.Tool ($Repo.Args + @('ls-remote', 'origin', "refs/tags/$tag", "refs/tags/$tag^{}")) '核对版本标签' -Quiet
    if ($refs) {
        $existing = ($refs -split '\r?\n' | Select-Object -Last 1) -split '\s+'
        $Commit = Resolve-MusicReleaseTagCommit $Context $Repo $tag $existing[0] $Commit
    } else {
        $null = Invoke-MusicNative $Repo.Tool ($Repo.Args + @('push', 'origin', "${Commit}:refs/tags/$tag")) '推送版本标签' -Quiet
    }
    # 先成功读取列表，再判断标签是否存在。网络/权限失败不能当成“尚未创建”。
    $tags = Invoke-MusicGitHubRead $Context @('api', "repos/$($Repo.Name)/releases?per_page=100", '--paginate', '--jq', '.[].tag_name') '查询 GitHub Release 列表'
    if ($tag -cnotin @($tags -split '\r?\n')) {
        $notesPath = Join-Path $Context.Work "$($Bundle.platform)-release-notes.md"
        Write-MusicFile $notesPath $Notes
        $null = Invoke-MusicNative $gh (@('release', 'create', $tag, '--draft', '--verify-tag', '--title', "VisonCube Music $($Bundle.platform) $tag", '--notes-file', $notesPath) + $base) '创建 GitHub Release 草稿' -Quiet
    }
    $raw = Invoke-MusicGitHubRead $Context (@('release', 'view', $tag, '--json', 'isDraft,assets') + $base) '读取 GitHub Release'
    $release = $raw | ConvertFrom-Json -AsHashtable
    $folder = Join-Path $Context.Work "$($Bundle.platform)-github-verify"
    [void][IO.Directory]::CreateDirectory($folder)
    foreach ($asset in $Bundle.assets) {
        $found = @($release.assets | Where-Object { $_.name -ceq $asset.name })
        if (-not $found.Count) {
            if (-not $release.isDraft) { throw "正式 GitHub Release 缺少 $($asset.name)。请用新版本发布。" }
            $from = Join-Path $Bundle.folder $asset.name
            if ((Get-MusicHash $from) -ne $asset.sha256) { throw "GitHub 上传前文件发生变化 $($asset.name)" }
            $null = Invoke-MusicNative $gh (@('release', 'upload', $tag, $from) + $base) "上传 GitHub 附件 $($asset.name)" -Quiet
        }
        $null = Invoke-MusicNative $gh (@('release', 'download', $tag, '--pattern', $asset.name, '--dir', $folder) + $base) "验证 GitHub 附件 $($asset.name)" -Quiet
        if ((Get-MusicHash (Join-Path $folder $asset.name)) -ne $asset.sha256) { throw "GitHub 上已有同名不同内容的文件 $($asset.name)" }
    }
    @{ Tool = $gh; Args = $base; Tag = $tag; Draft = $release.isDraft }
}

function New-MusicLiveJob([hashtable]$Context, [object[]]$Bundles, [hashtable]$Notes) {
    $updates = @{}
    foreach ($bundle in $Bundles) {
        $asset = $bundle.assets | Where-Object { $_.name -ceq $bundle.primary } | Select-Object -First 1
        $suffix = '/' + $bundle.cosPath
        if (-not $bundle.publicUrl.EndsWith($suffix, [StringComparison]::Ordinal)) { throw '发布下载目录与 COS 相对路径不一致。' }
        $downloadBase = $bundle.publicUrl.Substring(0, $bundle.publicUrl.Length - $suffix.Length)
        $null = Get-MusicHttpsUrl $downloadBase
        $change = @{
            version = $bundle.version; display_version = $bundle.version; file_name = $asset.name
            download_url = "$($bundle.publicUrl)/$($asset.name)"; sha256 = $asset.sha256
            asset_path = "$($bundle.cosPath)/$($asset.name)"; changelog = $Notes[$bundle.platform]
            download_base = $downloadBase
            published_at = [DateTimeOffset]::UtcNow.ToString('o')
        }
        if ($bundle.platform -eq 'Windows') {
            $change.feed_path = $bundle.cosPath
            $change.feed_url = "$($bundle.publicUrl)/"
        }
        $updates[$script:ClientIds[$bundle.platform]] = $change
    }
    @{
        operation = 'read'; kind = 'release'; run = $Context.Id; path = $Context.Config.Server.CatalogPath
        entriesKey = $Context.Config.Server.CatalogEntriesKey; clients = @($updates.Keys); updates = $updates
    }
}

function Get-MusicReleaseIssues([hashtable]$Config, [string[]]$Platforms, [string[]]$Channels) {
    if ('Git' -in $Channels -or 'GitHubRelease' -in $Channels) {
        foreach ($platform in $Platforms) {
            try { $null = Get-MusicGitRepo $Config $platform }
            catch { "$platform 源码发布 $(Get-MusicErrorMessage $_)" }
        }
    }
    if ('GitHubRelease' -in $Channels) {
        try { $null = Get-MusicToolPath $Config.Git.GitHubCommand 'GitHub CLI（gh）' }
        catch { "GitHub Release $(Get-MusicErrorMessage $_) 可在 Git.GitHubCommand 填完整路径。" }
    }
    if ('COS' -in $Channels) {
        try { $null = Get-MusicToolPath $Config.Cos.Command '腾讯云 COSCLI' }
        catch { "COS 上传 $(Get-MusicErrorMessage $_) 可在 Cos.Command 填完整路径。" }
        if (-not $Config.Cos.BucketAlias) { 'COS 上传尚未填写 Cos.BucketAlias，请填现有 COSCLI 配置中的存储桶别名。' }
        else {
            try { $null = Get-MusicSafeName $Config.Cos.BucketAlias }
            catch { 'Cos.BucketAlias 格式无效，请填写存储桶别名。' }
        }
        if ($Config.Cos.ConfigPath -and -not (Test-Path -LiteralPath $Config.Cos.ConfigPath -PathType Leaf)) {
            '找不到 Cos.ConfigPath 指定的 COSCLI 配置文件。'
        }
    }
    if ('Live' -in $Channels) {
        try { $null = Get-MusicToolPath $Config.Server.SshCommand 'OpenSSH' }
        catch { "官网和软件更新 $(Get-MusicErrorMessage $_)" }
        if ($Config.Server.Target -notmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9_.-]*$') {
            '请填写 Server.Target，使用已有 SSH 主机别名或 user@host。'
        }
        if (-not $Config.Server.CatalogPath) { '请填写 Server.CatalogPath，指定实际生效的发布清单路径。' }
        if ($Config.Server.SshConfig -and -not (Test-Path -LiteralPath $Config.Server.SshConfig -PathType Leaf)) {
            '找不到 Server.SshConfig 指定的 SSH 配置文件。'
        }
    }
}

function Publish-MusicVersion([hashtable]$Context, [object[]]$Projects, [object[]]$Bundles, [string[]]$Channels, [hashtable]$Notes) {
    if ('Live' -in $Channels) {
        foreach ($bundle in $Bundles | Where-Object platform -eq 'Android') {
            $codes = $bundle['apkVersionCodes']
            if (-not $codes -or -not $codes['universal']) { throw 'Android 更新发布缺少已核验的 APK 版本码，请重新核验安装包。' }
            $baseCode = [int]$bundle.project.VersionCode
            if ($codes.universal -lt ($baseCode * 1000 + 5)) {
                throw "Android 通用包 versionCode=$($codes.universal) 无法覆盖旧版架构包。请使用修正版本码规则的新安装包；本次尚未上传或切换更新。"
            }
        }
    }
    $gitRepos = @{}
    if ('Git' -in $Channels -or 'GitHubRelease' -in $Channels) {
        foreach ($project in $Projects) {
            $gitRepos[$project.Platform] = Get-MusicGitRepo $Context.Config $project.Platform
            $bundle = $Bundles | Where-Object { $_.platform -eq $project.Platform } | Select-Object -First 1
            if (-not $bundle) { throw "$($project.Platform) 缺少可核对的安装包与构建记录。" }
            Assert-MusicGitSnapshot $project $bundle.source
        }
    }
    if ('GitHubRelease' -in $Channels) {
        foreach ($repo in $gitRepos.Values) {
            Invoke-MusicStep $Context "核对 GitHub Release 写入权限 $($repo.Name)" {
                $permission = Invoke-MusicGitHubRead $Context @('api', "repos/$($repo.Name)", '--jq', '.permissions.push') '读取 GitHub 仓库写入权限'
                if ($permission.Trim() -cne 'true') { throw "GitHub 当前登录账号没有 $($repo.Name) 的写入权限。请切换到拥有该仓库写入权限的 gh 账号。" }
            }
        }
    }
    if ('Git' -in $Channels) {
        foreach ($repo in $gitRepos.Values) {
            Invoke-MusicStep $Context "核对 Git 候选分支推送权限 $($repo.Name)" {
                # 仅检查 Git 自己的认证和推送入口，不创建远程分支。
                $null = Invoke-MusicNative $repo.Tool ($repo.Args + @('-c', 'credential.interactive=false', 'push', '--dry-run', 'origin', "HEAD:refs/heads/candidate/music-preflight-$($Context.Id)")) '检查 GitHub 候选推送（不写入远程）' -Quiet
            }
        }
    }
    if ('Live' -in $Channels) {
        $live = New-MusicLiveJob $Context $Bundles $Notes
        $current = Invoke-MusicStep $Context '读取线上 Music 发布清单' { Invoke-MusicSshJob $Context.Config $live }
        $live.expected = $current.expected
        foreach ($id in $live.clients) {
            $previous = $current.records[$id]
            $target = $live.updates[$id]
            if ([version]$previous.version -gt [version]$target.version -or
                ($previous.version -eq $target.version -and $previous['sha256'] -ne $target.sha256)) {
                throw "$id 版本降级或同版本哈希不一致。"
            }
        }
    }
    if ('COS' -in $Channels) {
        Invoke-MusicStep $Context '上传和核验 COS 文件' { Publish-MusicCos $Context $Bundles }
    } elseif ('Live' -in $Channels) {
        Invoke-MusicStep $Context '校验先前上传的 COS 文件' {
            foreach ($bundle in $Bundles) {
                foreach ($asset in $bundle.assets) {
                    $null = Test-MusicPublicAsset $Context ([uri]"$($bundle.publicUrl)/$($asset.name)") $asset -Range:($asset.name -match '\.(exe|apk)$')
                }
            }
        }
    }
    $commits = @{}
    if ('Git' -in $Channels) {
        foreach ($project in $Projects) {
            $bundle = $Bundles | Where-Object { $_.platform -eq $project.Platform } | Select-Object -First 1
            $commits[$project.Platform] = Invoke-MusicStep $Context "$($project.Platform) GitHub 源码提交" {
                Publish-MusicGit $Context $gitRepos[$project.Platform] $project $bundle.source
            }
        }
    }
    $drafts = @()
    if ('GitHubRelease' -in $Channels) {
        $drafts = @(
            foreach ($bundle in $Bundles) {
                Invoke-MusicStep $Context "$($bundle.platform) 准备 GitHub Release" {
                    Prepare-MusicGitHubRelease $Context $gitRepos[$bundle.platform] $bundle $commits[$bundle.platform] $Notes[$bundle.platform]
                }
            }
        )
    }
    if ('Live' -in $Channels) {
        Invoke-MusicStep $Context '使官网和软件内更新生效' {
            Invoke-MusicManifestActivation $Context $live { param($result) Test-MusicLiveRelease $Context $live.updates $Bundles }
        }
    }
    foreach ($draft in $drafts) {
        if (-not $draft.Draft) {
            Write-MusicStatus $Context '跳过' "GitHub Release $($draft.Tag)" '已有对应版本，附件已核对。'
            continue
        }
        Invoke-MusicStep $Context "发布 GitHub Release $($draft.Tag)" {
            $null = Invoke-MusicNative $draft.Tool (@('release', 'edit', $draft.Tag, '--draft=false', '--verify-tag') + $draft.Args) '发布草稿' -Quiet
            $release = Invoke-MusicNative $draft.Tool (@('release', 'view', $draft.Tag, '--json', 'isDraft,tagName') + $draft.Args) '核对正式 Release' -Quiet | ConvertFrom-Json -AsHashtable
            if ($release.isDraft -or $release.tagName -ne $draft.Tag) { throw 'GitHub Release 还未生效。' }
        }
    }
}

