function Select-MusicPlatforms([string[]]$Available) {
    if ($Available.Count -eq 1) { return $Available[0] }
    $choice = Read-MusicChoice '选择平台' @('1  Windows', '2  Android', '3  Windows 和 Android', '0  取消') '选择（回车选择 Windows 和 Android）'
    switch ($choice) {
        '1' { 'Windows' }
        '2' { 'Android' }
        { $_ -in '', '3' } { 'Windows'; 'Android' }
        '0' { return }
        default { throw '请输入 1、2、3 或 0。' }
    }
}

$script:MusicChannels = [ordered]@{
    COS = '上传 COS'
    Live = '官网和软件内更新'
    Git = 'GitHub 源码候选'
    GitHubRelease = 'GitHub Release'
}

function Select-MusicChannels {
    $choice = Read-MusicChoice '选择发布方式' @('1  全部渠道', '2  自选渠道', '0  跳过发布') '选择（回车跳过）'
    switch ($choice) {
        '1' { return $script:MusicChannels.Keys }
        '2' {
            $values = Read-MusicChoice '选择发布渠道' @(
                '1  上传 COS', '2  官网和软件内更新', '3  GitHub 源码候选', '4  GitHub Release'
            ) '输入渠道编号（多个用逗号分隔）'
            if (-not $values) { return }
            $mapping = @{ '1' = 'COS'; '2' = 'Live'; '3' = 'Git'; '4' = 'GitHubRelease' }
            foreach ($value in ($values -split '[,，]')) {
                if (-not $mapping.ContainsKey($value.Trim())) { throw '发布渠道编号无效。' }
                $mapping[$value.Trim()]
            }
        }
        { $_ -in '', '0' } { return }
        default { throw '请输入 1、2 或 0。' }
    }
}

function Select-MusicYes([string]$Prompt) {
    Write-Host ''
    $value = (Read-Host "  $Prompt [y/N]").Trim()
    $value -in 'y', 'yes', '是'
}

function Read-MusicMenuPath([string]$Prompt) {
    ([string](Read-Host $Prompt)).Trim().Trim('"')
}

function Read-MusicNotesFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction SilentlyContinue)) { throw "找不到发布说明文件 $Path。" }
    ([string](Get-Content -LiteralPath $Path -Raw)).Trim()
}

function Read-MusicReleaseNotes {
    $choice = Read-MusicChoice '发布说明' @('1  在终端输入多行说明', '2  读取说明文件') '选择（回车沿用已有说明）'
    switch ($choice) {
        '1' {
            Write-Host '直接输入说明。可以换行，单独一行输入 . 完成。'
            $lines = [Collections.Generic.List[string]]::new()
            while ($true) {
                $line = Read-Host
                if ($null -eq $line -or $line -ceq '.') { break }
                $lines.Add($line)
            }
            return ($lines.ToArray() -join "`n").Trim()
        }
        '2' {
            $notesPath = Read-MusicMenuPath '输入 UTF-8 发布说明文件路径'
            if ($notesPath) { return Read-MusicNotesFile $notesPath }
        }
        { $_ -in '', '0' } { return }
        default { throw '请选择 1、2 或直接回车。' }
    }
}

function Select-MusicReadyBuildPlatforms([hashtable]$Context, [string[]]$Platforms, [bool]$Interactive, [bool]$Preview) {
    $config = $Context.Config
    if ('Android' -notin $Platforms) { return $Platforms }
    while ($issue = Get-MusicAndroidSigningIssue $config) {
        if ($Preview) { Write-Host "[待配置] $issue"; return $Platforms }
        if (-not $Interactive) { throw $issue }
        Write-Host "[待配置] $issue"
        $canBuildWindows = 'Windows' -in $Platforms
        $options = @(
            if ($canBuildWindows) { '1  本次只打包 Windows' }
            '2  填写本次签名目录'
            '3  打开本地配置'
            '0  取消'
        )
        switch (Read-MusicChoice 'Android 签名配置' $options '选择（回车取消）') {
            '1' { if ($canBuildWindows) { Write-MusicStatus $Context '跳过' 'Android 打包' '本次选择 Windows。'; return 'Windows' } }
            '2' {
                $path = Read-MusicMenuPath '输入或拖入含 keystore.properties 的原签名目录'
                if ($path) { $config.Android.SigningDirectory = Resolve-MusicPath (Get-Location).Path $path }
            }
            '3' { Invoke-MusicSettings $config.ConfigFile $false $true; Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $config.ConfigFile + '"'); return }
            { $_ -in '', '0' } { return }
            default { Write-Host '请选择上方可用选项。' }
        }
    }
    $Platforms
}

