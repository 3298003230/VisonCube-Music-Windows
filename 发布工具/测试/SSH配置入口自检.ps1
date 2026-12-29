#Requires -Version 7.4
[CmdletBinding()]
param([string]$OutputDirectory, [string]$CompilerCommand)
$ErrorActionPreference = 'Stop'
$module = Import-Module (Join-Path $PSScriptRoot '../内部/MusicRelease.psm1') -Force -PassThru
& $module {
    param($outputDirectory, $compilerCommand)
    function Check($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
    function Quote-Data([string]$Value) { "'" + $Value.Replace("'", "''") + "'" }
    $config = Get-MusicConfig ''
    $root = if ($outputDirectory) { [IO.Path]::GetFullPath($outputDirectory) } else { Join-Path $config.WorkRoot ('ssh-entry-test-' + [guid]::NewGuid().ToString('N')) }
    Check (-not (Test-Path -LiteralPath $root)) '请使用新的验收目录。'
    [void][IO.Directory]::CreateDirectory($root)
    $publicPath = Join-Path $root 'fixture-key.pub'
    Write-MusicFile $publicPath 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMg56A4pi+81gCB3JInMbWr9e7WrxCulslMaab4gumyF FixturePublicKeyOnly'
    $source = Join-Path $root 'SshFixture.cs'
    $exe = Join-Path $root 'SshFixture.exe'
    $code = @'
using System;
using System.IO;
using System.Text;
class SshFixture {
    static int Main(string[] args) {
        Console.OutputEncoding = new UTF8Encoding(false);
        string root = Environment.GetEnvironmentVariable("VISONCUBE_SSH_TEST_ROOT");
        string mode = Environment.GetEnvironmentVariable("VISONCUBE_SSH_TEST_MODE");
        if (String.IsNullOrEmpty(root) || !Directory.Exists(root)) return 97;
        string calls = Path.Combine(root,"calls.txt");
        if (Array.IndexOf(args,"-G") >= 0) {
            File.AppendAllText(calls,"inspect\n");
            Console.WriteLine("user ubuntu\nhostname fixture.invalid\nport 22\nidentityfile " + Environment.GetEnvironmentVariable("VISONCUBE_SSH_TEST_PUBLIC").Replace(".pub","")); return 0;
        }
        if (Array.IndexOf(args,"StrictHostKeyChecking=yes") < 0) return 96;
        if (Array.IndexOf(args,"BatchMode=no") >= 0) {
            File.AppendAllText(calls,"setup\n");
            if (mode == "reject") return 255;
            string input = Console.In.ReadToEnd();
            if (!input.Contains("public_key") || !input.Contains("fingerprint") || input.Contains("BEGIN OPENSSH PRIVATE KEY")) return 95;
            Console.WriteLine("[模拟] 已接收公钥任务，没有请求或保存密码。"); return 0;
        }
        if (Array.IndexOf(args,"BatchMode=yes") >= 0) {
            File.AppendAllText(calls,"verify\n");
            Console.In.ReadToEnd();
            if (mode == "verify-reject") { Console.Error.WriteLine("Permission denied (publickey,password)."); return 255; }
            Console.WriteLine("{\"ok\":true,\"result\":{\"expected\":\"fixture\",\"records\":{\"music-windows\":{\"version\":\"2.13.15\"},\"music-android\":{\"version\":\"2.13.15\"}}}}"); return 0;
        }
        return 94;
    }
}
'@
    Write-MusicFile $source $code
    if (-not $compilerCommand) { $compilerCommand = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe' }
    $null = Invoke-MusicNative (Get-MusicToolPath $compilerCommand '本机 C# 编译器') @('/nologo', '/target:exe', ('/out:' + $exe), $source) '创建受控 SSH 程序' -Quiet
    $localConfig = Join-Path $root '验收配置.psd1'
    Write-MusicFile $localConfig ("@{`n MusicRoot = $(Quote-Data $config.MusicRoot)`n WorkRoot = $(Quote-Data (Join-Path $root 'runs'))`n Server = @{ SshCommand = $(Quote-Data $exe); SshConfig = ''; Target = 'fixture.invalid'; CatalogPath = '/fixture/releases.json' }`n}")
    $bat = Join-Path $script:ToolRoot '00-配置发布工具.bat'
    Check (($bat + $localConfig) -notmatch '["%!\r\n]') '验收目录含 CMD 特殊展开字符，请换一个目录。'
    $results = [Collections.Generic.List[object]]::new()
    foreach ($case in @(
        @{ Mode = 'success'; Answer = 'y'; Exit = 0; Expected = '服务器免密登录配置已验收'; Setup = 1; Verify = 1 },
        @{ Mode = 'reject'; Answer = 'y'; Exit = 1; Expected = '服务器公钥配置未完成'; Setup = 1; Verify = 0 },
        @{ Mode = 'verify-reject'; Answer = 'y'; Exit = 1; Expected = 'SSH 登录被拒绝'; Setup = 1; Verify = 1 },
        @{ Mode = 'cancel'; Answer = 'n'; Exit = 0; Expected = '已取消'; Setup = 0; Verify = 0 }
    )) {
        $state = Join-Path $root $case.Mode
        [void][IO.Directory]::CreateDirectory($state)
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $env:ComSpec
        $start.Arguments = '/d /s /c ""' + $bat + '" -ConfigPath "' + $localConfig + '""'
        $start.UseShellExecute = $false; $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
        $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false); $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false); $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
        $start.Environment['VISONCUBE_MUSIC_PWSH'] = Join-Path $PSHOME 'pwsh.exe'
        $start.Environment['VISONCUBE_SSH_TEST_ROOT'] = $state
        $start.Environment['VISONCUBE_SSH_TEST_MODE'] = $case.Mode
        $start.Environment['VISONCUBE_SSH_TEST_PUBLIC'] = $publicPath
        $process = [Diagnostics.Process]::new(); $process.StartInfo = $start
        try {
            [void]$process.Start()
            $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
            $process.StandardInput.Write("3`n$($case.Answer)`n"); $process.StandardInput.Close()
            if (-not $process.WaitForExit(60000)) { $process.Kill($true); throw '00 免密配置入口验收超时。' }
            $text = $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
            Write-MusicFile (Join-Path $state '终端记录.txt') $text
            Check ($process.ExitCode -eq $case.Exit -and $text -match $case.Expected) "00 入口结果不符，请查看 $state。"
            $calls = @(Get-Content -LiteralPath (Join-Path $state 'calls.txt'))
            Check (@($calls | Where-Object { $_ -ceq 'setup' }).Count -eq $case.Setup) '服务器配置调用次数错误。'
            Check (@($calls | Where-Object { $_ -ceq 'verify' }).Count -eq $case.Verify) '服务器配置后的免密清单核对未按预期执行。'
            if ($case.Exit -ne 0) { Check ($text -notmatch '服务器免密登录配置已验收') '认证仍失败却显示了验收成功。' }
            $results.Add(@{ case = $case.Mode; passed = $true; exitCode = $process.ExitCode; setupCalls = $case.Setup; verifyCalls = $case.Verify })
            Write-Host "[通过] 实际 00 BAT 免密配置入口 $($case.Mode)"
        } finally { $process.Dispose() }
    }
    Write-MusicJson (Join-Path $root '入口验收.json') @($results.ToArray())
} $OutputDirectory $CompilerCommand
