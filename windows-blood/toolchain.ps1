<#
Fetches the Blood and LLVM that scripts\versions.sh pins, checks each against its
SHA-256, and unpacks them in build\blood-toolchain, for build.ps1. Needs Python
3.14, for LLVM's archive. What is there already, of the same versions, is left.
#>
param([string]$Python = 'python')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root 'build\blood-toolchain'
$pins = @{}
foreach ($line in Get-Content (Join-Path $root 'scripts\versions.sh')) {
    if ($line -match '^(BLOOD_\w+)="([^"]+)"') { $pins[$Matches[1]] = $Matches[2] }
}
$want = "$($pins.BLOOD_SHA256_x86_64_windows) $($pins.BLOOD_LLVM_SHA256_x86_64_windows)"
$mark = Join-Path $tools 'pins'
if ((Test-Path $mark) -and (Get-Content $mark -Raw).Trim() -eq $want) { 'The pinned toolchain is here.'; return }
foreach ($part in 'blood', 'llvm') {
    if (Test-Path (Join-Path $tools $part)) { throw "$tools\$part is there, and not known to be what is pinned. Move it away first." }
}

function Get-Pinned([string]$url, [string]$sha) {
    $file = Join-Path $tools ($url -split '/')[-1]
    & "$env:SystemRoot\System32\curl.exe" --fail --silent --show-error --location --retry 3 --output $file $url
    if ($LASTEXITCODE -ne 0) { throw "Could not fetch $url" }
    $is = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($is -ne $sha) { Remove-Item $file; throw "$url is not what is pinned: its SHA-256 is $is" }
    $file
}

New-Item -ItemType Directory -Force $tools | Out-Null
$v = $pins.BLOOD_VERSION
$zip = Get-Pinned "https://github.com/anomalyco/blood/releases/download/v$v/blood-$v-windows-x86_64.zip" $pins.BLOOD_SHA256_x86_64_windows
Expand-Archive $zip (Join-Path $tools 'blood')
Remove-Item $zip
$v = $pins.BLOOD_LLVM_VERSION
$archive = Get-Pinned "https://github.com/llvm/llvm-project/releases/download/llvmorg-$v/clang+llvm-$v-x86_64-pc-windows-msvc.tar.zst" $pins.BLOOD_LLVM_SHA256_x86_64_windows
& $Python -I (Join-Path $PSScriptRoot 'unpack-llvm.py') $archive (Join-Path $tools 'llvm')
if ($LASTEXITCODE -ne 0) { throw 'LLVM would not unpack.' }
Remove-Item $archive
[IO.File]::WriteAllText($mark, "$want`n")
"Blood $($pins.BLOOD_VERSION) and LLVM $v are in $tools"
