<#
Makes a release of Scry for Windows in build\windows-release: a zip, and the
signed notice that installed copies read to learn there is something newer.
updates in README.md says how it all fits.

  .\release.ps1 -NewKey D:\keys\scry-windows.key      once: the key updates are signed with
  .\release.ps1 -Key D:\keys\scry-windows.key -Notes "What changed"

Attach both files to the GitHub release. The key's file is a secret: whoever has
it can give every copy of Scry a program to run. Keep it off this project, and a
copy of it somewhere safe, since a lost one cannot be replaced in copies that
are already out.

  .\release.ps1 -Nightly                              what is here now, to try out

A nightly needs no key: it has no notice, never updates itself, and keeps its
settings and tabs in folders of its own, beside a release's.

-Certificate takes the thumbprint of a code signing certificate in the user's
store, and signs the programs with it. Without one, Windows warns about them.
#>
param(
    [string]$NewKey,
    [string]$Key,
    [string]$Notes = '',
    [string]$Certificate,
    # For trying an update out, with a server on this PC.
    [string]$Feed = 'https://github.com/antwiz/scryterm/releases/latest/download/scry-windows-update.txt',
    [string]$Download,
    [string]$Version,
    [string]$Out,
    [switch]$Nightly,
    [switch]$SkipTests,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function ConvertTo-Hex([byte[]]$bytes) { -join ($bytes | ForEach-Object { $_.ToString('x2') }) }
function ConvertFrom-Hex([string]$text) { [byte[]]@(for ($i = 0; $i -lt $text.Length; $i += 2) { [Convert]::ToByte($text.Substring($i, 2), 16) }) }

if ($NewKey) {
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($NewKey)
    if (Test-Path $path) { throw "$path is there already. Updates signed with another key are refused by copies that are out." }
    if ($path.StartsWith("$root\", 'OrdinalIgnoreCase')) { throw 'Keep the key out of the project, where it could be committed.' }
    $ec = [Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
    $p = $ec.ExportParameters($true)
    [IO.File]::WriteAllText($path, "public = $(ConvertTo-Hex ($p.Q.X + $p.Q.Y))`nprivate = $(ConvertTo-Hex $p.D)`n")
    # Nobody else on this PC may read it.
    & icacls.exe $path /inheritance:r /grant:r "${env:USERNAME}:F" | Out-Null
    "Made $path. Keep a copy of it somewhere safe."
    return
}

if (-not $Nightly) {
if (-not $Key) { throw 'Name the key: -Key PATH, or make one with -NewKey PATH.' }
$lines = @{}
foreach ($line in Get-Content $Key) { if ($line -match '^(public|private) = ([0-9a-f]+)$') { $lines[$Matches[1]] = $Matches[2] } }
if ($lines.public.Length -ne 128 -or $lines.private.Length -ne 64) { throw "$Key is not a key that -NewKey made." }
}

$source = Get-Content (Join-Path $PSScriptRoot 'adjusting.blood') -Raw
if ($source -notmatch 'pub const VERSION: str = "([0-9.]+)"') { throw 'No VERSION in adjusting.blood.' }
$own = $Matches[1]
if (-not $Version) { $Version = $own }
if (-not $Out) { $Out = Join-Path $root $(if ($Nightly) { 'build\windows-nightly' } else { 'build\windows-release' }) }

if (-not $SkipBuild) { & (Join-Path $PSScriptRoot 'build.ps1') -SkipTests:$SkipTests }
$built = Join-Path $root 'build\windows-blood'

$stage = Join-Path $Out 'Scry'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage | Out-Null
foreach ($part in 'Scry.exe', 'scry-ctl.exe', 'scry-status.exe', 'icon.rgba', 'CHANGELOG.md', 'themes', 'agents') {
    Copy-Item (Join-Path $built $part) $stage -Recurse -Force
}
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $stage 'LICENSE.txt')
# Blood and its packages are in the programs.
$blood = Join-Path $root 'build\blood-toolchain\blood'
$notices = foreach ($file in 'LICENSE', 'THIRD-PARTY-NOTICES.md', 'UNICODE-LICENSE.txt') {
    "$('=' * 78)`nBlood: $file`n$('=' * 78)`n"
    Get-Content (Join-Path $blood $file) -Raw -Encoding UTF8
}
[IO.File]::WriteAllText((Join-Path $stage 'THIRD_PARTY_NOTICES.txt'), ($notices -join "`n"))
if ($Nightly) {
    # What makes it a nightly, and which.
    $commit = (& git -C $root rev-parse --short=7 HEAD)
    if ($LASTEXITCODE -ne 0) { throw 'A nightly is named for its commit, and git could not say which this is.' }
    if (& git -C $root status --porcelain -- windows-blood themes) { $commit += '.modified' }
    $commit = "nightly+$commit"
    [IO.File]::WriteAllText((Join-Path $stage 'nightly'), "$commit, $([DateTime]::UtcNow.ToString('yyyy-MM-dd'))`n")
} else {
    # What makes it a release: where to ask, and whom to believe.
    [IO.File]::WriteAllText((Join-Path $stage 'updates'), "feed = $Feed`nkey = $($lines.public)`n")
}

if ($Certificate) {
    $mine = Get-Item "Cert:\CurrentUser\My\$Certificate"
    foreach ($program in Get-ChildItem $stage -Filter *.exe) {
        $did = Set-AuthenticodeSignature $program.FullName $mine -HashAlgorithm SHA256 -TimestampServer 'http://timestamp.digicert.com'
        if ($did.Status -ne 'Valid') { throw "$($program.Name) was not signed: $($did.StatusMessage)" }
    }
} else { Write-Warning 'The programs are not signed with a certificate, so Windows will warn about them.' }

$name = if ($Nightly) { "Scry-nightly-windows.zip" } else { "Scry-$Version-windows.zip" }
$zip = Join-Path $Out $name
if (Test-Path $zip) { Remove-Item $zip -Force }
& "$env:SystemRoot\System32\tar.exe" -a -cf $zip -C $stage .
if ($LASTEXITCODE -ne 0) { throw "tar failed ($LASTEXITCODE)" }

if ($Nightly) { "Made $zip, $commit"; return }

if (-not $Download) { $Download = "https://github.com/antwiz/scryterm/releases/download/v$Version" }
$offer = [ordered]@{
    version = $Version
    url     = "$Download/$name"
    size    = (Get-Item $zip).Length
    sha256  = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    notes   = $Notes
} | ConvertTo-Json -Compress

$point = New-Object Security.Cryptography.ECPoint
$xy = ConvertFrom-Hex $lines.public
$point.X = [byte[]]$xy[0..31]
$point.Y = [byte[]]$xy[32..63]
$p = New-Object Security.Cryptography.ECParameters
$p.Curve = [Security.Cryptography.ECCurve+NamedCurves]::nistP256
$p.Q = $point
$p.D = ConvertFrom-Hex $lines.private
$ec = [Security.Cryptography.ECDsa]::Create($p)
# As `SIGNED_AS` in update.blood has it.
$told = [Text.Encoding]::UTF8.GetBytes("scry for windows update`n$offer")
$signature = ConvertTo-Hex ($ec.SignData($told, [Security.Cryptography.HashAlgorithmName]::SHA256))
[IO.File]::WriteAllText((Join-Path $Out 'scry-windows-update.txt'), "$offer`n$signature`n")

"Made $zip"
"Made $(Join-Path $Out 'scry-windows-update.txt')"
