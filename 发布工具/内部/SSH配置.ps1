function Get-MusicSshPublicIdentity([hashtable]$Config) {
    if ($Config.Server.Target -notmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw 'Server.Target 需要是 SSH 主机别名或 user@host。' }
    $ssh = Get-MusicToolPath $Config.Server.SshCommand 'OpenSSH'
    $arguments = @('-G')
    if ($Config.Server.SshConfig) { $arguments += '-F', $Config.Server.SshConfig }
    $arguments += $Config.Server.Target
    $effective = Invoke-MusicNative $ssh $arguments '读取 SSH 实际用户与身份配置' -Quiet
    $settings = @{}
    foreach ($line in ($effective -split '\r?\n')) {
        $pair = $line -split ' ', 2
        if ($pair.Count -eq 2 -and $pair[0] -in 'user', 'hostname', 'port') { $settings[$pair[0]] = $pair[1] }
    }
    if (-not $settings['user']) { throw '没有从 SSH 配置中取得实际登录用户，请核对 Server.SshConfig。' }
    $candidates = @(foreach ($line in ($effective -split '\r?\n')) {
        if ($line -match '^identityfile (.+)$') {
            $identity = $Matches[1]
            if ($identity.StartsWith('~/')) { $identity = Join-Path ([Environment]::GetFolderPath('UserProfile')) $identity.Substring(2) }
            $public = $identity + '.pub'
            if (Test-Path -LiteralPath $public -PathType Leaf) { [IO.Path]::GetFullPath($public) }
        }
    })
    $candidates = @($candidates | Select-Object -Unique)
    if (-not $candidates.Count) { throw '没有找到当前 SSH 身份对应的 .pub 公钥文件。请先在个人 SSH 配置中设置可用的 IdentityFile。' }
    $publicPath = $candidates[0]
    if ($candidates.Count -gt 1) {
        $options = @(for ($index = 0; $index -lt $candidates.Count; $index++) { "$($index + 1)  $($candidates[$index])" })
        $choice = Read-MusicChoice '选择本次授权的公钥' $options '输入编号（回车取消）'
        $number = 0
        if (-not [int]::TryParse($choice, [ref]$number) -or $number -lt 1 -or $number -gt $candidates.Count) { throw '未选择有效公钥，已取消配置。' }
        $publicPath = $candidates[$number - 1]
    }
    $key = [IO.File]::ReadAllText($publicPath).Trim()
    if ($key -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521))\s+([A-Za-z0-9+/]+={0,2})(?:[ \t]+[^\r\n]+)?$') { throw '所选文件不是有效的单行 SSH 公钥，不能使用私钥或多条授权记录。' }
    try { $blob = [Convert]::FromBase64String($Matches[2]) } catch { throw '公钥编码无效。' }
    $fingerprint = 'SHA256:' + [Convert]::ToBase64String([Security.Cryptography.SHA256]::HashData($blob)).TrimEnd('=')
    @{ Tool = $ssh; User = $settings.user; HostName = $settings.hostname; Port = $settings.port; PublicPath = $publicPath; PublicKey = $key; Fingerprint = $fingerprint }
}

function Invoke-MusicSshSetup([hashtable]$Config) {
    $identity = Get-MusicSshPublicIdentity $Config
    $context = @{ Config = $Config; Id = ('ssh-setup-' + [guid]::NewGuid().ToString('N')); Work = ''; Log = ''; Steps = [Collections.Generic.List[object]]::new() }
    $context.Work = Join-Path $Config.WorkRoot $context.Id
    Write-MusicSection '服务器免密登录配置'
    Write-Host "SSH 目标 $($Config.Server.Target)  实际用户 $($identity.User)"
    Write-Host "公钥文件 $($identity.PublicPath)"
    Write-Host "公钥指纹 $($identity.Fingerprint)"
    Write-Host '仅向此用户追加本机公钥并核对 SSH 文件权限，保留其他公钥和现有限制。'
    Write-Host '连接后请在当前终端输入服务器 SSH 登录密码，输入时不会显示；密码不会保存到配置或日志。'
    if (-not (Select-MusicYes '开始配置服务器免密登录')) { Write-Host '[跳过] 已取消。'; return }
    Open-MusicRun $context
    $helper = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '配置服务器公钥.py')))
    $payload = @{ helper = $helper; job = @{ user = $identity.User; public_key = $identity.PublicKey; fingerprint = $identity.Fingerprint } }
    $command = 'python3 -B -c ''import base64,io,json,sys;p=json.load(sys.stdin);sys.stdin=io.StringIO(json.dumps(p["job"]));exec(compile(base64.b64decode(p["helper"]),"<visoncube-ssh-setup>","exec"),{"__name__":"__main__"})'''
    $arguments = @('-T', '-o', 'BatchMode=no', '-o', 'NumberOfPasswordPrompts=1', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=12')
    if ($Config.Server.SshConfig) { $arguments += '-F', $Config.Server.SshConfig }
    $arguments += $Config.Server.Target, $command
    Invoke-MusicStep $context '通过服务器登录授权本机公钥' {
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $identity.Tool
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $false
        $start.RedirectStandardInput = $true
        $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
        # 标准输出和错误保留在当前交互终端，SSH 从控制台读取密码，不捕获认证输入。
        foreach ($argument in $arguments) { $start.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $start
        try {
            [void]$process.Start()
            $inputFailed = $false
            try { $process.StandardInput.Write((ConvertTo-Json -InputObject $payload -Depth 10 -Compress)) } catch { $inputFailed = $true }
            finally { try { $process.StandardInput.Close() } catch { $inputFailed = $true } }
            $process.WaitForExit()
            if ($process.ExitCode -ne 0) { throw "服务器公钥配置未完成（退出码 $($process.ExitCode)）。请核对本终端的 SSH 登录结果；服务器配置尚未验收通过。" }
            if ($inputFailed) { throw '服务器公钥配置任务没有完整送达，请重新核对连接。' }
        } finally { $process.Dispose() }
    }
    $result = Invoke-MusicStep $context '实际核对免密登录及 Music 发布清单读取' {
        Invoke-MusicSshJob $Config @{ operation = 'read'; kind = 'release'; path = $Config.Server.CatalogPath; entriesKey = $Config.Server.CatalogEntriesKey; clients = @('music-windows', 'music-android') }
    }
    foreach ($client in 'music-windows', 'music-android') { Write-Host "[核对] $client $($result.records[$client].version)" }
    Write-MusicStatus $context '成功' '服务器免密登录配置已验收' '已使用原发布入口实际读取清单；可继续运行 03。'
}
