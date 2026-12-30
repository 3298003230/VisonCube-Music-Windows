function Read-MusicJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction SilentlyContinue)) { throw "找不到数据文件 $Path。" }
    $content = Get-Content -LiteralPath $Path -Raw
    try { ConvertFrom-Json -InputObject $content -AsHashtable -Depth 100 -NoEnumerate }
    catch { throw "无法解析数据文件 $Path。请检查 JSON 格式。" }
}

function Get-MusicHash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Write-MusicFile([string]$Path, [string]$Content) {
    $temporary = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temporary, $Content, [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temporary, $Path, $true)
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Write-MusicJson([string]$Path, $Value) {
    Write-MusicFile $Path ((ConvertTo-Json -InputObject $Value -Depth 100) + "`n")
}

function Copy-MusicAtomic([string]$Source, [string]$Destination) {
    $temporary = "$Destination.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::Copy($Source, $temporary)
        [IO.File]::Move($temporary, $Destination, $true)
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Resolve-MusicPath([string]$Base, [string]$Value) {
    if ($Value) { [IO.Path]::GetFullPath($Value, $Base) }
}

function Get-MusicLocalDirectory([string]$Path) {
    $entry = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($entry -is [IO.DirectoryInfo]) { $entry.FullName }
}

function Get-MusicConfigPath([string]$ConfigPath) {
    if ($ConfigPath) { return Resolve-MusicPath (Get-Location).Path $ConfigPath }
    Join-Path $script:ToolRoot '发布配置.local.psd1'
}

function Get-MusicPlatformRoot([hashtable]$Config, [string]$Platform) {
    $overridden = $Config[$Platform]['SourceRoot']
    if ($overridden) { return $overridden }
    $nested = Join-Path $Config.MusicRoot $Platform
    if (Test-Path -LiteralPath (Join-Path $nested 'package.json') -PathType Leaf) { return $nested }
    $packagePath = Join-Path $Config.MusicRoot 'package.json'
    if (Test-Path -LiteralPath $packagePath -PathType Leaf) {
        $package = Read-MusicJson $packagePath
        if ($package['name'] -eq $script:MusicPackageNames[$Platform]) { return $Config.MusicRoot }
    }
    $nested
}

function Get-MusicAvailablePlatforms([hashtable]$Config) {
    foreach ($platform in 'Windows', 'Android') {
        $project = Get-MusicPlatformRoot $Config $platform
        if (Test-Path -LiteralPath (Join-Path $project 'package.json') -PathType Leaf) { $platform }
    }
}

function Get-MusicConfig([string]$ConfigPath, [switch]$AllowMissing) {
    $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:ToolRoot '发布配置示例.psd1')
    $configFile = Get-MusicConfigPath $ConfigPath
    $base = $script:ToolRoot
    if (Test-Path -LiteralPath $configFile -PathType Leaf) {
        $base = Split-Path -Parent $configFile
        try { $custom = Import-PowerShellDataFile -LiteralPath $configFile }
        catch { throw "无法读取本机配置 $configFile。请检查配置格式。" }
        Merge-MusicConfig $defaults $custom
    } elseif ($ConfigPath -and -not $AllowMissing) {
        throw "找不到指定配置文件 $configFile。可用 00-配置发布工具.bat 创建配置。"
    }
    $defaults.ConfigFile = $configFile
    $defaults.MusicRoot = (Resolve-MusicPath $base $defaults.MusicRoot) ?? $script:DefaultMusicRoot
    $workspace = Split-Path -Parent $defaults.MusicRoot
    $analysisRoot = Join-Path $workspace 'analysis'
    $past = @(
        if (Test-Path -LiteralPath $analysisRoot -PathType Container) {
            Get-ChildItem -LiteralPath $analysisRoot -Directory -Filter 'music-*' | Sort-Object Name -Descending
        }
    )
    $toolchain = $past | ForEach-Object { Join-Path $_.FullName 'toolchain' } |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'node-win-x64/bin/node.exe') -PathType Leaf } | Select-Object -First 1
    $defaults.WorkRoot = (Resolve-MusicPath $base $defaults.WorkRoot) ?? (Join-Path $workspace 'analysis/music-release')
    $defaults.BackupRoot = (Resolve-MusicPath $base $defaults.BackupRoot) ?? (Join-Path $workspace 'backups')
    $defaults.ArtifactRoot = (Resolve-MusicPath $base $defaults.ArtifactRoot) ?? (Join-Path $defaults.MusicRoot 'Installers')
    $defaults.NodeHome = (Resolve-MusicPath $base $defaults.NodeHome) ?? $env:NODE_HOME
    $defaults.NpmCache = (Resolve-MusicPath $base $defaults.NpmCache) ?? $env:NPM_CONFIG_CACHE
    $defaults.Windows.ElectronBuilderCache = (Resolve-MusicPath $base $defaults.Windows.ElectronBuilderCache) ?? $env:ELECTRON_BUILDER_CACHE
    $defaults.Android.JavaHome = (Resolve-MusicPath $base $defaults.Android.JavaHome) ?? $env:JAVA_HOME
    $defaults.Android.SdkRoot = (Resolve-MusicPath $base $defaults.Android.SdkRoot) ?? $env:ANDROID_HOME ?? $env:ANDROID_SDK_ROOT
    $defaults.Android.GradleHome = (Resolve-MusicPath $base $defaults.Android.GradleHome) ?? $env:GRADLE_USER_HOME
    $signingDirectory = if ($defaults.Android.SigningDirectory) { $defaults.Android.SigningDirectory } else { $env:VISONCUBE_MUSIC_SIGNING_DIR }
    $defaults.Android.SigningDirectory = Resolve-MusicPath $base $signingDirectory
    if ($toolchain) {
        $defaults.NodeHome ??= Join-Path $toolchain 'node-win-x64/bin'
        $defaults.NpmCache ??= Get-ExistingMusicPath (Join-Path $toolchain 'npm-cache')
        $defaults.Windows.ElectronBuilderCache ??= Get-ExistingMusicPath (Join-Path $toolchain 'electron-builder-cache')
        $defaults.Android.SdkRoot ??= Get-ExistingMusicPath (Join-Path $toolchain 'android-sdk')
        $defaults.Android.GradleHome ??= Get-ExistingMusicPath (Join-Path $toolchain 'gradle-cache')
    }
    if (-not $defaults.Android.SdkRoot -and $env:LOCALAPPDATA) {
        $defaults.Android.SdkRoot = Get-ExistingMusicPath (Join-Path $env:LOCALAPPDATA 'Android/Sdk')
    }
    $defaults.Cos.ConfigPath = Resolve-MusicPath $base $defaults.Cos.ConfigPath
    $defaults.Server.SshConfig = (Resolve-MusicPath $base $defaults.Server.SshConfig) ?? (Get-ExistingMusicPath (Join-Path $workspace '.ssh/config'))
    foreach ($platform in 'Windows', 'Android') {
        $project = Get-MusicPlatformRoot $defaults $platform
        $cachedModules = $past | ForEach-Object {
            Get-ExistingMusicPath (Join-Path $_.FullName "$platform/node_modules")
            Get-ExistingMusicPath (Join-Path $_.FullName "candidate/$platform/node_modules")
        } | Where-Object { Test-Path -LiteralPath (Join-Path (Split-Path -Parent $_) 'package-lock.json') -PathType Leaf } | Select-Object -First 1
        $defaults[$platform].NodeModules = (Resolve-MusicPath $base $defaults[$platform].NodeModules) ??
            (Get-ExistingMusicPath (Join-Path $project 'node_modules')) ?? $cachedModules
        $defaults.Git[$platform].Checkout = Resolve-MusicPath $base $defaults.Git[$platform].Checkout
    }
    $defaults
}