function Select-MusicBuildSetup([hashtable]$Context, [string[]]$Platforms, [string]$Version, [int]$VersionCode) {
    $config = $Context.Config
    while ($true) {
        $mode = if ($Version) { 'Package' } else { 'Keep' }
        $plan = @(Get-MusicVersionPlan $config $Platforms $Version $mode $VersionCode)
        Write-MusicSection '本次打包信息'
        Show-MusicVersionPlan '打包版本' $plan
        foreach ($project in $plan) { Write-Host "$($project.Platform) 源码目录 $($project.Root)" }
        Write-Host "安装包将输出到 $(Join-Path $config.ArtifactRoot $Context.Id)"
        $choice = Read-MusicChoice '打包操作' @(
            '1  开始打包', '2  修改版本号', '3  选择源码快照', '4  修改输出目录', '0  取消'
        ) '选择（回车开始打包）'
        switch ($choice) {
            { $_ -in '', '1' } { return @{ Version = $Version; VersionCode = $VersionCode } }
            '2' {
                $Version = (Read-Host '输入版本号，直接回车使用工程版本').Trim()
                $VersionCode = if ('Android' -in $Platforms) { Read-MusicVersionCode } else { 0 }
            }
            '3' {
                $source = Read-MusicMenuPath '输入源码快照目录，直接回车保留当前选择'
                if ($source) { Set-MusicBuildSources $config $Platforms $source; $Version = ''; $VersionCode = 0 }
            }
            '4' {
                $directory = Read-MusicMenuPath '输入输出目录，直接回车保留当前路径'
                if ($directory) { $config.ArtifactRoot = Resolve-MusicPath (Get-Location).Path $directory }
            }
            '0' { return }
            default { Write-Host '请输入 0 至 4。' }
        }
    }
}

function Select-MusicVersionMode {
    $choice = Read-MusicChoice '版本操作' @('1  升版', '2  降版', '3  沿用当前版本', '0  取消') '选择（回车沿用当前版本）'
    switch ($choice) {
        '1' { 'Upgrade' }
        '2' { 'Downgrade' }
        { $_ -in '', '3' } { 'Keep' }
        '0' { 'Cancel' }
        default { throw '请输入 1、2、3 或 0。' }
    }
}

function Read-MusicVersionCode {
    $value = (Read-Host '输入 Android 基础 versionCode，直接回车使用自动值').Trim()
    if (-not $value) { return 0 }
    $code = 0
    if (-not [int]::TryParse($value, [ref]$code) -or $code -lt 1 -or $code -gt 2099999) {
        throw 'Android 基础 versionCode 应为 1 到 2099999 之间的整数。'
    }
    $code
}

function Select-MusicPackageSource([bool]$IncludeExistingSource) {
    $options = @(
        '1  打包选中的工程版本'
        '2  在打包副本中指定版本号'
        if ($IncludeExistingSource) { '3  使用已有源码快照' }
        '0  取消'
    )
    switch (Read-MusicChoice '打包版本' $options '选择（回车使用工程版本）') {
        { $_ -in '', '1' } { 'Current' }
        '2' { 'Custom' }
        '3' { if (-not $IncludeExistingSource) { throw '可在第 02 个脚本选择历史源码。' }; 'Snapshot' }
        '0' { 'Cancel' }
        default { throw '请输入显示的菜单编号。' }
    }
}

