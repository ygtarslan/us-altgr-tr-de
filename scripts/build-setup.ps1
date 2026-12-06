[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'layout.ps1')
[void](Assert-NativeProcess)

$artifactDir = Join-Path $root 'artifacts\x64'
$artifact = Get-VerifiedArtifact $artifactDir 'x64'
$version = (Get-Item -LiteralPath $artifact.Path).VersionInfo.ProductVersion
if ($version -notmatch '^\d+\.\d+\.\d+\.0$') { throw 'The DLL does not carry a release version.' }
$releaseVersion = $version -replace '\.0$', ''
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'The .NET Framework 4.x C# compiler is required to build Setup.' }

$payload = @(
    'scripts/install.ps1', 'scripts/add-keyboard.ps1', 'scripts/uninstall.ps1', 'scripts/layout.ps1',
    'artifacts/x64/kbdusdet.dll', 'artifacts/x64/build-info.json'
)
$output = Join-Path $root "artifacts\us-altgr-tr-de-$releaseVersion-x64-setup.exe"
$work = Join-Path $artifactDir ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$assemblyInfo = Join-Path $work 'AssemblyInfo.cs'
$executable = Join-Path $work 'Setup.exe'
try {
    @"
using System.Reflection;
[assembly: AssemblyTitle("US AltGr Setup")]
[assembly: AssemblyProduct("US AltGr - Turkish & German")]
[assembly: AssemblyDescription("Installs the US AltGr keyboard layout for Windows")]
[assembly: AssemblyVersion("$version")]
[assembly: AssemblyFileVersion("$version")]
"@ | Set-Content -LiteralPath $assemblyInfo -Encoding ASCII
    $args = @('/nologo', '/target:winexe', '/platform:x64', '/optimize+', '/codepage:65001',
        '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll', "/out:$executable")
    $args += @($payload | ForEach-Object { "/resource:$(Join-Path $root $_),$_" })
    $args += @((Join-Path $root 'installer\Setup.cs'), $assemblyInfo)
    & $compiler @args
    if ($LASTEXITCODE -ne 0) { throw 'Setup compilation failed.' }

    $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($executable))
    foreach ($file in $payload) {
        $stream = $assembly.GetManifestResourceStream($file)
        if (!$stream) { throw "Setup is missing its embedded $file." }
        try { $embeddedHash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
        finally { $stream.Dispose() }
        if ($embeddedHash -ne (Get-FileHash -LiteralPath (Join-Path $root $file) -Algorithm SHA256).Hash) {
            throw "Setup payload does not match $file."
        }
        if ($file -eq 'artifacts/x64/kbdusdet.dll' -and $embeddedHash -ne $artifact.Hash) {
            throw 'The verified layout changed during setup compilation.'
        }
    }

    if (Test-Path -LiteralPath $output) { [IO.File]::Replace($executable, $output, [NullString]::Value) }
    else { [IO.File]::Move($executable, $output) }
} finally {
    [IO.File]::Delete($executable)
    [IO.File]::Delete($assemblyInfo)
    [IO.Directory]::Delete($work)
}
$hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash
"$hash  $(Split-Path $output -Leaf)" | Set-Content -LiteralPath "$output.sha256" -Encoding ASCII
[pscustomobject]@{ Setup = $output; SHA256 = $hash; EmbeddedFiles = $payload.Count }