function Get-ExistingMusicPath([string]$Path) {
    if (Test-Path -LiteralPath $Path) { $Path }
}

function Merge-MusicConfig([hashtable]$Defaults, [hashtable]$Override) {
    foreach ($key in $Override.Keys) {
        if (-not $Defaults.ContainsKey($key)) { throw "未知配置项 $key" }
        if ($Defaults[$key] -is [hashtable]) {
            if ($Override[$key] -isnot [hashtable]) { throw "配置项 $key 需要配置表" }
            Merge-MusicConfig $Defaults[$key] $Override[$key]
        } else {
            $Defaults[$key] = $Override[$key]
        }
    }
}

function Get-MusicToolPath([string]$Command, [string]$Label) {
    $tool = Get-Command -Name $Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $tool) { throw "找不到 $Label。请配置可执行文件路径或将其加入 PATH。" }
    $tool.Source
}

function Invoke-MusicNative([string]$Executable, [string[]]$Arguments, [string]$Label, [string]$InputText, [switch]$Quiet, [int]$TimeoutSeconds = 0) {
    # 原生命令的完整输出只由调用方用于解析。发布日志不会收集认证或 HTTP 响应内容。
    $PSNativeCommandUseErrorActionPreference = $false
    if ($PSBoundParameters.ContainsKey('InputText') -or ($Quiet -and [IO.Path]::GetExtension($Executable) -eq '.exe')) {
        # 直接管理三个管道，避免 PowerShell 原生输入管道的编码/重定向异常。
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $Executable
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $hasInput = $PSBoundParameters.ContainsKey('InputText')
        $start.RedirectStandardInput = $hasInput
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        if ($hasInput) { $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false) }
        $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
        foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $start
        try {
            try { [void]$process.Start() } catch {
                $reason = $_.Exception
                while ($reason.InnerException) { $reason = $reason.InnerException }
                if ($reason -is [ComponentModel.Win32Exception] -and $reason.NativeErrorCode -eq 206) {
                    throw "$Label 无法启动：命令参数过长，尚未连接服务器。"
                }
                throw "$Label 无法在本机启动。请检查可执行文件路径和本机运行环境。"
            }
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            $inputFailed = $false
            if ($hasInput) {
                try { $process.StandardInput.Write($InputText) } catch { $inputFailed = $true }
                finally { try { $process.StandardInput.Close() } catch { $inputFailed = $true } }
            }
            if ($TimeoutSeconds -gt 0 -and -not $process.WaitForExit($TimeoutSeconds * 1000)) {
                $process.Kill($true)
                $process.WaitForExit()
                throw (New-MusicNativeError $Label 124 'music-native-timeout')
            }
            $process.WaitForExit()
            $text = $stdout.GetAwaiter().GetResult()
            $errorText = $stderr.GetAwaiter().GetResult()
            if ($process.ExitCode -ne 0) { throw (New-MusicNativeError $Label $process.ExitCode ($errorText + "`n" + $text)) }
            if ($inputFailed) { throw "$Label 输入传送失败，请重新检查连接。" }
            return $text.TrimEnd()
        } finally { $process.Dispose() }
    } elseif ($Quiet) {
        $lines = & $Executable @Arguments 2>&1
    } else {
        $tail = [Collections.Generic.Queue[string]]::new()
        & $Executable @Arguments 2>&1 | ForEach-Object {
            Write-Host $_
            $tail.Enqueue([string]$_)
            if ($tail.Count -gt 80) { $null = $tail.Dequeue() }
        }
        $lines = @($tail.ToArray())
    }
    $code = $LASTEXITCODE
    if ($code -ne 0) { throw (New-MusicNativeError $Label $code (@($lines) -join "`n")) }
    if ($Quiet -or $PSBoundParameters.ContainsKey('InputText')) { @($lines) -join "`n" }
}

