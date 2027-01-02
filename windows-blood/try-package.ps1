<#
Tries a packaged Scry before anyone else does: with no window, and with settings
of its own, it runs a command in each shell and writes a file in a folder outside
Git. Leaves pictures in build\try-package.

  .\try-package.ps1 ..\build\windows-nightly\Scry
#>
param([Parameter(Mandatory)][string]$Folder)

$ErrorActionPreference = 'Stop'
$exe = Join-Path (Resolve-Path $Folder) 'Scry.exe'
$try = Join-Path (Split-Path -Parent $PSScriptRoot) 'build\try-package'
if (Test-Path $try) { Remove-Item $try -Recurse -Force }
New-Item -ItemType Directory -Force $try | Out-Null
$work = New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) "scry-try-$([Guid]::NewGuid().ToString('N'))")
$nightly = Test-Path (Join-Path $Folder 'nightly')
$saved = $env:APPDATA, $env:LOCALAPPDATA, $env:SCRY_HOME, $env:SCRY_TESTING
$env:APPDATA = Join-Path $try 'roaming'; $env:LOCALAPPDATA = Join-Path $try 'local'
$env:SCRY_HOME = $null; $env:SCRY_TESTING = '1'
$own = if ($nightly) { 'Scry-nightly' } else { 'Scry' }
New-Item -ItemType Directory -Force "$env:APPDATA\Scry", "$env:LOCALAPPDATA\$own" | Out-Null
$settings = "theme = cozy`nquick-terminal-hotkey = ctrl+alt+f11`n"
[IO.File]::WriteAllText("$env:APPDATA\Scry\config", $settings)
[IO.File]::WriteAllText("$env:LOCALAPPDATA\$own\welcomed", '')
[IO.File]::WriteAllText("$try\steps.txt", @'
until >
type echo "power$(20+2)shell"; cmd /c ver
key enter
until power22shell
key ctrl+shift+g
wait 2500
type Set-Content new.txt one, two, three
key enter
wait 2500
shot powershell
key ctrl+shift+n
until >
type echo plain%OS%
key enter
until plainWindows_NT
shot cmd
'@)
Push-Location $work
try {
    $ran = Start-Process $exe -ArgumentList '--drive', "`"$try\steps.txt`"" -PassThru -WindowStyle Hidden
    $null = $ran.Handle
    if (-not $ran.WaitForExit(120000)) { Stop-Process -Id $ran.Id -Force; throw 'Scry did not finish.' }
    if ($ran.ExitCode -ne 0) { throw "Scry ended with $($ran.ExitCode)" }
    foreach ($picture in 'powershell', 'cmd') { if (-not (Test-Path "$try\$picture.png")) { throw "No picture of $picture" } }
    if (-not (Test-Path "$env:LOCALAPPDATA\$own\session.json")) { throw "The session is not in $own" }
    if ([IO.File]::ReadAllText("$env:APPDATA\Scry\config") -ne $settings) { throw 'The settings were changed' }
    if ($nightly) {
        if (Test-Path "$env:LOCALAPPDATA\Scry") { throw "The nightly wrote in a release's folder" }
        $mine = [IO.File]::ReadAllText("$env:APPDATA\$own\config")
        if ($mine -notmatch 'theme = cozy' -or $mine -match 'hotkey') { throw 'The settings were not copied as they should be' }
    }
} finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    $env:APPDATA, $env:LOCALAPPDATA, $env:SCRY_HOME, $env:SCRY_TESTING = $saved
}
"$own works as packaged. Pictures are in $try"
