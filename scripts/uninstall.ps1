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
$tip = if ($key) { '0409:' + $key.PSChildName.ToUpperInvariant() } else { $record.InputTip }
if ($tip -and $tip -notmatch '^0409:A[0-9A-F]{3}0409$') { throw 'Unexpected per-user registration record.' }
if ($tip) {
    $languages = Get-WinUserLanguageList
    $english = $languages | Where-Object LanguageTag -EQ 'en-US'
    if ($english -and $english.InputMethodTips.Remove($tip)) {
        if (!$english.InputMethodTips.Count) { $english.InputMethodTips.Add($fallback) }
        if ((Get-WinDefaultInputMethodOverride).InputMethodTip -eq $tip) {
            if (!$english.InputMethodTips.Contains($fallback)) { $english.InputMethodTips.Add($fallback) }
            Set-WinDefaultInputMethodOverride -InputTip $fallback
        }
        Set-WinUserLanguageList -LanguageList $languages -Force
    }
    if ($key) { [void](Set-KeyboardInCurrentSession $tip -Disable) }
}
if ($key) { Invoke-ElevatedPhase $PSCommandPath }
if (Get-OwnedLayout) { throw 'Machine registration remains.' }
if ($record) { Remove-ItemProperty -LiteralPath $userState -Name InputTip }
Write-Host 'US-DE-TR removed. The standard US fallback and other layouts remain available.'