function Get-MusicNativeFailureInfo([string]$Details) {
    # 权限、证书、参数错误不作为短暂网络错误重试。
    if ([string]::IsNullOrWhiteSpace($Details)) { return @{ category = 'silent_failure'; transient = $true; hint = '工具异常结束且没有返回错误详情，请查看本批次的脱敏诊断。' } }
    if ($Details -ceq 'music-native-timeout') { return @{ category = 'network_timeout'; transient = $true; hint = '查询等待超时，已结束本次查询。请检查当前代理、TUN 和目标服务。' } }
    switch -Regex ($Details) {
        '(?i)permission denied.*(?:publickey|password)' { return @{ category = 'ssh_auth'; transient = $false; hint = 'SSH 登录被拒绝。当前工具使用非交互登录，请核对 SSH 用户、密钥及服务器 authorized_keys。' } }
        '(?i)host key verification failed|remote host identification has changed' { return @{ category = 'ssh_hostkey'; transient = $false; hint = 'SSH 主机指纹校验未通过，请先核对服务器身份和 known_hosts。' } }
        '(?i)kex_exchange_identification|banner exchange|connection closed by (?:remote host|UNKNOWN)' { return @{ category = 'ssh_handshake'; transient = $true; hint = 'SSH 在交换密钥前连接被关闭，尚未登录服务器。请检查代理、TUN、服务器 SSH 入口和网络限制。' } }
        '(?i)x509:|certificate.*(?:invalid|expired|unknown|verify)|unknown authority|CERTIFICATE_VERIFY_FAILED' { return @{ category = 'certificate'; transient = $false; hint = '目标服务的 HTTPS 证书校验未通过，请检查系统时间、证书和代理设置。' } }
        '(?im)(?:^|[:\s])(?:unexpected\s+)?EOF\b' { return @{ category = 'network_eof'; transient = $true; hint = '目标服务的连接提前结束，未取得完整响应。请检查当前代理、TUN 和网络连接。' } }
        '(?i)connection timed out|connection refused|connection closed|connection reset|could not resolve|no route to host|proxy.*(?:failed|error)|TLS handshake|SSL.*(?:error|connect)|tls:|dial tcp|i/o timeout|context deadline exceeded|Client.Timeout|connectex:|wsarecv:|forcibly closed|error connecting to|no such host' { return @{ category = 'network'; transient = $true; hint = '网络或代理连接未建立，请检查当前代理、TUN 和目标服务。' } }
        '(?i)HTTP (?:500|502|503|504)' { return @{ category = 'server_temporary'; transient = $true; hint = '目标服务暂时无法处理请求，请稍后重试。' } }
        '(?i)without.*workflow.*scope|workflow.*scope' { return @{ category = 'github_workflow'; transient = $false; hint = 'GitHub 授权缺少 workflow 权限，无法提交包含工作流的源码。' } }
        '(?i)HTTP 401|bad credentials|not logged into|authentication failed|gh auth login|GH_TOKEN environment variable' { return @{ category = 'github_auth'; transient = $false; hint = 'GitHub 登录不可用，请核对登录状态和令牌环境变量，必要时重新完成 gh 登录。' } }
        '(?i)rate limit|abuse detection|HTTP 429' { return @{ category = 'github_rate_limit'; transient = $false; hint = 'GitHub 暂时限制了请求频率，请稍后重试。' } }
        '(?i)HTTP 404|repository not found' { return @{ category = 'github_repository'; transient = $false; hint = '找不到 GitHub 仓库或当前账号不可见，请核对仓库名称和登录账号。' } }
        '(?i)HTTP 403|write access.*not granted|permission.*denied|resource not accessible|insufficient.*permission' { return @{ category = 'permission'; transient = $false; hint = '当前账号缺少此操作的写入权限，请核对仓库或目标目录授权。' } }
        '(?i)jq:|failed to parse.*(?:jq|query)|unknown (?:flag|command)|accepts .* arg|cannot index|not defined' { return @{ category = 'command_arguments'; transient = $false; hint = '工具命令或结果解析参数不兼容，请检查 GitHub CLI 版本和发布工具。' } }
        '(?i)(?:✖|✘|×)\s+\d+\s+problems?|eslint.*--max-warnings' { return @{ category = 'lint'; transient = $false; hint = '代码检查（ESLint）未通过，请查看上方日志或本批次脱敏诊断中的具体文件和行号。' } }
        '(?i)FAILURE:\s+Build failed with an exception|Execution failed for task' { return @{ category = 'gradle_build'; transient = $false; hint = 'Android Gradle 构建失败，请查看上方日志或本批次脱敏诊断。' } }
        '(?i)webpack compiled with \d+ error|ERROR in \.\/src\/|TS\d{4}:' { return @{ category = 'js_build'; transient = $false; hint = '前端编译或 TypeScript 类型检查未通过，请查看上方日志或本批次脱敏诊断。' } }
        default { return @{ category = 'unknown'; transient = $false; hint = '底层工具返回了未分类错误，需要查看本批次的脱敏诊断。' } }
    }
}

