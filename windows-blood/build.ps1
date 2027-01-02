<#
Builds Scry for Windows in Blood, in build\windows-blood: Scry.exe, its themes,
and scry-ctl.exe and scry-status.exe, which agents and scripts use.

  .\build.ps1          checks, tests and builds
  .\build.ps1 -Run     and opens it

It uses the toolchain in build\blood-toolchain; README.md says how to get it.
#>
param([switch]$Run, [switch]$SkipTests)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root 'build\blood-toolchain'
$blood = Join-Path $tools 'blood\bin\blood.exe'
$clang = Join-Path $tools 'llvm\bin\clang.exe'
$out = Join-Path $root 'build\windows-blood'
$exe = Join-Path $out 'Scry.exe'

foreach ($tool in $blood, $clang) {
    if (-not (Test-Path $tool)) { throw "Missing $tool. See windows-blood\README.md." }
}

# An icon file may hold a PNG as it is, behind a header of one entry.
$png = [IO.File]::ReadAllBytes((Join-Path $root 'site\public\icon.png'))
[byte[]]$ico = @(0,0, 1,0, 1,0, 0,0,0,0, 1,0, 32,0) + [BitConverter]::GetBytes($png.Length) + @(22,0,0,0) + $png
[IO.File]::WriteAllBytes((Join-Path $PSScriptRoot 'scry.ico'), $ico)

function Invoke-Blood {
    & $blood @args
    if ($LASTEXITCODE -ne 0) { throw "blood $($args[0]) failed ($LASTEXITCODE)" }
}

$saved = $env:PATH, $env:BLOOD_CC, $env:BLOOD_TOOLCHAIN
$env:PATH = "$(Join-Path $tools 'llvm\bin');$env:PATH"
$env:BLOOD_CC = $clang
# This copy, never one it would download to match the manifest.
$env:BLOOD_TOOLCHAIN = 'local'
Push-Location $PSScriptRoot
try {
    New-Item -ItemType Directory -Force $out | Out-Null
    if (-not $SkipTests) { Invoke-Blood test }
    Invoke-Blood build scry.main -o $exe
    Push-Location ctl
    try {
        if (-not $SkipTests) { Invoke-Blood test }
        Invoke-Blood build scryctl.main -o (Join-Path $out 'scry-ctl.exe')
    } finally { Pop-Location }
    # One program that goes by its name.
    Copy-Item (Join-Path $out 'scry-ctl.exe') (Join-Path $out 'scry-status.exe') -Force
    New-Item -ItemType Directory -Force (Join-Path $out 'themes') | Out-Null
    Copy-Item (Join-Path $root 'themes\*.css') (Join-Path $out 'themes') -Force
    foreach ($kind in 'sprites', 'ornaments', 'icons') {
        $from = Join-Path $root "themes\$kind"
        if (Test-Path $from) { Copy-Item $from (Join-Path $out 'themes') -Recurse -Force }
    }
    Copy-Item (Join-Path $PSScriptRoot 'agents') $out -Recurse -Force
    Copy-Item (Join-Path $root 'CHANGELOG.md') $out -Force
    # The welcome shows the icon; this is its pixels, 256 by 256, red first.
    Add-Type -AssemblyName System.Drawing
    $picture = New-Object Drawing.Bitmap (Join-Path $root 'site\public\icon.png')
    try {
        $all = New-Object Drawing.Rectangle 0, 0, 256, 256
        $bits = $picture.LockBits($all, 'ReadOnly', 'Format32bppArgb')
        $rgba = New-Object byte[] 262144
        [Runtime.InteropServices.Marshal]::Copy($bits.Scan0, $rgba, 0, $rgba.Length)
        $picture.UnlockBits($bits)
    } finally { $picture.Dispose() }
    for ($i = 0; $i -lt $rgba.Length; $i += 4) { $blue = $rgba[$i]; $rgba[$i] = $rgba[$i + 2]; $rgba[$i + 2] = $blue }
    [IO.File]::WriteAllBytes((Join-Path $out 'icon.rgba'), $rgba)
} finally {
    Pop-Location
    $env:PATH, $env:BLOOD_CC, $env:BLOOD_TOOLCHAIN = $saved
}

"Built $exe"
if ($Run) { Start-Process $exe }
