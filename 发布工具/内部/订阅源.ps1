$script:MusicSourceMaxBytes = 2 * 1024 * 1024
$script:MusicSourceOperationNames = @{ add = '添加'; update = '更新'; remove = '删除'; set_default = '设置默认源' }

function Get-MusicSourceUri([string]$Value) {
    $uri = $null
    if (-not [uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https' -or -not $uri.Host -or $uri.UserInfo -or $uri.Fragment) {
        throw '订阅链接需要是直接返回 JS 的 HTTPS 地址，且不含内嵌账号或片段。'
    }
    $uri
}

function Get-MusicLinkedSource([uri]$Uri) {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.AutomaticDecompression = [Net.DecompressionMethods]::All
    $client = [Net.Http.HttpClient]::new($handler)
    $client.DefaultRequestHeaders.Add('Accept', 'application/javascript, text/javascript, text/plain, */*;q=0.5')
    $timeout = [Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(30))
    try {
        for ($redirect = 0; $redirect -le 4; $redirect++) {
            $response = $client.GetAsync($Uri, [Net.Http.HttpCompletionOption]::ResponseHeadersRead, $timeout.Token).GetAwaiter().GetResult()
            try {
                $status = [int]$response.StatusCode
                if ($status -in 301, 302, 303, 307, 308 -and $response.Headers.Location) {
                    $Uri = Get-MusicSourceUri ([uri]::new($Uri, $response.Headers.Location)).AbsoluteUri
                    continue
                }
                if ($status -ne 200) { throw "订阅链接返回 HTTP $status。" }
                if ($response.Content.Headers.ContentLength -gt $script:MusicSourceMaxBytes) { throw '订阅脚本超过 2 MiB。' }
                $stream = $response.Content.ReadAsStream($timeout.Token)
                $buffer = [byte[]]::new(8192)
                $body = [IO.MemoryStream]::new()
                try {
                    while (($read = $stream.ReadAsync($buffer, 0, $buffer.Length, $timeout.Token).GetAwaiter().GetResult()) -gt 0) {
                        if ($body.Length + $read -gt $script:MusicSourceMaxBytes) { throw '订阅脚本超过 2 MiB。' }
                        $body.Write($buffer, 0, $read)
                    }
                    return ,$body.ToArray()
                } finally { $body.Dispose() }
            } finally { $response.Dispose() }
        }
        throw '订阅链接重定向次数过多。'
    } catch [Net.Http.HttpRequestException], [OperationCanceledException], [IO.IOException] {
        throw '无法下载订阅链接。请检查链接可用性和网络。'
    } finally {
        $timeout.Dispose()
        $client.Dispose()
    }
}

function Get-MusicSourceChanges([hashtable]$Config, [object[]]$Entries, [string]$Base) {
    if (-not $Entries.Count) { throw '需要选择至少一项订阅源操作。' }
    $node = $null
    $changes = [ordered]@{}
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    foreach ($entry in $Entries) {
        if ($entry -isnot [System.Collections.IDictionary]) { throw '订阅源操作需要提供对象。' }
        $operation = $entry['operation'] ?? 'update'
        if ($operation -cnotin 'add', 'update', 'remove', 'set_default') { throw '订阅源操作填写 add、update、remove 或 set_default。' }
        $id = Get-MusicSafeName $entry['source_id']
        if ($changes.Contains($id)) { throw "同一批次的源 ID 重复 $id。更新已有源请选择更新操作。" }
        $changes[$id] = @{ operation = $operation }
        if ($operation -in 'remove', 'set_default') {
            if ($entry['script'] -or $entry['url']) { throw "删除或设置默认源只需源 ID $id。" }
            if ($entry['replacement_id']) { $changes[$id].replacement_id = Get-MusicSafeName $entry['replacement_id'] }
            continue
        }
        if ($entry.Contains('make_default')) {
            if ($entry.make_default -isnot [bool]) { throw 'make_default 需要为布尔值。' }
            $changes[$id].make_default = $entry.make_default
        }
        if ([bool]$entry['script'] -eq [bool]$entry['url']) { throw "请为 $id 选择一个本地 JS 文件或一个订阅链接。" }
        if ($entry['url']) {
            $bytes = Get-MusicLinkedSource (Get-MusicSourceUri $entry['url'])
            $changes[$id].origin_kind = 'url'
            $changes[$id].origin_url = [string]$entry['url']
            $changes[$id].origin_filename = 'source.js'
        } else {
            $path = Resolve-MusicPath $Base $entry['script']
            $file = Get-Item -LiteralPath $path
            if ($file.PSIsContainer -or $file.Length -lt 1 -or $file.Length -gt $script:MusicSourceMaxBytes) { throw "本地订阅脚本无效或超过 2 MiB $id。" }
            $bytes = [IO.File]::ReadAllBytes($file.FullName)
            $changes[$id].origin_kind = 'file'
            $changes[$id].origin_filename = $file.Name
        }
        if (-not $bytes.Length -or $bytes.Length -gt $script:MusicSourceMaxBytes) { throw "订阅脚本为空或超过 2 MiB $id。" }
        $text = $utf8.GetString($bytes).TrimStart([char]0xfeff)
        $header = [regex]::Match($text, '^/\*[\s\S]+?\*/')
        if (-not $header.Success) { throw "订阅脚本缺少客户端识别的脚本头 $id。" }
        $version = $entry['version']
        if (-not $version) { $version = [regex]::Match($header.Value, '(?m)^\s*\*?[ \t]*@version[ \t]+([^\s*]+)').Groups[1].Value }
        if ($version -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$') { throw "需要填写 $id 的版本，或在脚本头提供有效的 @version。" }
        $name = $entry['name']
        if ($operation -eq 'add' -and -not $name) { $name = [regex]::Match($header.Value, '(?m)^\s*\*?[ \t]*@name[ \t]+([^\r\n*]+)').Groups[1].Value.Trim() }
        if (($operation -eq 'add' -and -not $name) -or ($name -and ($name.Length -gt 100 -or $name -match '\p{C}'))) {
            throw "请为 $id 提供有效的音源显示名称。"
        }
        if (-not $node) { $node = Get-MusicNode $Config }
        $null = Invoke-MusicNative $node @('--check', '-') "检查订阅脚本语法 $id" -InputText $text -Quiet
        $published = $utf8.GetBytes($text)
        $changes[$id].version = $version
        $changes[$id].sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($published)).ToLowerInvariant()
        $changes[$id].data = [Convert]::ToBase64String($published)
        if ($name) { $changes[$id].name = $name }
    }
    $changes
}

function New-MusicSourceJob([hashtable]$Context) {
    $sources = $Context.Config.Sources
    if (-not $sources.ManifestPath -or -not $sources.ContentRoot -or -not $sources.FileField) {
        throw '请先核对并填写 Sources.ManifestPath、ContentRoot 和 FileField。'
    }
    if ($sources.AllowVariableCount -isnot [bool]) { throw 'Sources.AllowVariableCount 需要使用 $true 或 $false。' }
    @{
        operation = 'read'; kind = 'sources'; run = $Context.Id; path = $sources.ManifestPath
        entriesKey = $sources.EntriesKey; contentRoot = $sources.ContentRoot; fileField = $sources.FileField
        urlTemplate = $sources.ContentUrlTemplate; allowVariableCount = $sources.AllowVariableCount
        backupRoot = $sources.BackupRoot
    }
}

function Show-MusicSourceLocations([object[]]$Sources) {
    $count = if ($Sources) { $Sources.Count } else { 0 }
    Write-MusicSection "当前生效订阅源 $count 个"
    foreach ($source in $Sources) {
        Write-Host "  $($source.order)  $($source.source_id)  $($source['name'])  $($source.version)"
        if ($source['is_default']) { Write-Host '      默认源，供未单独分配的账号使用' }
        elseif ($source.Contains('is_enabled')) { Write-Host $(if ($source['is_enabled']) { '      已启用，随多源清单一起下发' } else { '      未启用到默认多源清单' }) }
        if ($source['assigned_users']) { Write-Host "      单独分配账号数 $($source.assigned_users)" }
        if ($source['file_name']) { Write-Host "      文件 $($source.file_name)" }
        if ($source['download_url']) { Write-Host "      下载链接 $($source.download_url)" }
    }
}

function Select-MusicSourceOperations([object[]]$Sources, [bool]$AccountCatalog = $false) {
    $operations = [Collections.Generic.List[object]]::new()
    Write-MusicSection '服务器当前订阅源'
    foreach ($source in $Sources) { Write-Host "  $($source.order)  $($source.source_id)  $($source['name'])  $($source.version)" }
    if ($AccountCatalog) { Write-Host '新客户端按启用清单接收多个源，账号单独分配保持原范围。默认源用于旧接口兼容。' }
    while ($true) {
        $choice = Read-MusicChoice "订阅源操作（已选 $($operations.Count) 项）" @(
            '1  添加', '2  更新', '3  删除', '4  查看并确认', '5  查看当前生效源'
            if ($AccountCatalog) { '6  设置默认源' }
            '0  取消'
        )
        if ($choice -eq '0') { return }
        if ($choice -eq '4') { return $operations.ToArray() }
        if ($choice -eq '5') { Show-MusicSourceLocations $Sources; continue }
        if ($choice -cnotin '1', '2', '3', '6' -or ($choice -eq '6' -and -not $AccountCatalog)) { Write-Host '[失败] 请输入菜单编号。'; continue }
        $operation = @{ '1' = 'add'; '2' = 'update'; '3' = 'remove'; '6' = 'set_default' }[$choice]
        $id = (Read-Host '输入源 ID').Trim()
        $existing = $Sources.source_id -ccontains $id
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,149}$' -or $id.EndsWith('.') -or
            ($operation -eq 'add') -eq $existing -or @($operations | Where-Object { $_.source_id -eq $id }).Count) {
            Write-Host '[失败] 源 ID 无效，或与已有源和本批次选择冲突。'
            continue
        }
        $entry = @{ operation = $operation; source_id = $id }
        $current = $Sources | Where-Object source_id -CEQ $id | Select-Object -First 1
        if ($operation -eq 'remove' -and $AccountCatalog -and ($current['is_default'] -or $current['assigned_users'])) {
            $replacement = (Read-Host '该源正在使用，输入替代源 ID，回车取消本项').Trim()
            if (-not $replacement) { continue }
            $entry.replacement_id = $replacement
        }
        if ($operation -in 'add', 'update') {
            $sourceType = Read-MusicChoice '脚本来源' @('1  本地 JS 文件', '2  HTTPS 订阅链接')
            switch ($sourceType) {
                '1' { $entry.script = (Read-Host '输入或拖入 JS 文件路径').Trim().Trim('"') }
                '2' { $entry.url = (Read-Host '输入 HTTPS 订阅链接').Trim() }
                default { Write-Host '[失败] 请选择 1 或 2。'; continue }
            }
            if (-not $entry['script'] -and -not $entry['url']) { continue }
            $entry.version = (Read-Host '输入版本，回车读取脚本的 @version').Trim()
            if ($operation -eq 'add') { $entry.name = (Read-Host '输入显示名称，回车读取脚本的 @name').Trim() }
            if ($AccountCatalog) { $entry.make_default = Select-MusicYes '是否设为默认源（保留账号单独分配）' }
        }
        $operations.Add($entry)
        Write-Host "[成功] 已选择$($script:MusicSourceOperationNames[$operation]) $id"
    }
}