function Get-MusicNativeFailure([string]$Label, [int]$Code, [string]$Details) {
    $info = Get-MusicNativeFailureInfo $Details
    "$Label 失败（退出码 $Code）：$($info.hint)"
}

function ConvertTo-MusicSafeDiagnostic([string]$Details) {
    $safe = $Details.Substring(0, [Math]::Min($Details.Length, 64000))
    $safe = [regex]::Replace($safe, '(?is)-----BEGIN [^-]*PRIVATE KEY-----.*?(?:-----END [^-]*PRIVATE KEY-----|$)', '[私钥已隐藏]')
    foreach ($variable in Get-ChildItem Env:) {
        if ($variable.Name -match '(?i)TOKEN|SECRET|PASSWORD|PASSWD|PRIVATE_KEY' -and $variable.Value.Length -gt 4) { $safe = $safe.Replace($variable.Value, '[凭据已隐藏]') }
    }
    $safe = [regex]::Replace($safe, '(?i)\b(?:Bearer|Basic)\s+[^\s"'']+', '[认证内容已隐藏]')
    $safe = [regex]::Replace($safe, '(?i)(["'']?(?:secretkey|secretid|password|passwd|access_token|token|authorization)["'']?\s*[:=]\s*)("[^"\r\n]*"|''[^''\r\n]*''|[^\s,;}]+)', '$1[凭据已隐藏]')
    $safe = [regex]::Replace($safe, '(?i)https?://[^\s"'']+', '[地址已隐藏]')
    $safe = [regex]::Replace($safe, '[A-Za-z0-9_+/=-]{32,}', '[长标识已隐藏]')
    $safe.Substring(0, [Math]::Min($safe.Length, 8000))
}

