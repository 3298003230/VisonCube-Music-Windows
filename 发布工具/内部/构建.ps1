function Get-MusicProject([hashtable]$Config, [string]$Platform) {
    $root = Get-MusicPlatformRoot $Config $Platform
    $package = Read-MusicJson (Join-Path $root 'package.json')
    $lock = Read-MusicJson (Join-Path $root 'package-lock.json')
    $null = Assert-MusicVersion $package.version
    if ($package.version -ne $package.displayVersion -or $package.version -ne $lock.version -or $package.version -ne $lock.packages[''].version) {
        throw "$Platform 的版本、显示版本或锁文件版本不一致。"
    }
    if ($Platform -eq 'Android' -and ($package.versionCode -isnot [ValueType] -or $package.versionCode -lt 1 -or $package.versionCode -gt 2099999)) {
        throw 'Android 基础版本码超出支持范围。'
    }
    [ordered]@{ Root = $root; Platform = $Platform; Version = $package.version; VersionCode = $package['versionCode'] }
}

function Set-MusicBuildSources([hashtable]$Config, [string[]]$Platforms, [string]$Path) {
    $root = Get-MusicLocalDirectory $Path
    if (-not $root) { throw "找不到源码目录 $Path。请选择包含工程源码的目录。" }
    if ($Platforms.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $root 'package.json') -PathType Leaf)) {
        $Config[$Platforms[0]]['SourceRoot'] = $root
        return
    }
    foreach ($platform in $Platforms) { $Config[$platform]['SourceRoot'] = Join-Path $root $platform }
}

function Get-MusicVersionPlan([hashtable]$Config, [string[]]$Platforms, [string]$Version, [ValidateSet('Upgrade', 'Downgrade', 'Keep', 'Package')][string]$Mode, [int]$VersionCode) {
    $projects = @($Platforms | ForEach-Object { Get-MusicProject $Config $_ })
    if ($VersionCode -lt 0 -or $VersionCode -gt 2099999) { throw 'Android 基础版本码应在 1 到 2099999 之间。' }
    if ($VersionCode -and 'Android' -notin $Platforms) { throw '请先选择 Android 再填写基础版本码。' }
    if ($Mode -eq 'Upgrade' -and -not $Version) {
        $highest = $projects.Version | ForEach-Object { [version]$_ } | Sort-Object -Descending | Select-Object -First 1
        $Version = "$($highest.Major).$($highest.Minor).$($highest.Build + 1)"
    }
    if ($Mode -in 'Downgrade', 'Package' -and -not $Version) { throw '请填写目标版本号。' }
    $target = if ($Version) { Assert-MusicVersion $Version }
    foreach ($project in $projects) {
        $current = [version]$project.Version
        if ($Mode -eq 'Upgrade' -and $target -le $current) { throw "$($project.Platform) 升版目标应高于 $current。降版请选择降版或传入 -Downgrade。" }
        if ($Mode -eq 'Downgrade' -and $target -ge $current) { throw "$($project.Platform) 降版目标应低于 $current。" }
        $project.Target = if ($Mode -eq 'Keep') { $project.Version } else { $Version }
        $project.TargetCode = $project.VersionCode
        if ($project.Platform -eq 'Android') {
            if ($VersionCode) { $project.TargetCode = $VersionCode }
            elseif ([version]$project.Target -gt $current) { $project.TargetCode++ }
            if ($project.TargetCode -gt 2099999) { throw '目标 Android 基础版本码过大，请手动指定。' }
        }
        $project
    }
}

function Get-MusicNotes([string]$Path, [string]$Version) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $text = (Get-Content -LiteralPath $Path -Raw).Replace("`r`n", "`n")
    $match = [regex]::Match($text, '(?ms)^##[ \t]+' + [regex]::Escape($Version) + '[ \t]*\n(.*?)(?=^##[ \t]+\d+\.\d+\.\d+[ \t]*$|\z)')
    if ($match.Success) { $match.Groups[1].Value.Trim() }
}

