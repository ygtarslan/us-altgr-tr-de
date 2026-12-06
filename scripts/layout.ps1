$script:layoutName = 'US QWERTY ' + [char]0x2013 + ' Turkish & German'
$script:dllName = 'kbdusdet.dll'
$script:owner = '{C4963197-B3CD-49FF-A890-F6F5E53554B2}'
$script:ownerName = 'US-DE-TR Owner'
$script:hashName = 'US-DE-TR SHA256'
$script:layoutRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'
$script:userState = 'HKCU:\Software\US-DE-TR'
$script:fallback = '0409:00000409'

function Get-OwnedLayout {
    $keys = @(Get-ChildItem -LiteralPath $layoutRoot | Where-Object {
        $_.GetValue($ownerName) -eq $owner
    })
    if ($keys.Count -gt 1) { throw 'Multiple US-DE-TR registrations found; inspect them before continuing.' }
    if ($keys.Count -eq 1) {
        $key = $keys[0]
        if ($key.PSChildName -notmatch '^a[0-9a-f]{3}0409$' -or
            $key.GetValue('Layout File') -ine $dllName -or $key.GetValue('Layout Text') -cne $layoutName) {
            throw 'The owned layout registration was modified. Inspect it before continuing.'
        }
        $key
    }
}

function Assert-NativeProcess {
    $os = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    $process = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture
    if ($os -ne $process) { throw 'Run this script in PowerShell compiled for the native Windows architecture.' }
    $os.ToString().ToLowerInvariant()
}

function Assert-Elevated {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Machine registration requires an elevated PowerShell process.'
    }
}

function Invoke-ElevatedPhase {
    param([string]$ScriptFile, [string]$ArtifactDirectory)
    $quote = { param($value) '"' + $value + '"' }
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', (& $quote $ScriptFile), '-Machine')
    if ($ArtifactDirectory) { $arguments += @('-ArtifactDirectory', (& $quote $ArtifactDirectory)) }
    $shell = (Get-Process -Id $PID).Path
    $child = Start-Process -FilePath $shell -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($child.ExitCode -ne 0) { throw "Elevated phase exited with $($child.ExitCode). Run the same script with -Machine in an elevated PowerShell window to see the machine-phase error." }
}

function Invoke-LayoutLock {
    param([scriptblock]$Action)
    $mutex = [Threading.Mutex]::new($false, "Global\US-DE-TR-$owner")
    $locked = $false
    try {
        try { $locked = $mutex.WaitOne([TimeSpan]::FromSeconds(15)) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { throw 'Another US-DE-TR installation operation is still running.' }
        & $Action
    } finally {
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Get-VerifiedArtifact {
    param([string]$Directory, [string]$Architecture)
    $manifestPath = Join-Path $Directory 'build-info.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $path = Join-Path $Directory $dllName
    $sha = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    if ($manifest.artifact -cne $dllName -or $manifest.architecture -ne $Architecture -or $manifest.sha256 -ne $sha) {
        throw 'The artifact does not match the build manifest or the native architecture.'
    }
    $expectedMachine = @{ x64 = 0x8664; x86 = 0x014c; arm64 = 0xaa64 }[$Architecture]
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($path))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d -or $reader.BaseStream.Length -lt 64) { throw 'Invalid DOS header' }
        $reader.BaseStream.Position = 0x3c
        $pe = $reader.ReadInt32()
        if ($pe -lt 64 -or $pe -gt ($reader.BaseStream.Length - 24)) { throw 'Invalid PE offset' }
        $reader.BaseStream.Position = $pe
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne $expectedMachine) {
            throw 'Invalid PE signature or incompatible PE architecture.'
        }
    } finally { $reader.Dispose() }
    [pscustomobject]@{ Path = $path; Hash = $sha }
}

function Copy-VerifiedArtifact {
    param([pscustomobject]$Artifact, [string]$Destination)
    [IO.File]::Copy($Artifact.Path, $Destination)
    if ((Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash -ne $Artifact.Hash) {
        throw 'The staged DLL differs from the verified artifact.'
    }
}

function Set-KeyboardInCurrentSession {
    param([string]$InputTip, [switch]$Disable)
    if ($InputTip -notmatch '^[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8}$') { throw 'Unexpected keyboard input tip.' }
    if (!('UsDeTrInput' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class UsDeTrInput
{
    [DllImport("user32.dll")]
    private static extern int GetKeyboardLayoutList(int count, [Out] System.IntPtr[] layouts);

    [DllImport("input.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool InstallLayoutOrTip(string profile, uint flags);

    public static bool IsLoaded(uint expected)
    {
        int count = GetKeyboardLayoutList(0, null);
        var layouts = new System.IntPtr[count];
        int actual = GetKeyboardLayoutList(count, layouts);
        for (int i = 0; i < actual; i++)
            if (unchecked((uint)layouts[i].ToInt64()) == expected) return true;
        return false;
    }
}
'@
    }
    $flags = if ($Disable) { 0x80 } else { 0 }
    [UsDeTrInput]::InstallLayoutOrTip(('0x' + $InputTip.Replace(':', ':0x')), $flags)
}

function Get-InputLanguageId {
    param([string]$LanguageTag)
    $culture = [Globalization.CultureInfo]::CreateSpecificCulture($LanguageTag)
    if ($culture.LCID -notin 0x1000, 0x0c00, 0x2000, 0x2400, 0x2800, 0x2c00) {
        return ('{0:X4}' -f ($culture.LCID -band 0xffff))
    }

    $key = Get-Item -LiteralPath "HKCU:\Control Panel\International\User Profile\$LanguageTag" -ErrorAction SilentlyContinue
    if ($key) {
        $transient = $key.GetValue('TransientLangId')
        if ($transient -is [int] -and $transient -gt 0 -and $transient -le 0xffff) { return ('{0:X4}' -f $transient) }
    }
    throw "Windows did not expose a keyboard language ID for $LanguageTag. Open Language settings to manage its keyboards."
}
