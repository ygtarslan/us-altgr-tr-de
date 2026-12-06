[CmdletBinding()]
param([switch]$Machine)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'layout.ps1')
[void](Assert-NativeProcess)
$systemFile = Join-Path ([Environment]::SystemDirectory) $dllName

if ($Machine) {
    Assert-Elevated
    Invoke-LayoutLock {
        $key = Get-OwnedLayout
        if (!$key) { return }
        if (Test-Path -LiteralPath $systemFile) {
            if ((Get-FileHash -LiteralPath $systemFile).Hash -ne $key.GetValue($hashName)) {
                throw 'The DLL does not match the ownership record, so it was left in place.'
            }
            [IO.File]::Delete($systemFile)
        }
        Remove-Item -LiteralPath $key.PSPath
    }
    return
}

$key = Get-OwnedLayout
$record = Get-ItemProperty -LiteralPath $userState -Name InputTip -ErrorAction SilentlyContinue
$klid = if ($key) { $key.PSChildName } elseif ($record.InputTip -match '^[0-9A-F]{4}:(A[0-9A-F]{3}0409)$') { $Matches[1] }
if ($klid) {
    $languages = Get-WinUserLanguageList
    $removed = @()
    foreach ($language in $languages) {
        $owned = @($language.InputMethodTips | Where-Object { $_ -match "^[0-9A-F]{4}:$klid$" })
        if (!$owned.Count) { continue }
        foreach ($tip in $owned) {
            [void]$language.InputMethodTips.Remove($tip)
            $removed += $tip
        }
        if (!$language.InputMethodTips.Count) {
            $default = (New-WinUserLanguageList $language.LanguageTag)[0].InputMethodTips
            foreach ($tip in $default) { $language.InputMethodTips.Add($tip) }
        }
    }
    if ($removed.Count) {
        Set-WinUserLanguageList -LanguageList $languages -Force
        if ((Get-WinDefaultInputMethodOverride).InputMethodTip -in $removed) {
            $next = $languages | ForEach-Object { $_.InputMethodTips } | Select-Object -First 1
            if ($next) { Set-WinDefaultInputMethodOverride -InputTip $next }
        }
        if ($key) {
            foreach ($tip in $removed) { [void](Set-KeyboardInCurrentSession $tip -Disable) }
        }
    }
}
if ($key) { Invoke-ElevatedPhase $PSCommandPath }
if (Get-OwnedLayout) { throw 'Machine registration remains.' }
if ($record) { Remove-ItemProperty -LiteralPath $userState -Name InputTip }
Write-Host 'US-DE-TR removed. The other keyboard layouts remain available.'
