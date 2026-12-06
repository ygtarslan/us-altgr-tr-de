[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'layout.ps1')
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$artifactDir = Join-Path $root 'artifacts\x64'
$artifact = Get-VerifiedArtifact $artifactDir 'x64'
$version = (Get-Item -LiteralPath $artifact.Path).VersionInfo.ProductVersion -replace '\.0$', ''
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'The DLL does not carry a release version.' }
$packageName = 'us-altgr-tr-de'
$setupFile = "artifacts/$packageName-$version-x64-setup.exe"
$setup = Join-Path $root $setupFile
if (!(Test-Path -LiteralPath $setup -PathType Leaf)) { throw 'Run build-setup.ps1 before packaging the release.' }
$setupHash = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
$setupChecksum = (Get-Content -LiteralPath "$setup.sha256" -Raw).Trim() -split '\s+'
if ($setupHash -ne $setupChecksum[0]) { throw 'Setup does not match its release checksum.' }
$setupAssembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($setup))
foreach ($file in 'scripts/install.ps1', 'scripts/add-keyboard.ps1', 'scripts/uninstall.ps1', 'scripts/layout.ps1',
    'artifacts/x64/kbdusdet.dll', 'artifacts/x64/build-info.json') {
    $stream = $setupAssembly.GetManifestResourceStream($file)
    if (!$stream) { throw "Setup is missing $file. Run build-setup.ps1 again." }
    try { $embeddedHash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
    finally { $stream.Dispose() }
    if ($embeddedHash -ne (Get-FileHash -LiteralPath (Join-Path $root $file) -Algorithm SHA256).Hash) {
        throw "Setup is out of date for $file. Run build-setup.ps1 again."
    }
}

# Only project sources and the verified release DLL go into the public ZIP.
$files = @(
    '.gitattributes', '.gitignore', 'LICENSE', 'README.md',
    'artifacts/x64/build-info.json', 'artifacts/x64/kbdusdet.dll', 'artifacts/x64/SHA256SUMS.txt',
    'installer/Setup.cs', 'scripts/add-keyboard.ps1', 'scripts/build-setup.ps1',
    'scripts/build.ps1', 'scripts/install.ps1', 'scripts/layout.ps1', 'scripts/package.ps1',
    'scripts/test.ps1', 'scripts/uninstall.ps1',
    'src/kbdusdet.c', 'src/kbdusdet.def', 'src/kbdusdet.h', 'src/kbdusdet.rc',
    'tests/KeyboardApi.cs', 'upstream/kbdgr.c', 'upstream/kbdus/kbdus.c',
    'upstream/kbdus/kbdus.def', 'upstream/kbdus/kbdus.h', 'upstream/kbdus/kbdus.rc',
    'upstream/kbdus/kbdus.vcxproj', $setupFile
)
$files = $files | Sort-Object
function Get-ArchivePath {
    param([string]$File)
    if ($File -eq $setupFile) { "$packageName/Setup.exe" }
    else { "$packageName/$File" }
}
$output = Join-Path $root "artifacts\$packageName-$version-x64.zip"
$temp = $output + ".$([guid]::NewGuid()).tmp"
try {
    $archive = [IO.Compression.ZipFile]::Open($temp, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $files) {
            $entry = $archive.CreateEntry((Get-ArchivePath $file), [IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = [DateTimeOffset]::new(1980, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
            $inputStream = [IO.File]::OpenRead((Join-Path $root $file))
            try {
                $entryStream = $entry.Open()
                try { $inputStream.CopyTo($entryStream) }
                finally { $entryStream.Dispose() }
            } finally { $inputStream.Dispose() }
        }
    } finally { $archive.Dispose() }

    $archive = [IO.Compression.ZipFile]::OpenRead($temp)
    try {
        if ($archive.Entries.Count -ne $files.Count) { throw 'Release archive has the wrong number of entries.' }
        foreach ($file in $files) {
            $entryStream = $archive.GetEntry((Get-ArchivePath $file)).Open()
            try { $archivedHash = (Get-FileHash -InputStream $entryStream -Algorithm SHA256).Hash }
            finally { $entryStream.Dispose() }
            if ($archivedHash -ne (Get-FileHash -LiteralPath (Join-Path $root $file) -Algorithm SHA256).Hash) {
                throw "Release archive does not match $file."
            }
            if ($file -eq 'artifacts/x64/kbdusdet.dll' -and $archivedHash -ne $artifact.Hash) {
                throw 'The build artifact changed during packaging.'
            }
        }
    } finally { $archive.Dispose() }

    if (Test-Path -LiteralPath $output) { [IO.File]::Replace($temp, $output, [NullString]::Value) }
    else { [IO.File]::Move($temp, $output) }
} finally {
    [IO.File]::Delete($temp)
}
$hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash
"$hash  $(Split-Path $output -Leaf)" | Set-Content -LiteralPath "$output.sha256" -Encoding ASCII
[pscustomobject]@{ Package = $output; SHA256 = $hash; Files = $files.Count }