function Select-MusicArtifactDirectory([hashtable]$Config, [string[]]$Platforms) {
    $catalog = @(
        if (Test-Path -LiteralPath $Config.ArtifactRoot -PathType Container) {
            Get-ChildItem -LiteralPath $Config.ArtifactRoot -Directory |
                Sort-Object LastWriteTime -Descending | ForEach-Object {
                    $path = Join-Path $_.FullName '构建记录.json'
                    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
                    try { $record = Read-MusicJson $path } catch { return }
                    if ($record -isnot [System.Collections.IDictionary] -or $record['platforms'] -isnot [System.Collections.IDictionary]) { return }
                    $versions = [ordered]@{}
                    foreach ($platform in $Platforms) {
                        $item = $record['platforms'][$platform]
                        if ($item -is [System.Collections.IDictionary] -and $item['version']) {
                            $versions[$platform] = [string]$item['version']
                        }
                    }
                    if ($versions.Count -eq $Platforms.Count) {
                        $summary = $versions.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value)" }
                        @{ Path = $_.FullName; Name = $_.Name; Versions = $versions; Summary = $summary -join ' / ' }
                    }
                }
        }
    )
    $candidates = @($catalog | Select-Object -First 8)
    Write-Host "安装包目录 $($Config.ArtifactRoot)"
    while ($true) {
        $options = @(
            if (-not $candidates.Count) { '当前目录没有符合所选平台的构建批次。' }
            for ($index = 0; $index -lt $candidates.Count; $index++) {
                "$($index + 1)  $($candidates[$index].Summary)  $($candidates[$index].Name)"
            }
        )
        $choice = (Read-MusicChoice '选择已有安装包' $options '输入编号、版本号或安装包目录（回车取消）').Trim('"')
        if (-not $choice -or $choice -eq '0') { return }
        if ($choice -match '^\d+$') {
            $number = 0
            if ([int]::TryParse($choice, [ref]$number) -and $number -ge 1 -and $number -le $candidates.Count) {
                return $candidates[$number - 1].Path
            }
            Write-Host '[未找到] 请输入列表中的编号，也可输入版本号或目录。'
            continue
        }
        if ($choice -match '^\d+\.\d+\.\d+$') {
            $matchingCandidates = @($catalog | Where-Object {
                @($_.Versions.Values | Where-Object { $_ -cne $choice }).Count -eq 0
            })
            if ($matchingCandidates.Count -eq 1) { return $matchingCandidates[0].Path }
            if ($matchingCandidates.Count -gt 1) {
                $candidates = $matchingCandidates
                Write-Host "找到 $($matchingCandidates.Count) 个 $choice 的构建批次，请输入对应编号。"
            } else {
                Write-Host "[未找到] 当前安装包目录没有 $($Platforms -join ' 和 ') 的 $choice 构建批次。可选其他版本或输入安装包目录。"
            }
            continue
        }
        $directory = Get-MusicLocalDirectory $choice
        if ($directory) { return $directory }
        Write-Host "[未找到] 安装包目录 $choice。请核对路径，或输入版本号。"
    }
}

function Show-MusicVersionPlan([string]$Label, [object[]]$Projects) {
    foreach ($project in $Projects) {
        $target = $project['Target'] ?? $project.Version
        $transition = if ($target -ne $project.Version) { "$($project.Version) → $target" } else { $target }
        $labelCode = if ($project.Platform -eq 'Android') {
            $targetCode = $project['TargetCode'] ?? $project.VersionCode
            if ($targetCode -ne $project.VersionCode) { "  versionCode $($project.VersionCode) → $targetCode" }
            else { "  versionCode $targetCode" }
        }
        Write-Host "$Label $($project.Platform) $transition$labelCode"
    }
}

function Open-MusicRun([hashtable]$Context) {
    [void][IO.Directory]::CreateDirectory($Context.Work)
    $Context.Log = Join-Path $Context.Work '运行记录.json'
    Write-MusicSection '执行记录'
    Write-MusicStatus $Context '开始' "批次 $($Context.Id)" "执行记录 $($Context.Log)"
}

