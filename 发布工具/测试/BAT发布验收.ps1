#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ArtifactDirectory,
    [string]$ConfigPath,
    [string]$OutputDirectory,
    [string]$CompilerCommand
)

$ErrorActionPreference = 'Stop'
$toolRoot = Split-Path -Parent $PSScriptRoot
$module = Import-Module (Join-Path $toolRoot '内部/MusicRelease.psm1') -Force -PassThru
& $module {
    param($artifactDirectory, $configPath, $outputDirectory, $compilerCommand)
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Quote-Data([string]$Value) { "'" + $Value.Replace("'", "''") + "'" }
    $config = Get-MusicConfig $configPath
    $artifactDirectory = (Resolve-Path -LiteralPath $artifactDirectory).Path
    $buildRecord = Read-MusicJson (Join-Path $artifactDirectory '构建记录.json')
    Check ($buildRecord.platforms.Contains('Windows') -and $buildRecord.platforms.Contains('Android')) '交互验收需要包含 Windows 和 Android 的真实构建批次。'
    $outputDirectory = if ($outputDirectory) { [IO.Path]::GetFullPath($outputDirectory) } else { Join-Path $config.WorkRoot ('bat-acceptance-' + [guid]::NewGuid().ToString('N')) }
    Check (-not (Test-Path -LiteralPath $outputDirectory)) '验收目录已经存在，请使用新的目录。'
    [void][IO.Directory]::CreateDirectory($outputDirectory)
    if (-not $compilerCommand) { $compilerCommand = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe' }
    $compiler = Get-MusicToolPath $compilerCommand '本机 C# 编译器（仅用于隔离验收）'
    $source = Join-Path $outputDirectory 'ControlledReleaseEndpoint.cs'
    $fixtureExe = Join-Path $outputDirectory 'ControlledReleaseEndpoint.exe'
    $fixtureCode = @'
using System;
using System.IO;
using System.Text;
class ControlledReleaseEndpoint {
    static int Main(string[] args) {
        Console.OutputEncoding = new UTF8Encoding(false);
        string root = Environment.GetEnvironmentVariable("VISONCUBE_TEST_CLI_STATE");
        string mode = Environment.GetEnvironmentVariable("VISONCUBE_TEST_CLI_MODE");
        if (String.IsNullOrEmpty(root) || !Directory.Exists(root)) return 99;
        if (args.Length > 1 && args[0] == "api") {
            string client = args[1].Contains("Android") ? "android" : "windows";
            string countFile = Path.Combine(root, client + ".count");
            int count = File.Exists(countFile) ? Int32.Parse(File.ReadAllText(countFile)) + 1 : 1;
            File.WriteAllText(countFile, count.ToString());
            File.AppendAllText(Path.Combine(root, "calls.txt"), "github-read " + client + "\n");
            if (mode == "silent") return 1;
            if (mode == "eof" || (mode == "recover" && count <= 2)) {
                Console.Error.WriteLine("Get https://api.github.com/repos/fixture/test: EOF"); return 1;
            }
            if (mode == "auth") { Console.Error.WriteLine("HTTP 401: Bad credentials"); return 1; }
            Console.WriteLine(mode == "denied" ? "false" : "true"); return 0;
        }
        if (Array.IndexOf(args, "BatchMode=yes") >= 0) {
            string job = Console.In.ReadToEnd();
            File.AppendAllText(Path.Combine(root, "calls.txt"), "ssh-read\n");
            if (job.Length < 32767) return 98;
            Console.WriteLine("{\"ok\":false,\"error\":\"BAT验收：受控清单读取失败，已阻止上传\"}"); return 0;
        }
        File.AppendAllText(Path.Combine(root, "calls.txt"), "unexpected-write-command\n");
        Console.Error.WriteLine("BAT acceptance blocked an unexpected command."); return 97;
    }
}
'@
    Write-MusicFile $source $fixtureCode
    $null = Invoke-MusicNative $compiler @('/nologo', '/target:exe', ('/out:' + $fixtureExe), $source) '编译隔离验收程序' -Quiet
    $testConfig = Join-Path $outputDirectory '验收配置.psd1'
    $work = Join-Path $outputDirectory '运行批次'
    # 只引用已有源码和签名资料的位置。COS、SSH 和 gh 均使用不联网的受控 EXE。
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('@{')
    foreach ($pair in @(@('MusicRoot', $config.MusicRoot), @('WorkRoot', $work), @('ArtifactRoot', (Split-Path -Parent $artifactDirectory)),
        @('BackupRoot', (Join-Path $outputDirectory 'backups')), @('NodeHome', $config.NodeHome))) { $lines.Add("  $($pair[0]) = $(Quote-Data $pair[1])") }
    $lines.Add("  Network = @{ ProxyUrl = $(Quote-Data $config.Network.ProxyUrl) }")
    $lines.Add("  Android = @{ SdkRoot = $(Quote-Data $config.Android.SdkRoot); JavaHome = $(Quote-Data $config.Android.JavaHome); SigningDirectory = $(Quote-Data $config.Android.SigningDirectory) }")
    $lines.Add("  Cos = @{ Command = $(Quote-Data $fixtureExe); BucketAlias = 'fixture'; PublicBaseUrl = 'https://release-fixture.invalid' }")
    $lines.Add("  Server = @{ SshCommand = $(Quote-Data $fixtureExe); SshConfig = ''; Target = 'release-fixture.invalid'; CatalogPath = '/fixture/releases.json'; ApiBaseUrl = 'https://release-fixture.invalid'; WebsiteApiBaseUrl = 'https://release-fixture.invalid' }")
    $lines.Add("  Git = @{ Command = $(Quote-Data $config.Git.Command); GitHubCommand = $(Quote-Data $fixtureExe)")
    foreach ($platform in 'Windows', 'Android') { $repo = $config.Git[$platform]; $lines.Add("    $platform = @{ Checkout = $(Quote-Data $repo.Checkout); Repository = $(Quote-Data $repo.Repository); BaseBranch = $(Quote-Data $repo.BaseBranch) }") }
    $lines.Add('  }'); $lines.Add('}')
    Write-MusicFile $testConfig ($lines -join "`n")
    $bat = Join-Path $script:ToolRoot '03-发布版本.bat'
    Check (($bat + $testConfig) -notmatch '["%!\r\n]') '验收路径含有 CMD 特殊展开字符，请换一个目录。'
    $results = [Collections.Generic.List[object]]::new()
    foreach ($case in @(
        @{ Mode = 'denied'; Inputs = @('3', '1', $artifactDirectory, 'y'); Expected = '没有.*写入权限'; Reads = 1; Ssh = 0 },
        @{ Mode = 'eof'; Inputs = @('3', '1', $artifactDirectory, 'y'); Expected = '连接提前结束'; Reads = 3; Ssh = 0 },
        @{ Mode = 'silent'; Inputs = @('3', '1', $artifactDirectory, 'y'); Expected = '没有返回错误详情'; Reads = 3; Ssh = 0 },
        @{ Mode = 'auth'; Inputs = @('3', '1', $artifactDirectory, 'y'); Expected = 'GitHub 登录不可用'; Reads = 1; Ssh = 0 },
        @{ Mode = 'recover'; Inputs = @('3', '2', '1,2,4', $artifactDirectory, 'y'); Expected = '受控清单读取失败'; Reads = 6; Ssh = 1 }
    )) {
        $caseRoot = Join-Path $outputDirectory $case.Mode
        [void][IO.Directory]::CreateDirectory($caseRoot)
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $env:ComSpec
        $start.Arguments = '/d /s /c ""' + $bat + '" -ConfigPath "' + $testConfig + '""'
        $start.UseShellExecute = $false; $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
        $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false); $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false); $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
        $start.Environment['VISONCUBE_MUSIC_PWSH'] = Join-Path $PSHOME 'pwsh.exe'
        $start.Environment['VISONCUBE_TEST_CLI_STATE'] = $caseRoot
        $start.Environment['VISONCUBE_TEST_CLI_MODE'] = $case.Mode
        $process = [Diagnostics.Process]::new(); $process.StartInfo = $start
        Write-Host "[开始] 实际 BAT 交互验收 $($case.Mode)"
        try {
            [void]$process.Start()
            $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
            $process.StandardInput.Write(($case.Inputs -join "`n") + "`n")
            $process.StandardInput.Close()
            if (-not $process.WaitForExit(120000)) { $process.Kill($true); throw 'BAT 交互验收超时。' }
            $transcript = $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
            Write-MusicFile (Join-Path $caseRoot '终端记录.txt') $transcript
            Check ($process.ExitCode -eq 1) "BAT 未返回预期失败码：$($process.ExitCode)，请查看 $caseRoot。"
            Check ($transcript -match $case.Expected) "BAT 未显示预期中文原因，请查看 $caseRoot。"
            $calls = @(Get-Content -LiteralPath (Join-Path $caseRoot 'calls.txt'))
            Check (@($calls | Where-Object { $_ -like 'github-read *' }).Count -eq $case.Reads) '真实 gh 进程调用次数错误。'
            Check (@($calls | Where-Object { $_ -ceq 'ssh-read' }).Count -eq $case.Ssh) 'SSH 读取步骤未按预期执行或停止。'
            Check ('unexpected-write-command' -cnotin $calls) '发生了不应执行的上传或写入。'
            Check ($transcript -notmatch '\[开始\] 上传和核验 COS 文件|\[开始\].*GitHub 源码提交|\[开始\].*准备 GitHub Release') '前置检查失败后仍然进入了发布写入阶段。'
            $results.Add(@{ case = $case.Mode; passed = $true; batExitCode = $process.ExitCode; nativeGitHubReads = $case.Reads; sshReads = $case.Ssh; transcript = (Join-Path $caseRoot '终端记录.txt') })
            Write-Host "[通过] 实际 BAT 交互验收 $($case.Mode)：读取 $($case.Reads) 次，SSH $($case.Ssh) 次，后续上传已阻止。"
        } finally { $process.Dispose() }
    }
    $scriptFile = Join-Path $outputDirectory 'fixture-source.js'
    Write-MusicFile $scriptFile "/*`n * @name BAT验收源`n * @version 1.0.0`n */`nvoid 1;`n"
    $changesFile = Join-Path $outputDirectory 'fixture-changes.json'
    Write-MusicJson $changesFile @(@{ operation = 'add'; source_id = 'bat-validation'; script = $scriptFile })
    $previews = [Collections.Generic.List[object]]::new()
    $originalHashes = @(foreach ($platform in 'Windows', 'Android') { foreach ($file in 'package.json', 'package-lock.json', 'publish/version.json', 'CHANGELOG.md', 'publish/changeLog.md') {
        $path = Join-Path $config.MusicRoot "$platform/$file"; @{ path = $path; sha256 = Get-MusicHash $path }
    } })
    foreach ($preview in @(
        @{ Name = '00-配置发布工具.bat'; Args = @('-WhatIf'); Expected = '本机配置状态' },
        @{ Name = '01-提升版本.bat'; Args = @('-Platforms', 'Windows,Android', '-Version', '9.8.7', '-WhatIf'); Expected = '预演完成' },
        @{ Name = '02-打包安装包.bat'; Args = @('-Platforms', 'Windows,Android', '-Version', '9.8.7', '-WhatIf'); Expected = '预演完成' },
        @{ Name = '03-发布版本.bat'; Args = @('-Platforms', 'Windows,Android', '-Channels', 'All', '-ExistingArtifacts', $artifactDirectory, '-WhatIf'); Expected = '预演完成' },
        @{ Name = '04-更新订阅源.bat'; Args = @('-ChangesPath', $changesFile, '-WhatIf'); Expected = '预演完成，已校验输入和脚本' },
        @{ Name = '05-一键更新并发布.bat'; Args = @('-Platforms', 'Windows,Android', '-KeepVersion', '-SkipBuild', '-ExistingArtifacts', $artifactDirectory, '-Channels', 'All', '-WhatIf'); Expected = '预演完成' }
    )) {
        $path = Join-Path $script:ToolRoot $preview.Name
        $arguments = @('-ConfigPath', $testConfig) + $preview.Args
        $transcript = & $path @arguments 2>&1 | Out-String
        $code = $LASTEXITCODE
        $transcriptPath = Join-Path $outputDirectory ($preview.Name + '-预演.txt')
        Write-MusicFile $transcriptPath $transcript
        Check ($code -eq 0 -and $transcript -match $preview.Expected) "实际 BAT 入口预演失败：$($preview.Name)，请查看 $transcriptPath。"
        $previews.Add(@{ entry = $preview.Name; passed = $true; exitCode = $code; transcript = $transcriptPath })
        Write-Host "[通过] 实际 BAT 入口预演 $($preview.Name)"
    }
    foreach ($file in $originalHashes) { Check ((Get-MusicHash $file.path) -ceq $file.sha256) '预演修改了正式版本文件。' }
    Write-MusicJson (Join-Path $outputDirectory 'BAT验收记录.json') @{ results = @($results.ToArray()); entryPreviews = @($previews.ToArray()); artifactRun = $buildRecord.run; fixtureTargetsOnly = $true; productionWrites = $false; versionFilesUnchanged = $true }
    Write-Host "[通过] BAT 交互验收完成；记录 $outputDirectory"
} $ArtifactDirectory $ConfigPath $OutputDirectory $CompilerCommand
