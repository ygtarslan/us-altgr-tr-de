[CmdletBinding()]
param([string]$ArtifactDirectory, [switch]$Machine)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'layout.ps1')
$architecture = Assert-NativeProcess
if (!$ArtifactDirectory) {
    $ArtifactDirectory = Join-Path (Split-Path $PSScriptRoot -Parent) "artifacts\$architecture"
}
$ArtifactDirectory = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$artifact = Get-VerifiedArtifact $ArtifactDirectory $architecture
$systemFile = Join-Path ([Environment]::SystemDirectory) $dllName

if ($Machine) {
    Assert-Elevated
    Invoke-LayoutLock {
        $existing = Get-OwnedLayout
        if ($existing) {
            if (!(Test-Path -LiteralPath $systemFile -PathType Leaf)) { throw 'The owned layout DLL is missing.' }
            $installedHash = (Get-FileHash -LiteralPath $systemFile).Hash
            if ($existing.GetValue($hashName) -ne $installedHash) { throw 'The installed DLL no longer matches the ownership record.' }
            if ($installedHash -eq $artifact.Hash) { return }
            $stage = $systemFile + ".$([guid]::NewGuid()).tmp"
            $backup = $stage + '.bak'
            try {
                Copy-VerifiedArtifact $artifact $stage
                [IO.File]::Replace($stage, $systemFile, $backup)
                try { Set-ItemProperty -LiteralPath $existing.PSPath -Name $hashName -Value $artifact.Hash }
                catch { [IO.File]::Replace($backup, $systemFile, [NullString]::Value); throw }
                [IO.File]::Delete($backup)
            } finally { [IO.File]::Delete($stage) }
            return
        }

        $all = @(Get-ChildItem -LiteralPath $layoutRoot)
        if ((Test-Path -LiteralPath $systemFile) -or @($all | Where-Object {
            $_.GetValue('Layout File') -ieq $dllName
        }).Count) { throw "An existing unowned $dllName would collide with this installation." }
        $usedKeys = @($all.PSChildName)
        $usedIds = @($all | ForEach-Object { $_.GetValue('Layout Id', '').ToString().TrimStart('0') })
        $klid = 0x100..0xfff | ForEach-Object { 'a{0:x3}0409' -f $_ } |
            Where-Object { $_ -notin $usedKeys } | Select-Object -First 1
        $layoutId = 0x100..0xfff | ForEach-Object { '{0:x}' -f $_ } |
            Where-Object { $_ -notin $usedIds } | Select-Object -First 1
        if (!$klid -or !$layoutId) { throw 'No free custom layout registration slots.' }
        $keyPath = Join-Path $layoutRoot $klid
        $stage = $systemFile + ".$([guid]::NewGuid()).tmp"
        $copied = $false
        $created = $false
        try {
            Copy-VerifiedArtifact $artifact $stage
            [IO.File]::Move($stage, $systemFile)
            $copied = $true
            [void](New-Item -Path $keyPath)
            $created = $true
            $values = @{
                'Layout File' = $dllName
                'Layout Text' = $layoutName
                'Layout Display Name' = '@%SystemRoot%\System32\kbdusdet.dll,-1000'
                'Layout Id' = $layoutId.PadLeft(4, '0')
                $ownerName = $owner
                $hashName = $artifact.Hash
            }
            foreach ($entry in $values.GetEnumerator()) {
                [void](New-ItemProperty -LiteralPath $keyPath -Name $entry.Key -Value $entry.Value -PropertyType String)
            }
        } catch {
            if ($created) { Remove-Item -LiteralPath $keyPath }
            if ($copied) { [IO.File]::Delete($systemFile) }
            throw
        } finally { [IO.File]::Delete($stage) }
    }
    return
}

$key = Get-OwnedLayout
if (!$key -or $key.GetValue($hashName) -ne $artifact.Hash -or !(Test-Path -LiteralPath $systemFile)) {
    Invoke-ElevatedPhase $PSCommandPath $ArtifactDirectory
    $key = Get-OwnedLayout
}
if (!$key -or (Get-FileHash -LiteralPath $systemFile).Hash -ne $artifact.Hash) {
    throw 'Machine registration did not leave the verified DLL installed.'
}
$inputTip = '0409:' + $key.PSChildName.ToUpperInvariant()
$languages = Get-WinUserLanguageList
$english = $languages | Where-Object LanguageTag -EQ 'en-US'
if (!$english) {
    $english = (New-WinUserLanguageList 'en-US')[0]
    $languages.Add($english)
}
$changed = $false
foreach ($tip in $fallback, $inputTip) {
    if (!$english.InputMethodTips.Contains($tip)) { $english.InputMethodTips.Add($tip); $changed = $true }
}
if ($changed) { Set-WinUserLanguageList -LanguageList $languages -Force }
$sessionEnabled = Set-KeyboardInCurrentSession $inputTip
$nativeId = 0xf000 -bor [Convert]::ToInt32($key.GetValue('Layout Id'), 16)
$loaded = [UsDeTrInput]::IsLoaded([uint32](([long]$nativeId -shl 16) -bor 0x0409))
if (!$sessionEnabled -or !$loaded) {
    Write-Warning 'The keyboard profile is saved. The DLL is not yet available through this Windows session; verify after a new sign-in.'
}
$profileKey = Get-Item -LiteralPath 'HKCU:\Control Panel\International\User Profile\en-US'
$activeTips = $profileKey.GetValueNames()
if ($activeTips -notcontains $inputTip -or $activeTips -notcontains $fallback) {
    throw 'Windows did not retain the layout or the US fallback in the current input profile.'
}
if (!(Test-Path -LiteralPath $userState)) { [void](New-Item -Path $userState) }
Set-ItemProperty -LiteralPath $userState -Name InputTip -Value $inputTip
[pscustomobject]@{ Name = $layoutName; KLID = $key.PSChildName; InputTip = $inputTip; DLL = $systemFile; SHA256 = $artifact.Hash; LoadedInSession = $loaded }