function Add-MusicNotes([string]$Path, [string]$Version, [string]$Notes, [switch]$Replace) {
    if (-not $Notes) { throw "需要为 $Version 提供发布说明文件（-NotesFile）。" }
    $text = [string](Get-Content -LiteralPath $Path -Raw)
    $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $header = '(^##[ \t]+' + [regex]::Escape($Version) + '[ \t]*\r?\n)'
    $entry = [regex]::Match($text, '(?ms)' + $header + '(.*?)(?=^##[ \t]+\d+\.\d+\.\d+[ \t]*\r?$|\z)')
    $body = $Notes.Trim().Replace("`r`n", "`n").Replace("`n", $eol)
    if ($entry.Success) {
        if ($Replace -and $entry.Groups[2].Value.Trim() -cne $body) {
            $next = $entry.Index + $entry.Length
            Write-MusicFile $Path ($text.Substring(0, $entry.Index) + $entry.Groups[1].Value + $eol + $body + $eol + $eol + $text.Substring($next))
        }
        return
    }
    $head = [regex]::Match($text, '(?m)^##[ \t]+\d+\.\d+\.\d+[ \t]*\r?$')
    $index = if ($head.Success) { $head.Index } else { $text.Length }
    $before = $text.Substring(0, $index).TrimEnd()
    if ($before) { $before += $eol + $eol }
    Write-MusicFile $Path ($before + "## $Version" + $eol + $eol + $body + $eol + $eol + $text.Substring($index))
}

function Set-MusicVersionInCopy([string]$Stage, [System.Collections.IDictionary]$Project, [string]$Node, [string]$Notes) {
    if ($Notes -match '(?m)^##[ \t]+\d+\.\d+\.\d+') { throw '发布说明文件只需包含说明正文，版本标题由工具生成。' }
    $target = $Project.Target
    $packagePath = Join-Path $Stage 'package.json'
    $package = Read-MusicJson $packagePath
    if ($package.version -ne $Project.Version -or $package['versionCode'] -ne $Project.VersionCode) {
        throw "$($Project.Platform) 工程版本在确认后发生变化，请重新选择。"
    }
    if ($target -ne $Project.Version -or $Project.TargetCode -ne $Project.VersionCode) {
        $package.version = $package.displayVersion = $target
        if ($Project.Platform -eq 'Android') { $package.versionCode = $Project.TargetCode }
        Write-MusicJson $packagePath $package
        if ($target -ne $Project.Version) {
            $lockPath = Join-Path $Stage 'package-lock.json'
            $lock = Read-MusicJson $lockPath
            $lock.version = $lock.packages[''].version = $target
            Write-MusicJson $lockPath $lock
        }
    }
    $publishLog = Join-Path $Stage 'publish/changeLog.md'
    $changelog = Join-Path $Stage 'CHANGELOG.md'
    $body = if ($Notes) { $Notes } else { (Get-MusicNotes $publishLog $target) ?? (Get-MusicNotes $changelog $target) }
    if ($body) {
        Add-MusicNotes $publishLog $target $body -Replace:([bool]$Notes)
        Add-MusicNotes $changelog $target $body -Replace:([bool]$Notes)
        Invoke-MusicNative $Node @((Join-Path $Stage 'publish/index.js'), $target) "$($Project.Platform) 生成发布元数据"
        return
    }
    $metadataPath = Join-Path $Stage 'publish/version.json'
    $metadata = Read-MusicJson $metadataPath
    if ($metadata.version -ne $target) {
        $previousNotes = $metadata['history'] | Where-Object { $_ -and $_.version -eq $target } | Select-Object -First 1
        $history = @(
            if ($metadata.version -and $metadata.desc) { @{ version = $metadata.version; desc = $metadata.desc } }
            $metadata['history'] | Where-Object { $_ -and $_.version -ne $metadata.version -and $_.version -ne $target }
        )
        $metadata.version = $target
        $metadata.desc = if ($previousNotes) { $previousNotes.desc } else { '' }
        $metadata.history = $history
        Write-MusicJson $metadataPath $metadata
    }
}