function Invoke-MusicTool {
    param(
        [Parameter(Mandatory)][ValidateSet('Settings', 'Version', 'Build', 'Release', 'Sources', 'All')][string]$Action,
        [string]$ConfigPath,
        [ValidateSet('Windows', 'Android')][string[]]$Platforms,
        [ValidateSet('All', 'COS', 'Live', 'Git', 'GitHubRelease')][string[]]$Channels,
        [string]$Version, [string]$PackageVersion, [ValidateRange(0, 2099999)][int]$VersionCode,
        [string]$NotesFile, [string]$ExistingArtifacts, [string]$ChangesPath,
        [string]$SourceRoot, [string]$OutputDirectory, [string]$SigningDirectory,
        [switch]$KeepVersion, [switch]$Downgrade, [switch]$SkipBuild, [switch]$List, [switch]$WhatIf, [switch]$Apply
    )
    $context = $null
    $networkEnvironment = @{}
    try {
        if ($WhatIf -and $Apply) { throw '请选择预演或执行其中一种方式。' }
        $entryTitles = @{
            Settings = '00 配置发布工具'
            Version = '01 工程版本管理'
            Build = '02 安装包打包'
            Release = '03 版本发布'
            Sources = '04 托管订阅源管理'
            All = '05 一键更新并发布'
        }
        Write-MusicBanner $entryTitles[$Action]
        if ($Action -eq 'Settings') { Invoke-MusicSettings $ConfigPath $WhatIf.IsPresent $Apply.IsPresent; return 0 }
        if ($KeepVersion -and ($Version -or $Downgrade)) { throw '沿用当前版本时请去掉 -Version 和 -Downgrade。' }
        $config = Get-MusicConfig $ConfigPath
        if ($config.Network.ProxyUrl) {
            $proxy = $null
            if (-not [uri]::TryCreate($config.Network.ProxyUrl, [UriKind]::Absolute, [ref]$proxy) -or
                $proxy.Scheme -notin 'http', 'https', 'socks5', 'socks5h' -or -not $proxy.Host) {
                throw 'Network.ProxyUrl 需要填写有效的 HTTP、HTTPS 或 SOCKS5 代理地址。'
            }
            foreach ($name in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY') {
                $networkEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                $value = if ($name -eq 'NO_PROXY') { '127.0.0.1,localhost,::1' } else { $config.Network.ProxyUrl }
                [Environment]::SetEnvironmentVariable($name, $value, 'Process')
            }
        }
        if ($SigningDirectory) { $config.Android.SigningDirectory = Resolve-MusicPath (Get-Location).Path $SigningDirectory }
        $id = 'music-' + [DateTimeOffset]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $context = @{ Config = $config; Id = $id; Work = Join-Path $config.WorkRoot $id; Log = ''; Steps = [Collections.Generic.List[object]]::new() }
        if ($Action -eq 'Sources') {
            if ($List -and ($ChangesPath -or $Apply)) { throw '查看当前订阅源请单独使用 -List。' }
            Invoke-MusicSubscription $context $ChangesPath $WhatIf.IsPresent $Apply.IsPresent $List.IsPresent
            return 0
        }
        $interactive = -not ($WhatIf -or $Apply)
        if (-not $Platforms) {
            $available = @(Get-MusicAvailablePlatforms $config)
            if (-not $available.Count) { throw '找不到 Windows 或 Android 工程。请在 00 配置 MusicRoot，或指定平台和源码目录。' }
            $Platforms = if ($interactive) { @(Select-MusicPlatforms $available) } else { $available }
        }
        $Platforms = @($Platforms | Select-Object -Unique)
        if (-not $Platforms.Count) { Write-MusicStatus $context '跳过' '平台选择' '已取消。'; return 0 }
        if ($VersionCode -and 'Android' -notin $Platforms) { throw '请先选择 Android 再填写基础版本码。' }
        if ($SourceRoot) { Set-MusicBuildSources $config $Platforms $SourceRoot }
        if ($Action -eq 'Build') {
            $Platforms = @(Select-MusicReadyBuildPlatforms $context $Platforms $interactive $WhatIf.IsPresent)
            if (-not $Platforms.Count) { Write-MusicStatus $context '跳过' '打包' '已取消。'; return 0 }
            if ('Android' -notin $Platforms) { $VersionCode = 0 }
        }
        $original = @($Platforms | ForEach-Object { Get-MusicProject $config $_ })
        Show-MusicVersionPlan '当前工程' $original

        $localPlan = @()
        $mode = 'Keep'
        if ($Action -in 'Version', 'All') {
            $mode = if ($KeepVersion) { 'Keep' } elseif ($Downgrade) { 'Downgrade' }
                elseif ($Version -or -not $interactive) { 'Upgrade' } else { Select-MusicVersionMode }
            if ($mode -eq 'Cancel') { Write-MusicStatus $context '跳过' '版本操作' '已取消。'; return 0 }
            if ($mode -eq 'Upgrade' -and -not $Version -and $interactive) {
                $Version = (Read-Host '输入目标版本号，直接回车递增补丁号').Trim()
            }
            if ($mode -eq 'Downgrade' -and -not $Version -and $interactive) {
                $Version = (Read-Host '输入要降到的版本号').Trim()
            }
            if ($interactive -and 'Android' -in $Platforms -and $mode -ne 'Keep' -and -not $VersionCode) {
                $codeChoice = Read-MusicVersionCode
                if ($codeChoice) { $VersionCode = $codeChoice }
            }
            $localCode = if ($mode -eq 'Keep' -and $Action -eq 'All') { 0 } else { $VersionCode }
            $localPlan = @(Get-MusicVersionPlan $config $Platforms $Version $mode $localCode)
        }

        if ($interactive -and $Action -eq 'All' -and -not ($SkipBuild -or $ExistingArtifacts -or $PackageVersion)) {
            $SkipBuild = -not (Select-MusicYes '是否打包安装包')
        }
        if ($Action -eq 'All' -and $ExistingArtifacts) { $SkipBuild = $true }
        $buildStep = $Action -eq 'Build' -or ($Action -eq 'All' -and -not $SkipBuild)
        if ($Action -eq 'Build') { $PackageVersion = $Version }
        if ($Action -eq 'All' -and $buildStep) {
            $ready = @(Select-MusicReadyBuildPlatforms $context $Platforms $interactive $WhatIf.IsPresent)
            if (-not $ready.Count) { Write-MusicStatus $context '跳过' '打包' '已取消。'; return 0 }
            if ($ready.Count -ne $Platforms.Count) {
                $Platforms = $ready
                $original = @($original | Where-Object Platform -in $Platforms)
                $localPlan = @($localPlan | Where-Object Platform -in $Platforms)
                if ('Android' -notin $Platforms) { $VersionCode = 0 }
            }
        }
        if ($PackageVersion -and -not $buildStep) { throw '指定打包版本后需要执行打包。' }
        if ($PackageVersion -and $mode -ne 'Keep') { throw '一键流程已选择修改工程版本，请直接打包该版本。若只需为安装包指定版本，请沿用工程版本。' }
        if ($OutputDirectory) { $config.ArtifactRoot = Resolve-MusicPath (Get-Location).Path $OutputDirectory }
        $buildReviewed = $false
        if ($Action -eq 'Build' -and $interactive) {
            $selection = Select-MusicBuildSetup $context $Platforms $PackageVersion $VersionCode
            if (-not $selection) { Write-MusicStatus $context '跳过' '打包' '已取消。'; return 0 }
            $PackageVersion = $selection.Version
            $VersionCode = $selection.VersionCode
            $buildReviewed = $true
        }
        if ($Action -eq 'All' -and $buildStep -and $interactive -and $mode -eq 'Keep' -and -not ($PackageVersion -or $SourceRoot)) {
            switch (Select-MusicPackageSource $false) {
                'Custom' {
                    $PackageVersion = (Read-Host '输入要打包的版本号').Trim()
                    if (-not $PackageVersion) { throw '请填写要打包的版本号。' }
                }
                'Snapshot' {
                    $SourceRoot = Read-MusicMenuPath '输入所选平台的源码目录，或包含 Windows 和 Android 的目录'
                    if (-not $SourceRoot) { throw '请填写源码快照路径。' }
                    Set-MusicBuildSources $config $Platforms $SourceRoot
                }
                'Cancel' { Write-MusicStatus $context '跳过' '打包' '已取消。'; return 0 }
            }
            if ($PackageVersion -and 'Android' -in $Platforms -and -not $VersionCode) {
                $codeChoice = Read-MusicVersionCode
                if ($codeChoice) { $VersionCode = $codeChoice }
            }
        }
        if ($Action -eq 'All' -and $buildStep -and $interactive -and -not $OutputDirectory) {
            $OutputDirectory = Read-MusicMenuPath "输入打包输出目录，直接回车用 $($config.ArtifactRoot)"
            if ($OutputDirectory) { $config.ArtifactRoot = Resolve-MusicPath (Get-Location).Path $OutputDirectory }
        }

        if ($interactive -and $Action -in 'Release', 'All' -and -not $PSBoundParameters.ContainsKey('Channels')) { $Channels = @(Select-MusicChannels) }
        if ('All' -in $Channels) { $Channels = @($script:MusicChannels.Keys) }
        else { $Channels = @($Channels | Select-Object -Unique) }
        if ($Action -eq 'Release' -and -not $Channels.Count) {
            Write-MusicStatus $context '跳过' '发布' '没有选中发布渠道。'
            return 0
        }
        $needsArtifacts = $Channels.Count -gt 0
        $writeVersion = $Action -eq 'Version' -or ($Action -eq 'All' -and $mode -ne 'Keep')
        $packPlan = @(
            if ($buildStep) {
                if ($mode -ne 'Keep') { $localPlan }
                elseif ($PackageVersion) { Get-MusicVersionPlan $config $Platforms $PackageVersion 'Package' $VersionCode }
                else { Get-MusicVersionPlan $config $Platforms '' 'Keep' $VersionCode }
            }
        )
        $bundles = @()
        if ($needsArtifacts -and -not $buildStep) {
            if (-not $ExistingArtifacts -and $interactive) {
                $ExistingArtifacts = Select-MusicArtifactDirectory $config $Platforms
                if (-not $ExistingArtifacts) { Write-MusicStatus $context '跳过' '安装包选择' '已取消。'; return 0 }
            }
            if ($ExistingArtifacts -or -not $WhatIf) {
                $expectedVersion = if ($Action -eq 'Release') { $Version }
                $expectedCode = if ($Action -eq 'Release') { $VersionCode } else { 0 }
                $bundles = @(Invoke-MusicStep $context '核验已有安装包' {
                    Get-MusicReleaseBundles $config $original $ExistingArtifacts -UseRecordedVersion -ExpectedVersion $expectedVersion -ExpectedCode $expectedCode
                })
            } else { Write-Host '执行时需要 -ExistingArtifacts 指定安装包目录。' }
        }
        $releaseProjects = if ($buildStep) { $packPlan }
            elseif ($bundles.Count) { @($bundles | ForEach-Object { $_.project }) }
            elseif ($Action -eq 'Release' -and $Version) { @(Get-MusicVersionPlan $config $Platforms $Version 'Package' $VersionCode) }
            else { $original }
        if ($needsArtifacts) {
            Write-MusicSection '发布环境检查'
            $issues = @(Get-MusicReleaseIssues $config $Platforms $Channels)
            if ($issues.Count) {
                foreach ($issue in $issues) { Write-Host "[待配置] $issue" }
                Write-Host "本机配置 $($config.ConfigFile)"
                if (-not $WhatIf) { throw '发布环境检查未通过。请补齐上述项目，或重新运行并选择已配置的发布渠道。' }
            } else { Write-Host '[已就绪] 所选渠道的本机工具和配置检查通过。远端连接和写入权限将在上传前检查。' }
        }
        $releaseNotesNeeded = 'Live' -in $Channels -or 'GitHubRelease' -in $Channels
        $body = if ($NotesFile) { Read-MusicNotesFile $NotesFile }
        if ($interactive -and -not $NotesFile -and $Action -eq 'Version') {
            $body = Read-MusicReleaseNotes
        } elseif ($interactive -and -not $NotesFile -and ($writeVersion -or $releaseNotesNeeded)) {
            $noteProjects = if ($releaseNotesNeeded) { $releaseProjects } else { $localPlan }
            foreach ($project in $noteProjects) {
                $target = $project['Target'] ?? $project.Version
                if (-not (Get-MusicNotes (Join-Path $project.Root 'publish/changeLog.md') $target) -and
                    -not (Get-MusicNotes (Join-Path $project.Root 'CHANGELOG.md') $target)) {
                    Write-Host "$target 需要对应的发布说明。"
                    $body = Read-MusicReleaseNotes
                    break
                }
            }
        }

        if (-not $buildReviewed) { Write-MusicSection '执行计划' }
        $modeLabel = @{ Upgrade = '升版'; Downgrade = '降版'; Keep = '沿用当前版本' }
        if ($writeVersion -or $Action -eq 'All') { Show-MusicVersionPlan "工程版本计划 $($modeLabel[$mode])" $localPlan }
        if ($body) { Write-Host "发布说明`n$body" }
        if ($Action -eq 'All' -or $WhatIf) {
            $buildLabel = if ($buildStep) { '是' } else { '跳过' }
            Write-Host "计划打包 $buildLabel"
        }
        if ($buildStep -and -not $buildReviewed) {
            Show-MusicVersionPlan '打包版本' $packPlan
            foreach ($project in $packPlan) { Write-Host "$($project.Platform) 源码目录 $($project.Root)" }
            Write-Host "安装包将输出到 $(Join-Path $config.ArtifactRoot $id)"
        }
        $published = if ($Channels.Count) { ($Channels | ForEach-Object { $script:MusicChannels[$_] }) -join '、' } else { '跳过' }
        if ($Action -in 'Release', 'All' -or $WhatIf) { Write-Host "发布渠道 $published" }
        if ($needsArtifacts) {
            Show-MusicVersionPlan '发布版本' $releaseProjects
            if ($bundles.Count) {
                foreach ($bundle in $bundles) {
                    Write-Host "  $($bundle.platform) 产物 $($bundle.folder)"
                    if ('COS' -in $Channels -or 'Live' -in $Channels) { Write-Host "  下载目录 $($bundle.publicUrl)" }
                }
            }
            foreach ($project in $releaseProjects) {
                $target = $project['Target'] ?? $project.Version
                if ('Git' -in $Channels -or 'GitHubRelease' -in $Channels) { Write-Host "  GitHub $($config.Git[$project.Platform].Repository)" }
                if ('Git' -in $Channels) { Write-Host "  候选分支 candidate/music-$target-$id" }
                if ('COS' -in $Channels -and -not $bundles.Count) { Write-Host "  COS $($config.Cos.Prefix)/$($project.Platform)/$target/" }
            }
        }
        if ('COS' -in $Channels) { Write-Host "COS 存储桶别名 $($config.Cos.BucketAlias)" }
        if ('Live' -in $Channels) {
            Write-Host "官网 $($config.Server.WebsiteApiBaseUrl)"
            Write-Host "软件更新接口 $($config.Server.ApiBaseUrl)"
            Write-Host "发布清单 $($config.Server.Target) $($config.Server.CatalogPath)"
        }
        if ($WhatIf) {
            Write-MusicStatus $context '跳过' '执行' '预演完成。'
            return 0
        }
        if (-not ($Apply -or $buildReviewed) -and -not (Select-MusicYes '确认执行以上步骤')) {
            Write-MusicStatus $context '跳过' '执行' '已取消。'
            return 0
        }
        $notes = if ($releaseNotesNeeded) { Get-MusicReleaseNotes $releaseProjects $body } else { @{} }
        Open-MusicRun $context
        if ($buildStep) { $buildTools = Invoke-MusicStep $context '检查本机打包环境' { Get-MusicBuildTools $config $Platforms } }
        if ($writeVersion) {
            Invoke-MusicStep $context '同步版本与发布说明' { Update-MusicVersionFiles $context $localPlan $body }
            foreach ($project in $localPlan) {
                $code = if ($project.Platform -eq 'Android') { "  versionCode $($project.TargetCode)" }
                Write-MusicStatus $context '成功' "$($project.Platform) 工程版本已同步" "$($project.Version) → $($project.Target)$code"
            }
            if ($buildStep -and $mode -ne 'Keep') { $packPlan = @(Get-MusicVersionPlan $config $Platforms '' 'Keep' 0) }
        } else { Write-MusicStatus $context '跳过' '修改工程版本' }
        if ($buildStep) {
            $ExistingArtifacts = Build-MusicPackages $context $packPlan $buildTools $body
            Write-MusicStatus $context '成功' '产物目录' $ExistingArtifacts
        } else { Write-MusicStatus $context '跳过' '重新打包' }
        if ($needsArtifacts) {
            if ($buildStep) { $bundles = @(Get-MusicReleaseBundles $config $packPlan $ExistingArtifacts) }
            $projectsForPublish = @($bundles | ForEach-Object { $_.project })
            Publish-MusicVersion $context $projectsForPublish $bundles $Channels $notes
            foreach ($bundle in $bundles) { Write-MusicStatus $context '成功' "$($bundle.platform) $($bundle.version) 发布完成" $published }
        } else { Write-MusicStatus $context '跳过' '发布' }
        Write-MusicSection '执行结果'
        Write-MusicStatus $context '成功' '本次选定步骤已完成' "记录 $($context.Log)"
        return 0
    } catch {
        $message = Get-MusicErrorMessage $_
        if ($context) { Write-MusicStatus $context '失败' '运行结束' $message }
        else { Write-Host "[失败] $message" -ForegroundColor Red }
        return 1
    } finally {
        foreach ($name in $networkEnvironment.Keys) {
            $previousValue = $networkEnvironment[$name] ?? [NullString]::Value
            [Environment]::SetEnvironmentVariable($name, $previousValue, 'Process')
        }
    }
}
