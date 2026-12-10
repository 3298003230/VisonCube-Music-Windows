#Requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$BackendModule,
    [Parameter(Mandatory)][string]$ArtifactDirectory,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$PythonCommand = 'python'
)
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    param($backendModule, $artifactDirectory, $outputDirectory, $pythonCommand)
    [void][IO.Directory]::CreateDirectory($outputDirectory)
    $config = Get-MusicConfig ''
    $projects = @('Windows', 'Android' | ForEach-Object { Get-MusicProject $config $_ })
    $bundles = @(Get-MusicReleaseBundles $config $projects $artifactDirectory -UseRecordedVersion)
    $context = @{ Config = $config; Id = 'contract-fixture'; Work = $outputDirectory; Log = ''; Steps = [Collections.Generic.List[object]]::new() }
    $job = New-MusicLiveJob $context $bundles @{ Windows = 'contract test'; Android = 'contract test' }
    $jobFile = Join-Path $outputDirectory '实际发布任务.json'
    $reportFile = Join-Path $outputDirectory '真实后端契约结果.json'
    Write-MusicJson $jobFile $job
    $python = Get-MusicToolPath $pythonCommand 'Python 3'
    $null = Invoke-MusicNative $python @('-B', (Join-Path $script:ToolRoot '测试/后端发布契约测试.py'), '--backend-module', $backendModule, '--job', $jobFile, '--report', $reportFile) '执行真实后端发布契约' -Quiet
    $report = Read-MusicJson $reportFile
    if (-not $report.success) { throw '真实后端契约测试失败。' }
    $fixture = @{ Mode = 'fixed'; Requests = 0 }
    function Invoke-MusicWebRequest($Uri, $Method, $Headers, $OutFile) {
        $fixture.Requests++
        if ($Uri.AbsolutePath -match '^/api/releases/(music-windows|music-android)$') {
            $client = $Matches[1]
            $response = if ($fixture.Mode -eq 'legacy' -and $client -eq 'music-windows') { $report.legacy_api } else { $report.fixed_api[$client] }
            return @{ StatusCode = 200; Content = (ConvertTo-Json -InputObject $response -Depth 10) }
        }
        foreach ($bundle in $bundles) {
            foreach ($asset in $bundle.assets) {
                if ($Uri.AbsoluteUri -cne "$($bundle.publicUrl)/$($asset.name)") { continue }
                if ($Method -eq 'Head') { return @{ StatusCode = 200; Headers = @{ 'Content-Length' = [string]$asset.size } } }
                if ($Headers -and $Headers['Range']) { return @{ StatusCode = 206; Headers = @{ 'Content-Range' = "bytes 0-0/$($asset.size)" } } }
                if ($OutFile) { [IO.File]::Copy((Join-Path $bundle.folder $asset.name), $OutFile); return @{ StatusCode = 200 } }
            }
        }
        throw '集成验收遇到未映射的请求，已阻止联网。'
    }
    $config.Server.ApiBaseUrl = 'https://client-contract.test'
    $config.Server.WebsiteApiBaseUrl = 'https://website-contract.test'
    Test-MusicLiveRelease $context $job.updates $bundles
    Write-Host "[通过] 实际发布任务经真实后端模块生成接口结果，再由正式 PowerShell 发布校验入口验证（$($report.tests) 项后端契约测试）。"
    $fixture.Mode = 'legacy'; $caught = $false
    try { Test-MusicLiveRelease $context $job.updates $bundles } catch { if ($_.Exception.Message -notmatch '版本专用 feed') { throw }; $caught = $true }
    if (-not $caught) { throw '集成验收没有识别旧后端清单的 feed 错误。' }
    Write-Host '[通过] 旧字段写法在真实后端中复现 feed 不匹配，新写法通过同一正式校验入口。'
} $BackendModule $ArtifactDirectory $OutputDirectory $PythonCommand