function Update-MusicVersionFiles([hashtable]$Context, [object[]]$Projects, [string]$Notes) {
    $node = Get-MusicNode $Context.Config
    $files = 'package.json', 'package-lock.json', 'CHANGELOG.md', 'publish/changeLog.md', 'publish/version.json'
    $backupRoot = Join-Path $Context.Config.BackupRoot "Music-release-$($Context.Id)"
    $changes = @(
        foreach ($project in $Projects) {
            $backup = Join-Path $backupRoot $project.Platform
            $stage = Join-Path $Context.Work ("version-" + $project.Platform)
            $originalHashes = @{}
            foreach ($file in $files + @('publish/index.js', 'publish/utils/updateChangeLog.js')) {
                $source = Join-Path $project.Root $file
                $target = Join-Path $stage $file
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
                [IO.File]::Copy($source, $target)
                if ($file -in $files) { $originalHashes[$file] = Get-MusicHash $target }
            }
            Set-MusicVersionInCopy $stage $project $node $Notes
            foreach ($file in $files) {
                $source = Join-Path $project.Root $file
                $candidate = Join-Path $stage $file
                $previous = $originalHashes[$file]
                $next = Get-MusicHash $candidate
                if ($next -eq $previous) { continue }
                $saved = Join-Path $backup $file
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $saved))
                [IO.File]::Copy($source, $saved)
                if ((Get-MusicHash $saved) -ne $previous) { throw "备份时文件被修改 $file" }
                @{ File = $source; Previous = $previous; Next = $next; Saved = $saved; Staged = $candidate }
            }
        }
    )
    $written = [Collections.Generic.List[hashtable]]::new()
    if (-not $changes.Count) { Write-MusicStatus $Context '跳过' '写入版本文件' '版本和发布说明已经一致。'; return }
    try {
        foreach ($change in $changes) {
            if ((Get-MusicHash $change.File) -ne $change.Previous) { throw "源码在升版期间发生了变化 $($change.File)" }
            Copy-MusicAtomic $change.Staged $change.File
            $written.Add($change)
            if ((Get-MusicHash $change.File) -ne $change.Next) { throw "写入后校验失败 $($change.File)" }
        }
    } catch {
        foreach ($change in $written) {
            if ((Get-MusicHash $change.File) -eq $change.Next) {
                Copy-MusicAtomic $change.Saved $change.File
            }
        }
        throw "版本更新失败。备份目录 $backupRoot。$(Get-MusicErrorMessage $_)"
    }
    Write-MusicStatus $Context '成功' '版本文件已备份' $backupRoot
}

function Get-MusicSourceFiles([string]$Root) {
    $ignored = '.git', '.agent', '.gradle', '.cxx', '.kotlin', '.bundle', '.vscode', '.ssh', '密钥', 'node_modules', 'dist', 'build', 'Pods', 'coverage', 'local.properties', 'keystore.properties', 'index.android.bundle'
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($Root)
    while ($queue.Count) {
        $directory = $queue.Dequeue()
        foreach ($entry in Get-ChildItem -LiteralPath $directory -Force) {
            if ($entry.Name -in $ignored -or $entry.Name -match '^(\.env|\.npmrc)(\.|$)|\.(apk|pfx|p12|jks|key|vcb|zip|7z)$') { continue }
            if ($entry.Name -in '发布工具', 'Installers' -and $directory -eq $Root) { continue }
            if ($entry.Name -like '*.keystore' -and $entry.Name -ne 'debug.keystore') { continue }
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "源码中存在链接，请核对 $($entry.FullName)" }
            if ($entry.PSIsContainer) { $queue.Enqueue($entry.FullName); continue }
            $relative = [IO.Path]::GetRelativePath($Root, $entry.FullName).Replace('\', '/')
            [ordered]@{ path = $relative; sha256 = Get-MusicHash $entry.FullName }
        }
    }
}

function Copy-MusicSnapshot([string]$Source, [string]$Target) {
    $files = @(Get-MusicSourceFiles $Source | Sort-Object { $_.path } -CaseSensitive)
    foreach ($item in $files) {
        $file = Join-Path $Target $item.path
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $file))
        [IO.File]::Copy((Join-Path $Source $item.path), $file)
        if ((Get-MusicHash $file) -ne $item.sha256) { throw "建立源码快照期间文件变化 $($item.path)" }
    }
    $files
}

