Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ToolRoot = Split-Path -Parent $PSScriptRoot
$script:DefaultMusicRoot = Split-Path -Parent $script:ToolRoot
$script:AndroidAbis = [ordered]@{ universal = 0; 'arm64-v8a' = 3; 'armeabi-v7a' = 1; x86 = 2; x86_64 = 4 }
$script:AndroidCertificate = '9c951c4bba399d21751f4b194e839da3a49efd60534cf9b3b9d35859a6d6bc95'
$script:ClientIds = @{ Windows = 'music-windows'; Android = 'music-android' }
$script:MusicPackageNames = @{ Windows = 'visoncube-music-desktop'; Android = 'visoncube-music-mobile' }

. (Join-Path $PSScriptRoot '公共.ps1')
. (Join-Path $PSScriptRoot '设置.ps1')
. (Join-Path $PSScriptRoot '构建.ps1')
. (Join-Path $PSScriptRoot '发布.ps1')
. (Join-Path $PSScriptRoot 'SSH配置.ps1')
. (Join-Path $PSScriptRoot '订阅源.ps1')
. (Join-Path $PSScriptRoot '入口.ps1')

Export-ModuleMember -Function Invoke-MusicTool