function New-MusicNativeError([string]$Label, [int]$Code, [string]$Details) {
    $info = Get-MusicNativeFailureInfo $Details
    $nativeError = [Management.Automation.RuntimeException]::new((Get-MusicNativeFailure $Label $Code $Details))
    $nativeError.Data['MusicNativeCode'] = $Code
    $nativeError.Data['MusicNativeCategory'] = $info.category
    $nativeError.Data['MusicNativeTransient'] = $info.transient
    $nativeError.Data['MusicNativeDiagnostic'] = ConvertTo-MusicSafeDiagnostic $Details
    $nativeError
}

function Get-MusicNode([hashtable]$Config) {
    $node = if ($Config.NodeHome) { Join-Path $Config.NodeHome 'node.exe' } else { 'node' }
    $node = Get-MusicToolPath $node 'Node.js'
    $version = Invoke-MusicNative $node @('--version') '检查 Node.js' -Quiet
    if ($version -notmatch '^v22\.') { throw "当前项目发布使用 Node.js 22，实际检测到 $version" }
    $node
}

function Get-MusicNpm([string]$Node) {
    $beside = Join-Path (Split-Path -Parent $Node) 'npm.cmd'
    if (Test-Path -LiteralPath $beside) { return $beside }
    Get-MusicToolPath 'npm.cmd' 'npm'
}

