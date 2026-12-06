[CmdletBinding()]
param(
    [ValidateSet('x64', 'x86', 'arm64')]
    [string]$Architecture,
    [string]$KitRoot,
    [string]$MsvcRoot,
    [switch]$SkipBaseline
)

$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$hostArchitecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if (!$Architecture) { $Architecture = $hostArchitecture }
if ($hostArchitecture -notin 'x64', 'x86', 'arm64') { throw "Unsupported build host: $hostArchitecture" }

function Invoke-Tool {
    param([string]$Path, [string[]]$Arguments)
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing tool: $Path" }
    $result = & $Path @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "$Path exited with $LASTEXITCODE.`n$($result -join "`n")" }
    $result
}

$mounted = if (!$KitRoot -or !$MsvcRoot) {
    @(Get-PSDrive -PSProvider FileSystem | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.Root 'LaunchBuildEnv.cmd') -ErrorAction SilentlyContinue
    })
}
$programFolders = foreach ($drive in $mounted) {
    Join-Path $drive.Root 'Program Files'
    Join-Path $drive.Root 'Program Files (x86)'
}

if (!$KitRoot) {
    $installed = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' -ErrorAction SilentlyContinue
    $candidates = @($installed.KitsRoot10) + @($programFolders | ForEach-Object { Join-Path $_ 'Windows Kits\10' })
    $KitRoot = $candidates | Where-Object {
        $_ -and (Get-ChildItem (Join-Path $_ 'Include\*\km\ntddk.h') -File -ErrorAction SilentlyContinue)
    } | Select-Object -First 1
}
if (!$KitRoot) { throw 'Matching Windows SDK and WDK not found. Mount Microsoft EWDK or pass -KitRoot.' }

$kit = Get-ChildItem -LiteralPath (Join-Path $KitRoot 'Include') -Directory | Where-Object {
    $_.Name -match '^\d+\.\d+\.\d+\.\d+$' -and
    (Test-Path -LiteralPath (Join-Path $_.FullName 'km\ntddk.h')) -and
    ((Test-Path -LiteralPath (Join-Path $_.FullName 'um\kbd.h')) -or
     (Test-Path -LiteralPath (Join-Path $_.FullName 'km\kbd.h'))) -and
    (Test-Path -LiteralPath (Join-Path $_.FullName 'um\Windows.h')) -and
    (Test-Path -LiteralPath (Join-Path $_.FullName 'shared\ntdef.h'))
} | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$kit) { throw "No matching SDK and WDK headers under $KitRoot." }

$hostNames = switch ($hostArchitecture) {
    x64 { 'Hostx64'; 'Hostx86' }
    arm64 { 'Hostarm64'; 'Hostx64'; 'Hostx86' }
    x86 { 'Hostx86' }
}
if (!$MsvcRoot) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $visualStudio = if (Test-Path -LiteralPath $vswhere) {
        & $vswhere -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    }
    $toolsets = @($visualStudio | ForEach-Object { Join-Path $_ 'VC\Tools\MSVC\*' })
    $toolsets += @($programFolders | ForEach-Object {
        Join-Path $_ 'Microsoft Visual Studio\*\*\VC\Tools\MSVC\*'
        Join-Path $_ 'Microsoft Visual Studio\*\VC\Tools\MSVC\*'
    })
    if ($toolsets.Count) {
        $MsvcRoot = Get-ChildItem -Path $toolsets -Directory -ErrorAction SilentlyContinue | Where-Object {
            $candidate = $_.FullName
            $_.Name -match '^\d+\.\d+\.\d+$' -and @($hostNames | Where-Object {
                Test-Path -LiteralPath (Join-Path $candidate "bin\$_\$Architecture\cl.exe")
            }).Count
        } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
}
if (!$MsvcRoot) { throw "MSVC tools for $Architecture not found. Mount EWDK or pass -MsvcRoot." }

$bin = $hostNames | ForEach-Object { Join-Path $MsvcRoot "bin\$_\$Architecture" } |
    Where-Object { Test-Path -LiteralPath (Join-Path $_ 'cl.exe') } | Select-Object -First 1
if (!$bin) { throw "The selected MSVC toolset has no $Architecture compiler for this host." }
$cl = Join-Path $bin 'cl.exe'
$link = Join-Path $bin 'link.exe'
$dumpbin = Join-Path $bin 'dumpbin.exe'
$rcHosts = @($hostArchitecture, 'x64', 'x86') | Select-Object -Unique
$rc = $rcHosts | ForEach-Object { Join-Path $KitRoot "bin\$($kit.Name)\$_\rc.exe" } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$rc) { throw "SDK resource compiler for $($kit.Name) not found." }

$include = @('um', 'shared', 'ucrt', 'km') | ForEach-Object { Join-Path $kit.FullName $_ }
$kbdHeader = $include | ForEach-Object { Join-Path $_ 'kbd.h' } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
$compilerInclude = @((Join-Path $MsvcRoot 'include')) + $include
$machine = @{ x64 = '8664'; x86 = '14C'; arm64 = 'AA64' }[$Architecture]
$output = Join-Path $project "artifacts\$Architecture"
[void][IO.Directory]::CreateDirectory($output)

function Build-Layout {
    param([string]$Directory, [string]$Name)
    $object = Join-Path $output "$Name.obj"
    $resource = Join-Path $output "$Name.res"
    $dll = Join-Path $output "$Name.dll"
    Invoke-Tool $cl (@('/nologo', '/c', '/TC', '/O2', '/W3', '/GS-', '/Zl', '/X', "/Fo$object") +
        @($compilerInclude | ForEach-Object { "/I$_" }) + (Join-Path $Directory "$Name.c")) | Write-Host
    Invoke-Tool $rc (@('/nologo', '/x', '/fo', $resource) +
        @($include | ForEach-Object { '/i'; $_ }) + (Join-Path $Directory "$Name.rc")) | Write-Host
    # Match the section attributes in Microsoft's x64/ARM64 keyboard projects.
    $sections = if ($Architecture -ne 'x86') {
        '/MERGE:.edata=.data', '/MERGE:.rdata=.data', '/MERGE:.text=.data', '/MERGE:.bss=.data', '/SECTION:.data,RE', '/IGNORE:4254'
    }
    Invoke-Tool $link (@('/NOLOGO', '/DLL', '/NOENTRY', '/NODEFAULTLIB', '/DYNAMICBASE', '/NXCOMPAT', '/BREPRO',
        "/MACHINE:$Architecture", "/DEF:$(Join-Path $Directory "$Name.def")", "/OUT:$dll",
        "/IMPLIB:$(Join-Path $output "$Name.lib")", $object, $resource) + $sections) | Write-Host

    $headers = (Invoke-Tool $dumpbin @('/nologo', '/headers', $dll)) -join "`n"
    $exports = (Invoke-Tool $dumpbin @('/nologo', '/exports', $dll)) -join "`n"
    $deps = (Invoke-Tool $dumpbin @('/nologo', '/dependents', $dll)) -join "`n"
    if ($headers -notmatch "(?mi)^\s*$machine\s+machine\s") { throw "Wrong PE architecture: $dll" }
    if ($headers -notmatch '(?mi)^\s*0\s+entry point\b') { throw "Unexpected DLL entry point: $dll" }
    if ($exports -notmatch '(?m)^\s*1\s+\d+\s+[A-Fa-f0-9]+\s+KbdLayerDescriptor\s*$') {
        throw "Missing KbdLayerDescriptor ordinal 1: $dll"
    }
    if ($deps -match '(?mi)^\s*[\w.-]+\.dll\s*$') { throw "Unexpected imported DLL: $dll" }
    Set-Content -LiteralPath (Join-Path $output "$Name.pe.txt") -Value @($headers, $exports, $deps)
    $dll
}

if (!$SkipBaseline) { [void](Build-Layout (Join-Path $project 'upstream\kbdus') 'kbdus') }
$dll = Build-Layout (Join-Path $project 'src') 'kbdusdet'
$hash = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
[ordered]@{
    artifact = 'kbdusdet.dll'
    architecture = $Architecture
    sha256 = $hash
    msvc = (Get-Item -LiteralPath $cl).VersionInfo.FileVersion
    linker = (Get-Item -LiteralPath $link).VersionInfo.FileVersion
    sdk = $kit.Name
    resourceCompiler = (Get-Item -LiteralPath $rc).VersionInfo.FileVersion
    keyboardHeaderSha256 = (Get-FileHash -LiteralPath $kbdHeader).Hash
    wdkHeaderSha256 = (Get-FileHash -LiteralPath (Join-Path $kit.FullName 'km\ntddk.h')).Hash
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'build-info.json') -Encoding UTF8
"$hash  kbdusdet.dll" | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ASCII
Write-Host "Built $dll ($Architecture) – SHA-256 $hash"
