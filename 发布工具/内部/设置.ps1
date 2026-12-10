function Get-MusicAndroidSigningIssue([hashtable]$Config) {
    $directory = $Config.Android.SigningDirectory
    if ($directory -and (Test-Path -LiteralPath (Join-Path $directory 'keystore.properties') -PathType Leaf)) { return }
    if ($directory) { return "当前签名目录找不到 keystore.properties $directory。请在 $($Config.ConfigFile) 更正 Android.SigningDirectory。" }
    "Android 原签名目录尚未配置。请打开 00-配置发布工具.bat，在 $($Config.ConfigFile) 的 Android.SigningDirectory 填入含 keystore.properties 的目录。"
}

function Show-MusicSettings([string]$Path) {
    Write-MusicSection '本机配置状态'
    Write-Host "本地配置文件 $Path"
    $exists = Test-Path -LiteralPath $Path -PathType Leaf
    $config = Get-MusicConfig $Path -AllowMissing
    if (-not $exists) { Write-Host '配置文件待创建。选择「打开本地配置」可以从模板创建。' }
    Write-Host "安装包目录 $($config.ArtifactRoot)"
    Write-Host "工作目录 $($config.WorkRoot)"
    Write-Host "服务器发布清单 $($config.Server.CatalogPath)"
    Write-Host "订阅源清单 $($config.Sources.ManifestPath)"
    Write-Host "订阅脚本目录 $($config.Sources.ContentRoot)"
    Write-Host "订阅事务备份 $($config.Sources.BackupRoot)"
    Write-Host "订阅验收接口 $($config.Sources.ManifestEndpoint)"
    try {
        $git = Get-MusicToolPath $config.Git.Command 'Git'
        $null = Invoke-MusicNative $git @('--version') '检查 Git' -Quiet
        Write-Host "[已就绪] Git $git"
    } catch { Write-Host "[待配置] $(Get-MusicErrorMessage $_)" }
    try {
        $node = Get-MusicNode $config
        Write-Host "[已就绪] Node.js $node"
    } catch { Write-Host "[待配置] $(Get-MusicErrorMessage $_)" }
    if ('Android' -in @(Get-MusicAvailablePlatforms $config)) {
        try {
            $android = Get-MusicAndroidTools $config
            Write-Host "[已就绪] Android SDK $($android.Sdk)"
        } catch { Write-Host "[待配置] $(Get-MusicErrorMessage $_)" }
        $signing = Get-MusicAndroidSigningIssue $config
        if ($signing) { Write-Host "[待配置] $signing" } else { Write-Host '[已填写] Android 原签名目录' }
    }
    $groups = [ordered]@{
        'COS 存储桶别名' = [bool]$config.Cos.BucketAlias
        'GitHub Windows 工作副本' = [bool]$config.Git.Windows.Checkout
        'GitHub Android 工作副本' = [bool]$config.Git.Android.Checkout
        '发布服务器入口和清单' = [bool]($config.Server.Target -and $config.Server.CatalogPath)
        '订阅源清单路径' = [bool]$config.Sources.ManifestPath
        '订阅源编辑所需目录和字段' = [bool]($config.Sources.ContentRoot -and $config.Sources.FileField)
    }
    foreach ($key in $groups.Keys) {
        $status = if ($groups[$key]) { '已填写' } else { '待配置' }
        Write-Host "[$status] $key"
    }
    $tokenName = $config.Sources.VerifyTokenEnvironment
    $tokenReady = $tokenName -and [bool][Environment]::GetEnvironmentVariable($tokenName, 'Process')
    if ($tokenReady) { Write-Host "[已填写] 订阅源接口验收登录环境变量 $tokenName" }
    else { Write-Host '[可登录] 编辑订阅源时可在 04 终端登录 Music 账号。只读查看使用 SSH。' }
    $platforms = @(Get-MusicAvailablePlatforms $config)
    if ($platforms.Count) {
        $issues = @(Get-MusicReleaseIssues $config $platforms @('COS', 'Live', 'Git', 'GitHubRelease'))
        if ($issues.Count) {
            Write-MusicSection '发布前待补项目'
            foreach ($issue in $issues) { Write-Host "[待配置] $issue" }
        } else { Write-Host '[已就绪] 所有发布渠道的本机工具和配置检查通过。远端连接和写入权限将在上传前检查。' }
    }
}

function Invoke-MusicSettings([string]$ConfigPath, [bool]$Preview, [bool]$Apply) {
    $path = Get-MusicConfigPath $ConfigPath
    if ($Preview) { Show-MusicSettings $path; return }
    if (-not $Apply) {
        $choice = Read-MusicChoice '配置操作' @('1  打开本地配置', '2  检查当前配置', '3  配置服务器免密登录', '0  取消') '选择（回车打开配置）'
        switch ($choice) {
            { $_ -in '', '1' } { }
            '2' { Show-MusicSettings $path; return }
            '3' { Invoke-MusicSshSetup (Get-MusicConfig $path); return }
            '0' { Write-Host '[跳过] 已取消。'; return }
            default { throw '请输入 1、2、3 或 0。' }
        }
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        [IO.File]::Copy((Join-Path $script:ToolRoot '发布配置示例.psd1'), $path, $false)
        Write-Host "[成功] 已创建本地配置 $path"
    } else { Write-Host "本地配置 $path" }
    if (-not $Apply) { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $path + '"') }
}