function Invoke-MusicEnvironment([hashtable]$Variables, [scriptblock]$Action) {
    $previous = @{}
    try {
        foreach ($key in $Variables.Keys) {
            $previous[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
            [Environment]::SetEnvironmentVariable($key, $Variables[$key], 'Process')
        }
        & $Action
    } finally {
        foreach ($key in $previous.Keys) {
            $previousValue = $previous[$key] ?? [NullString]::Value
            [Environment]::SetEnvironmentVariable($key, $previousValue, 'Process')
        }
    }
}

function Write-MusicBanner([string]$Title) {
    Write-Host ('=' * 42)
    Write-Host '  VisonCube Music 发布工具'
    Write-Host "  $Title"
    Write-Host ('=' * 42)
}

function Write-MusicSection([string]$Title) {
    Write-Host ''
    Write-Host ('-' * 42)
    Write-Host "  $Title"
}

function Read-MusicChoice([string]$Title, [string[]]$Options, [string]$Prompt = '选择') {
    Write-MusicSection $Title
    Write-Host ''
    foreach ($option in $Options) { Write-Host "  $option" }
    Write-Host ''
    Write-Host ('-' * 42)
    Write-Host "  $Prompt > " -NoNewline
    ([string](Read-Host)).Trim()
}

function Get-MusicErrorMessage([Management.Automation.ErrorRecord]$Record) {
    $message = $Record.Exception.Message
    if ($Record.Exception -is [Management.Automation.RuntimeException] -and $message -match '[\u3400-\u9fff]' -and $message -notmatch '(?i)Bearer\s|https?://[^\s/]+@|SecretKey|password\s*[:=]') { return $message }
    switch ($Record.CategoryInfo.Category) {
        'ObjectNotFound' { '找不到所需的文件、目录或命令。请核对当前步骤的路径。' }
        'PermissionDenied' { '无法访问所需文件或目录。请检查访问权限。' }
        'InvalidArgument' { '输入无效。请核对当前步骤的参数。' }
        'InvalidData' { '数据格式无效。请检查当前步骤使用的文件。' }
        'ReadError' { '读取失败。请检查文件是否可用。' }
        'WriteError' { '写入失败。请检查文件是否被占用以及磁盘剩余空间。' }
        default { '操作失败。请检查当前步骤的文件和配置。' }
    }
}

function Write-MusicStatus([hashtable]$Context, [string]$Status, [string]$Step, [string]$Message = '') {
    $color = switch ($Status) { '失败' { 'Red' } '成功' { 'Green' } '跳过' { 'DarkYellow' } default { 'Cyan' } }
    Write-Host "[$Status] $Step $Message" -ForegroundColor $color
    $Context.Steps.Add([ordered]@{ time = [DateTimeOffset]::Now.ToString('o'); status = $Status; step = $Step; message = $Message })
    if ($Context.Log) { Write-MusicJson $Context.Log @($Context.Steps.ToArray()) }
}

function Format-MusicDuration([TimeSpan]$Elapsed) {
    if ($Elapsed.TotalMinutes -ge 1) {
        return "$([int][Math]::Floor($Elapsed.TotalMinutes))m $($Elapsed.Seconds)s"
    }
    return ('{0:F1}s' -f $Elapsed.TotalSeconds)
}

function Invoke-MusicStep([hashtable]$Context, [string]$Label, [scriptblock]$Action) {
    Write-MusicStatus $Context '开始' $Label
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        $result = & $Action
        $timer.Stop()
        Write-MusicStatus $Context '成功' $Label "耗时 $(Format-MusicDuration $timer.Elapsed)"
        $result
    } catch {
        $timer.Stop()
        $failure = $_
        $message = Get-MusicErrorMessage $failure
        if ($failure.Exception.Data.Contains('MusicNativeCategory') -and $Context.Work) {
            try {
                [void][IO.Directory]::CreateDirectory($Context.Work)
                $diagnostic = Join-Path $Context.Work ('步骤-脱敏诊断-' + [guid]::NewGuid().ToString('N') + '.json')
                Write-MusicJson $diagnostic @{ step = $Label; exitCode = $failure.Exception.Data['MusicNativeCode']; category = $failure.Exception.Data['MusicNativeCategory']; detail = $failure.Exception.Data['MusicNativeDiagnostic'] }
                $message += " 脱敏诊断：$diagnostic"
            } catch { }
        }
        Write-MusicStatus $Context '失败' $Label "$message（耗时 $(Format-MusicDuration $timer.Elapsed)）"
        throw
    }
}

function Assert-MusicVersion([string]$Value) {
    if ($Value -notmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { throw "版本号需要采用 X.Y.Z 格式，当前值为 $Value" }
    [version]$Value
}

function Get-MusicSafeName([string]$Name) {
    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,149}$' -or $Name.EndsWith('.')) { throw '产物、源 ID 或目录名称包含无效字符。' }
    $Name
}

function Test-MusicUnderPath([string]$Root, [string]$Path) {
    $relative = [IO.Path]::GetRelativePath($Root, $Path)
    $relative -ne '.' -and -not [IO.Path]::IsPathRooted($relative) -and $relative -notmatch '^\.\.(?:[\\/]|$)'
}

function Get-MusicHttpsUrl([string]$Value) {
    $uri = $null
    if (-not [uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw '发布地址需要为 HTTPS，且不含账号、查询参数或片段。'
    }
    $uri
}