function Copy-MusicDependencies([string]$Seed, [string]$Stage, [switch]$Android) {
    if (-not $Seed -or -not (Test-Path -LiteralPath $Seed -PathType Container)) { return $false }
    $seedLockPath = Join-Path (Split-Path -Parent $Seed) 'package-lock.json'
    if (-not (Test-Path -LiteralPath $seedLockPath -PathType Leaf)) { return $false }
    $seedLock = Read-MusicJson $seedLockPath
    $stageLock = Read-MusicJson (Join-Path $Stage 'package-lock.json')
    foreach ($lock in $seedLock, $stageLock) { $lock.version = $lock.packages[''].version = '' }
    if ((ConvertTo-Json -InputObject $seedLock -Depth 100 -Compress) -cne (ConvertTo-Json -InputObject $stageLock -Depth 100 -Compress)) { return $false }
    $PSNativeCommandUseErrorActionPreference = $false
    $options = @('/E', '/XJ', '/MT:16', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($Android) { $options += '/XD', '.cxx', '.gradle' }
    & robocopy.exe $Seed (Join-Path $Stage 'node_modules') @options | Out-Null
    if ($LASTEXITCODE -ge 8) { throw '复制已验证的 node_modules 失败。' }
    $true
}

function Get-MusicAndroidTools([hashtable]$Config) {
    $sdk = $Config.Android.SdkRoot
    $java = $Config.Android.JavaHome
    if (-not $sdk -or -not (Test-Path -LiteralPath (Join-Path $sdk 'build-tools') -PathType Container)) { throw '请配置 Android.SdkRoot。' }
    if (-not $java -or -not (Test-Path -LiteralPath (Join-Path $java 'bin/java.exe') -PathType Leaf)) { throw '请配置 Android.JavaHome。' }
    $tools = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'apksigner.bat')) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'aapt.exe')) } |
        Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
    if (-not $tools) { throw 'Android SDK 缺少 apksigner 和 aapt。' }
    @{ Sdk = $sdk; Java = $java; Apksigner = Join-Path $tools.FullName 'apksigner.bat'; Aapt = Join-Path $tools.FullName 'aapt.exe' }
}

function Test-MusicApk([hashtable]$Config, [string]$Path, [string]$Version, [int]$Code, [string]$Abi, [hashtable]$Tools) {
    $androidRoot = Get-MusicPlatformRoot $Config 'Android'
    $pem = Get-Content -LiteralPath (Join-Path $androidRoot 'signing/visoncube-music-release-cert.pem') -Raw
    $cert = [regex]::Match($pem, '(?s)-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----')
    if (-not $cert.Success) { throw '无法读取 Android 发行证书。' }
    $der = [Convert]::FromBase64String($cert.Groups[1].Value)
    $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($der)).ToLowerInvariant()
    if ($expected -ne $script:AndroidCertificate) { throw '项目中的 Android 发行证书与工具核定的发行证书不一致。' }
    $signature = Invoke-MusicEnvironment @{ JAVA_HOME = $Tools.Java } {
        Invoke-MusicNative $Tools.Apksigner @('verify', '--print-certs', $Path) ('验证 APK 签名 ' + (Split-Path -Leaf $Path)) -Quiet
    }
    $matches = [regex]::Matches($signature, '(?im)^(?:Signer #\d+|V[23] Signer:?) certificate SHA-256 digest:\s*([a-f0-9:]+)\s*$')
    if ($matches.Count -ne 1 -or $matches[0].Groups[1].Value.Replace(':', '') -ne $expected) { throw "APK 签名与现有发行证书不符 $(Split-Path -Leaf $Path)" }
    $badging = Invoke-MusicNative $Tools.Aapt @('dump', 'badging', $Path) '读取 APK 元数据' -Quiet
    $packagePattern = "package: name='com.visoncube.music' versionCode='$Code' versionName='$Version'"
    if (-not $badging.Contains($packagePattern)) { throw "APK 包名、版本或版本码不符 $(Split-Path -Leaf $Path)" }
    $nativeCode = [regex]::Match($badging, '(?m)^native-code:[ \t]*(.*)$').Groups[1].Value
    $actualAbis = @([regex]::Matches($nativeCode, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -CaseSensitive)
    $expectedAbis = if ($Abi -eq 'universal') { $script:AndroidAbis.Keys | Where-Object { $_ -ne 'universal' } | Sort-Object -CaseSensitive } else { $Abi }
    if (($actualAbis -join ' ') -cne ($expectedAbis -join ' ')) { throw "APK 的原生架构不符 $(Split-Path -Leaf $Path)" }
    $manifest = Invoke-MusicNative $Tools.Aapt @('dump', 'xmltree', $Path, 'AndroidManifest.xml') '读取 APK 安装授权声明' -Quiet
    if (-not $manifest.Contains('com.visoncube.music.provider')) { throw "APK 的 FileProvider 不符 $(Split-Path -Leaf $Path)" }
}