function Get-MusicSourceVerificationToken([hashtable]$Config, [bool]$Interactive) {
    $tokenName = $Config.Sources.VerifyTokenEnvironment
    $token = if ($tokenName) { [Environment]::GetEnvironmentVariable($tokenName, 'Process') }
    if ($token) { return $token }
    if (-not $Interactive) {
        throw "请设置订阅验收环境变量 $tokenName，或直接运行 04 在终端登录 Music 账号。"
    }
    Write-MusicSection '订阅接口验收登录'
    Write-Host '登录 Music 账号，用于核对当前账号收到的订阅源。'
    $username = ([string](Read-Host '输入 Music 账号或邮箱，回车取消')).Trim()
    if (-not $username) { throw '账号未填写，已取消订阅验收登录。' }
    $password = Read-Host '输入 Music 密码' -AsSecureString
    if (-not $password -or -not $password.Length) {
        if ($password) { $password.Dispose() }
        throw '密码未填写，已取消订阅验收登录。'
    }
    $pointer = [IntPtr]::Zero
    $credentials = $null
    $body = $null
    try {
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($password)
        $credentials = @{ username = $username; password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
        $body = ConvertTo-Json -InputObject $credentials -Compress
        $base = (Get-MusicHttpsUrl $Config.Server.ApiBaseUrl).AbsoluteUri.TrimEnd('/')
        $response = Invoke-MusicWebRequest ([uri]"$base/api/auth/login") 'Post' @{ Accept = 'application/json' } -Body $body
        switch ([int]$response.StatusCode) {
            200 { }
            { $_ -in 401, 403 } { throw '登录未通过，请核对账号、密码和账号状态。' }
            429 { throw '登录请求过于频繁，请稍后再试。' }
            default { throw "订阅验收登录失败（HTTP $($response.StatusCode)）。请检查账号服务。" }
        }
        try { $session = $response.Content | ConvertFrom-Json -AsHashtable } catch { throw '账号服务返回的登录数据无效。' }
        if ($session -isnot [System.Collections.IDictionary] -or $session['token'] -isnot [string] -or
            -not $session['token'] -or $session.token -match '\s') { throw '账号服务没有返回有效的登录令牌。' }
        Write-Host '[成功] Music 账号已登录，登录状态用于本次订阅验收。'
        return $session.token
    } finally {
        $body = $null
        if ($credentials) { $credentials.Clear() }
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        $password.Dispose()
    }
}

function Test-MusicSourceEndpoint([hashtable]$Config, [string]$Token, [object[]]$Expected, [hashtable]$Context) {
    $base = (Get-MusicHttpsUrl $Config.Server.ApiBaseUrl).AbsoluteUri.TrimEnd('/')
    $endpoint = $Config.Sources.ManifestEndpoint
    if (-not $endpoint.StartsWith('/') -or $endpoint.StartsWith('//') -or $endpoint -match '[?#\s]') { throw '订阅验收接口应填写以单个 / 开头的接口路径。' }
    $manifestUrl = [uri]"$base$endpoint"
    $authorization = @{ Authorization = "Bearer $Token"; 'Cache-Control' = 'no-cache'; Accept = 'application/json' }
    $response = Invoke-MusicWebRequest $manifestUrl 'Get' $authorization
    if ($response.StatusCode -ne 200) { throw "订阅清单接口返回 HTTP $($response.StatusCode)。" }
    $manifest = $response.Content | ConvertFrom-Json -AsHashtable
    $bundle = $manifest.ContainsKey('sources')
    $actualSources = @(if ($bundle) { $manifest.sources } else { $manifest })
    $verify = @($Expected)
    if ($bundle -and $Expected.Count -and $Expected[0].Contains('is_default')) {
        $profile = Invoke-MusicWebRequest ([uri]"$base/api/auth/me") 'Get' $authorization
        if ($profile.StatusCode -ne 200) { throw '无法确认订阅验收账号，请重新登录。' }
        $user = $profile.Content | ConvertFrom-Json -AsHashtable
        if ($user['id'] -isnot [long] -and $user['id'] -isnot [int]) { throw '验收账号编号格式无效。' }
        $scopeJob = New-MusicSourceJob $Context
        $scopeJob.operation = 'verify'
        $scopeJob.verificationUserId = $user.id
        $scope = Invoke-MusicSshJob $Config $scopeJob
        $verify = @($scope.sources)
        foreach ($entry in $verify) {
            $planned = @($Expected | Where-Object source_id -CEQ $entry.source_id)
            if ($planned.Count -ne 1) { throw '账号分配引用了本次清单以外的订阅源。' }
            foreach ($key in 'name', 'version', 'revision', 'sha256', 'max_size') {
                if ($entry[$key] -ne $planned[0][$key]) { throw "验收期间订阅清单已变化，请刷新后重试 $($entry.source_id)。" }
            }
        }
    }
    if ($manifest['schema_version'] -ne 1 -or ($endpoint -eq '/api/music-sources' -and -not $bundle) -or
        ($bundle -and ($manifest.sources -isnot [array] -or $actualSources.Count -ne $verify.Count))) {
        throw "订阅接口返回的清单与验收账号应收到的 $($verify.Count) 个源不一致。"
    }
    if (-not $bundle) {
        $verify = @($Expected | Where-Object { $_.source_id -ceq $manifest['source_id'] })
        if ($verify.Count -ne 1) { throw '账号接口返回了清单以外的订阅源。' }
    }
    foreach ($entry in $verify) {
        $current = @($actualSources | Where-Object { $_.source_id -ceq $entry.source_id })
        if ($current.Count -ne 1) { throw "订阅源缺失或重复 $($entry.source_id)" }
        if ($current[0]['schema_version'] -ne 1 -or -not $current[0]['name']) { throw "订阅接口的源记录不完整 $($entry.source_id)" }
        foreach ($key in 'name', 'version', 'revision', 'order', 'sha256', 'max_size') {
            if (-not $bundle -and $key -eq 'order') { continue }
            if ($entry.Contains($key) -and $current[0][$key] -ne $entry[$key]) { throw "订阅源数据未生效 $($entry.source_id) $key" }
        }
        $url = Get-MusicSourceUri $current[0].content_url
        $headers = @{ Accept = 'application/javascript'; 'Cache-Control' = 'no-cache' }
        if ($url.Authority -ceq $manifestUrl.Authority) { $headers.Authorization = "Bearer $Token" }
        $file = Join-Path $Context.Work "$([guid]::NewGuid().ToString('N')).source"
        try {
            $download = Invoke-MusicWebRequest $url 'Get' $headers -OutFile $file
            if ($download.StatusCode -ne 200 -or (Get-Item -LiteralPath $file).Length -gt $entry.max_size -or
                (Get-MusicHash $file) -ne $entry.sha256) { throw "订阅源下载校验失败 $($entry.source_id)" }
        } finally {
            if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
        }
    }
}

function Invoke-MusicSubscription([hashtable]$Context, [string]$ChangesPath, [bool]$Preview, [bool]$Apply, [bool]$List) {
    $config = $Context.Config
    $prior = $null
    $view = $null
    if ($List -or -not ($ChangesPath -or $Preview -or $Apply)) {
        $sources = $config.Sources
        if (-not $sources.ManifestPath) { throw "请在 $($config.ConfigFile) 设置 Sources.ManifestPath。可双击 00-配置发布工具.bat。" }
        if ($List -and $Preview) { Write-Host "[预演] 读取服务器订阅源清单 $($sources.ManifestPath)"; return }
        $inspect = @{ kind = 'sources'; operation = 'list'; path = $sources.ManifestPath; entriesKey = $sources.EntriesKey; fileField = $sources.FileField }
        $view = Invoke-MusicStep $Context '读取当前生效订阅源' { Invoke-MusicSshJob $config $inspect }
        if ($List) { Show-MusicSourceLocations $view.sources; return }
    }
    if ($ChangesPath) {
        $resolved = Resolve-Path -LiteralPath $ChangesPath -ErrorAction SilentlyContinue
        if (-not $resolved) { throw "找不到订阅源变更文件 $ChangesPath。" }
        $file = $resolved.Path
        $entries = Read-MusicJson $file
        if ($entries -isnot [array]) { throw '订阅源变更文件需要使用 JSON 数组。' }
        $base = Split-Path -Parent $file
    } else {
        if ($Preview -or $Apply) { throw '请用 -ChangesPath 提供变更文件，或直接运行进入菜单。' }
        $entries = @(Select-MusicSourceOperations $view.sources ($view['format'] -eq 'account'))
        if (-not $entries.Count) { Write-MusicStatus $Context '跳过' '订阅源操作' '未提交变更。'; return }
        $base = (Get-Location).Path
    }
    $changes = Invoke-MusicStep $Context '校验选定的订阅源操作及脚本' { Get-MusicSourceChanges $config $entries $base }
    $counts = @('add', 'update', 'remove', 'set_default' | ForEach-Object {
        $operation = $_
        "$($script:MusicSourceOperationNames[$operation]) $(@($changes.Values | Where-Object operation -eq $operation).Count) 项"
    }) -join '、'
    Write-MusicSection "本次订阅源操作 $counts"
    Write-Host "SSH 目标 $($config.Server.Target)  清单 $($config.Sources.ManifestPath)"
    if ($Preview) {
        foreach ($id in $changes.Keys) {
            $change = $changes[$id]
            $detail = if ($change.operation -in 'add', 'update') { "  版本 $($change.version)  SHA-256 $($change.sha256)" }
            Write-Host "  $($script:MusicSourceOperationNames[$change.operation]) $id$detail"
        }
        Write-MusicStatus $Context '跳过' '订阅上线' '预演完成，已校验输入和脚本。'
        return
    }
    $token = Get-MusicSourceVerificationToken $config (-not $Apply)
    $job = New-MusicSourceJob $Context
    if (-not $prior) { $prior = Invoke-MusicStep $Context '读取服务器订阅源' { Invoke-MusicSshJob $config $job } }
    if ($view -and $view.expected -cne $prior.expected) { throw '选源期间清单已发生变化，请重新查看后操作。' }
    $job.expected = $prior.expected
    $job.operation = 'plan'
    $job.changes = $changes
    $plan = Invoke-MusicStep $Context '校验变更后的完整订阅清单' { Invoke-MusicSshJob $config $job }
    if (-not $plan.changed) { Write-MusicStatus $Context '跳过' '订阅上线' '所选源已是目标版本和内容。'; return }
    foreach ($id in $changes.Keys) {
        $before = $prior.sources | Where-Object source_id -CEQ $id | Select-Object -First 1
        $after = $plan.sources | Where-Object source_id -CEQ $id | Select-Object -First 1
        $detail = switch ($changes[$id].operation) {
            'add' { "版本 $($after.version)   排序 $($after.order)" }
            'update' { "版本 $($before.version) → $($after.version)" }
            'remove' { "原版本 $($before.version)   原排序 $($before.order)" }
            'set_default' { '作为未单独分配账号的默认源' }
        }
        Write-Host "  $($script:MusicSourceOperationNames[$changes[$id].operation]) $id  $detail"
    }
    Write-Host "订阅源数量 $($prior.sources.Count) → $($plan.sources.Count)"
    if (-not $Apply -and -not (Select-MusicYes '确认上线以上订阅源操作')) { Write-MusicStatus $Context '跳过' '订阅发布' '已取消。'; return }
    Open-MusicRun $Context
    Invoke-MusicStep $Context '核对当前订阅接口和脚本' { Test-MusicSourceEndpoint $config $token $prior.sources $Context }
    Invoke-MusicStep $Context '发布并验证新订阅清单' {
        Invoke-MusicManifestActivation $Context $job { param($result) Test-MusicSourceEndpoint $config $token $result.sources $Context }
    }
    Write-MusicSection '执行结果'
    Write-MusicStatus $Context '成功' '订阅源操作完成' "本次提交 $counts，当前已生效 $($plan.sources.Count) 个源。"
}