function Get-MusicAssets([hashtable]$Config, [System.Collections.IDictionary]$Project, [string]$Directory, [switch]$Complete, [switch]$CheckChecksums) {
    $version = (Assert-MusicVersion $Project.Version).ToString()
    $apkCodes = @{}
    if ($Project.Platform -eq 'Windows') {
        $primary = "VisonCube-Music-v$version-x64-Setup.exe"
        $names = @($primary, "$primary.blockmap", 'latest.yml')
        $installer = Get-Item -LiteralPath (Join-Path $Directory $primary)
        if ($installer.VersionInfo.ProductName -ne 'VisonCube Music' -or $installer.VersionInfo.ProductVersion -notin @($version, "$version.0")) { throw 'Windows 安装程序产品名或版本不符。' }
        if ($Complete) {
            $app = [IO.File]::OpenRead((Join-Path $Directory 'win-unpacked/VisonCube Music.exe'))
            try {
                $binary = [IO.BinaryReader]::new($app)
                try {
                    $app.Position = 0x3c
                    $app.Position = $binary.ReadUInt32()
                    if ($binary.ReadUInt32() -ne 0x00004550 -or $binary.ReadUInt16() -ne 0x8664) { throw 'Windows 安装包内的应用架构需要为 x64。' }
                } finally { $binary.Dispose() }
            } finally { $app.Dispose() }
        }
        $feed = Get-Content -LiteralPath (Join-Path $Directory 'latest.yml') -Raw
        $digest = (Get-FileHash -LiteralPath $installer.FullName -Algorithm SHA512).Hash
        $base64 = [Convert]::ToBase64String([Convert]::FromHexString($digest))
        foreach ($check in @{
            version = $version; path = $primary; url = $primary; sha512 = $base64; size = [string]$installer.Length
        }.GetEnumerator()) {
            $pattern = '(?m)^[ \t]*(?:-[ \t]+)?' + $check.Key + ':[ \t]*([^\r\n]+)'
            $values = [regex]::Matches($feed, $pattern)
            $required = if ($check.Key -eq 'sha512') { 2 } else { 1 }
            if ($values.Count -ne $required -or @($values | Where-Object { $_.Groups[1].Value.Trim() -cne $check.Value }).Count) {
                throw "Windows 更新文件校验失败 $($check.Key)"
            }
        }
        $blockFile = [IO.File]::OpenRead((Join-Path $Directory "$primary.blockmap"))
        try {
            $gzip = [IO.Compression.GZipStream]::new($blockFile, [IO.Compression.CompressionMode]::Decompress)
            $reader = [IO.StreamReader]::new($gzip)
            try {
                $block = $reader.ReadToEnd() | ConvertFrom-Json -AsHashtable
                if (-not $block['version'] -or -not $block['files']) { throw 'Windows 安装包的 blockmap 格式无效。' }
            } finally { $reader.Dispose() }
        } finally { $blockFile.Dispose() }
    } else {
        $tools = Get-MusicAndroidTools $Config
        $primary = "visoncube-music-mobile-v$version-universal.apk"
        $badging = Invoke-MusicNative $tools.Aapt @('dump', 'badging', (Join-Path $Directory $primary)) '读取通用 APK 实际版本码' -Quiet
        $codeMatch = [regex]::Match($badging, "package: name='com\.visoncube\.music' versionCode='(\d+)'")
        if (-not $codeMatch.Success) { throw '无法读取 Android 通用包的版本码。' }
        $universalCode = [int]$codeMatch.Groups[1].Value
        $newUniversalCode = $Project.VersionCode * 1000 + 5
        if ($universalCode -notin @($Project.VersionCode, $newUniversalCode)) { throw 'Android 通用包的版本码不属于已支持的打包规则。' }
        if ($Complete) {
            $sourceRoot = $Project['Root'] ?? (Get-MusicPlatformRoot $Config 'Android')
            $gradle = [IO.File]::ReadAllText((Join-Path $sourceRoot 'android/app/build.gradle'))
            if ($gradle -match 'output\.versionCodeOverride\s*=\s*defaultConfig\.versionCode\s*\*\s*1000\s*\+\s*5' -and $universalCode -ne $newUniversalCode) { throw '新构建的 Android 通用包未应用兼容覆盖安装的版本码规则。' }
        }
        $names = @(
            foreach ($abi in $script:AndroidAbis.GetEnumerator()) {
                $name = "visoncube-music-mobile-v$version-$($abi.Key).apk"
                $path = Join-Path $Directory $name
                if (-not $Complete -and $abi.Value -and -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
                $code = if ($abi.Value) { $Project.VersionCode * 1000 + $abi.Value } else { $universalCode }
                Test-MusicApk $Config $path $version $code $abi.Key $tools
                $apkCodes[$abi.Key] = $code
                $name
            }
        )
    }
    if ($CheckChecksums) {
        $hashes = @{}
        foreach ($line in Get-Content -LiteralPath (Join-Path $Directory 'SHA256SUMS.txt')) {
            if ($line -notmatch '^([a-fA-F0-9]{64})\s+\*?([A-Za-z0-9._-]+)$') { throw 'SHA256SUMS.txt 含无效条目。' }
            if ($hashes.ContainsKey($Matches[2])) { throw 'SHA256SUMS.txt 含重复条目。' }
            $hashes[$Matches[2]] = $Matches[1]
        }
    }
    $assets = @(
        foreach ($name in $names) {
            $file = Get-Item -LiteralPath (Join-Path $Directory $name)
            if ($file.PSIsContainer -or $file.Length -le 0) { throw "产物无效 $name" }
            $hash = Get-MusicHash $file.FullName
            if ($CheckChecksums -and $hash -ne $hashes[$name]) { throw "产物 SHA-256 不匹配 $name" }
            [ordered]@{ name = $name; sha256 = $hash; size = $file.Length }
        }
    )
    [ordered]@{ primary = $primary; assets = $assets; apkVersionCodes = $apkCodes }
}

function Get-MusicBuildTools([hashtable]$Config, [string[]]$Platforms) {
    $node = Get-MusicNode $Config
    $tools = @{ Node = $node; Npm = Get-MusicNpm $node; Android = $null }
    if ('Android' -in $Platforms) {
        $signingIssue = Get-MusicAndroidSigningIssue $Config
        if ($signingIssue) { throw $signingIssue }
        $tools.Android = Get-MusicAndroidTools $Config
        $androidProject = Get-MusicProject $Config 'Android'
        $gradle = Get-Content -LiteralPath (Join-Path $androidProject.Root 'android/build.gradle') -Raw
        foreach ($requirement in @{
            buildToolsVersion = 'build-tools/{0}/aapt.exe'; compileSdkVersion = 'platforms/android-{0}/android.jar'; ndkVersion = 'ndk/{0}/source.properties'
        }.GetEnumerator()) {
            $value = [regex]::Match($gradle, '(?m)^\s*' + $requirement.Key + '\s*=\s*"?([\d.]+)')
            if (-not $value.Success -or -not (Test-Path -LiteralPath (Join-Path $tools.Android.Sdk ($requirement.Value -f $value.Groups[1].Value)) -PathType Leaf)) {
                throw "Android.SdkRoot 缺少项目要求的 $($requirement.Key) $($value.Groups[1].Value)。"
            }
        }
    }
    $tools
}

function Get-MusicBuildSourceRoot([string]$WorkRoot, [string]$Run, [string]$Platform) {
    if ($Platform -eq 'Android') {
        # 短目录可降低 Windows 上 Android 原生依赖的 CMake 对象路径长度。
        return Join-Path $WorkRoot ('a-' + $Run.Split('-')[-1])
    }
    Join-Path $WorkRoot "$Run/source/$Platform"
}

function Build-MusicPackages([hashtable]$Context, [object[]]$Projects, [hashtable]$Tools, [string]$Notes) {
    $config = $Context.Config
    $node = $Tools.Node
    $npm = $Tools.Npm
    $android = $Tools.Android
    $delivery = Join-Path $config.ArtifactRoot $Context.Id
    $stageOutput = Join-Path $Context.Work 'artifacts'
    $records = [ordered]@{}
    foreach ($project in $projects) {
        $platform = $project.Platform
        $records[$platform] = Invoke-MusicStep $Context "$platform 回归和打包" {
            $stage = Get-MusicBuildSourceRoot $config.WorkRoot $Context.Id $platform
            Write-Host "构建副本 $stage"
            $sourceFiles = @(Copy-MusicSnapshot $project.Root $stage)
            $packageVersion = @{ Platform = $platform; Version = $project.Target; VersionCode = $project.TargetCode; Root = $stage }
            if ($packageVersion.Version -ne $project.Version -or $packageVersion.VersionCode -ne $project.VersionCode -or $Notes) {
                Invoke-MusicStep $Context "$platform 同步打包副本的版本" { Set-MusicVersionInCopy $stage $project $node $Notes }
                $sourceFiles = @(Get-MusicSourceFiles $stage | Sort-Object { $_.path } -CaseSensitive)
            } else {
                $package = Read-MusicJson (Join-Path $stage 'package.json')
                if ($package.version -ne $packageVersion.Version -or $package['versionCode'] -ne $packageVersion.VersionCode) {
                    throw "$platform 工程版本在确认后发生变化，请重新打包。"
                }
            }
            $seeded = Invoke-MusicStep $Context "$platform 准备依赖缓存" {
                Copy-MusicDependencies $config[$platform].NodeModules $stage -Android:($platform -eq 'Android')
            }
            if ($seeded) {
                Write-MusicStatus $Context '跳过' "$platform 安装锁定依赖" '已复用锁文件匹配的缓存 node_modules。'
            }
            $environment = @{ PATH = (Split-Path -Parent $node) + [IO.Path]::PathSeparator + $env:PATH }
            if ($config.NpmCache) { $environment.NPM_CONFIG_CACHE = $config.NpmCache }
            if ($platform -eq 'Windows') {
                if ($config.Windows.ElectronBuilderCache) { $environment.ELECTRON_BUILDER_CACHE = $config.Windows.ElectronBuilderCache }
                if ($seeded -or (Test-Path -LiteralPath (Join-Path $stage 'build-config/postinstall.js') -PathType Leaf)) { $environment.VISONCUBE_OFFLINE_BUILD = '1' }
                $environment.CSC_IDENTITY_AUTO_DISCOVERY = 'false'
                $tasks = 'test:music-sync', 'lint', 'build', 'pack:win:setup:x64'
            } else {
                $environment.JAVA_HOME = $android.Java
                $environment.ANDROID_HOME = $android.Sdk
                $environment.ANDROID_SDK_ROOT = $android.Sdk
                $environment.VISONCUBE_MUSIC_SIGNING_DIR = $config.Android.SigningDirectory
                if ($config.Android.GradleHome) { $environment.GRADLE_USER_HOME = $config.Android.GradleHome }
                $tasks = 'test:music-sync', 'lint', 'build-test', 'pack:android'
            }
            Push-Location -LiteralPath $stage
            try {
                Invoke-MusicEnvironment $environment {
                    if (-not $seeded) {
                        Invoke-MusicStep $Context "$platform 安装锁定依赖" {
                            $winPostinstall = Join-Path $stage 'build-config/postinstall.js'
                            if ($platform -eq 'Windows' -and (Test-Path -LiteralPath $winPostinstall -PathType Leaf)) {
                                Invoke-MusicNative $npm @('ci', '--prefer-offline', '--ignore-scripts') "$platform 安装锁定依赖"
                                $electronInstall = Join-Path $stage 'node_modules/electron/install.js'
                                if (Test-Path -LiteralPath $electronInstall -PathType Leaf) {
                                    Invoke-MusicNative $node @($electronInstall) "$platform 安装 Electron 运行时"
                                }
                                Invoke-MusicNative $node @($winPostinstall) "$platform 同步预编译原生模块"
                            } else {
                                Invoke-MusicNative $npm @('ci', '--prefer-offline') "$platform 安装锁定依赖"
                            }
                        }
                    }
                    foreach ($task in $tasks) {
                        Invoke-MusicStep $Context "$platform $task" { Invoke-MusicNative $npm @('run', $task) "$platform $task" }
                    }
                }
            } finally { Pop-Location }
            $buildDir = if ($platform -eq 'Windows') { Join-Path $stage 'build' } else { Join-Path $stage 'android/app/build/outputs/apk/release' }
            $bundle = Get-MusicAssets $config $packageVersion $buildDir -Complete
            foreach ($item in $sourceFiles) {
                if ((Get-MusicHash (Join-Path $stage $item.path)) -ne $item.sha256) { throw "构建修改了源码快照 $($item.path)" }
            }
            $out = Join-Path $stageOutput $platform
            [void][IO.Directory]::CreateDirectory($out)
            foreach ($asset in $bundle.assets) { [IO.File]::Copy((Join-Path $buildDir $asset.name), (Join-Path $out $asset.name)) }
            Write-MusicFile (Join-Path $out 'SHA256SUMS.txt') ((($bundle.assets | ForEach-Object { "$($_.sha256)  $($_.name)" }) -join "`n") + "`n")
            [ordered]@{ version = $packageVersion.Version; versionCode = $packageVersion.VersionCode; assets = $bundle.assets; source = $sourceFiles }
        }
    }
    Write-MusicJson (Join-Path $stageOutput '构建记录.json') ([ordered]@{ schema = 1; run = $Context.Id; createdAt = [DateTimeOffset]::UtcNow.ToString('o'); platforms = $records })
    if (Test-Path -LiteralPath $delivery) { throw "交付目录已存在 $delivery" }
    # 构建和交付目录可以位于不同磁盘，用独立目录完成复制后再命名。
    $incoming = "$delivery.incoming"
    [void][IO.Directory]::CreateDirectory($config.ArtifactRoot)
    try {
        Copy-Item -LiteralPath $stageOutput -Destination $incoming -Recurse
        foreach ($platform in $records.Keys) {
            foreach ($asset in $records[$platform].assets) {
                if ((Get-MusicHash (Join-Path $incoming "$platform/$($asset.name)")) -ne $asset.sha256) { throw '交付副本校验失败。' }
            }
        }
        [IO.Directory]::Move($incoming, $delivery)
    } finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if (Test-Path -LiteralPath $stageOutput) { Remove-Item -LiteralPath $stageOutput -Recurse -Force -ErrorAction SilentlyContinue }
    foreach ($platform in $records.Keys) {
        $folder = Join-Path $delivery $platform
        Write-MusicStatus $Context '成功' "$platform $($records[$platform].version) 打包成功" $folder
        foreach ($asset in $records[$platform].assets | Where-Object { $_.name -match '\.(exe|apk)$' }) {
            Write-Host ('  ' + (Join-Path $folder $asset.name))
        }
    }
    $delivery
}
