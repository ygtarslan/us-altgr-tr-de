[CmdletBinding()]
param([string]$LanguageTag)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'layout.ps1')
[void](Assert-NativeProcess)
$key = Get-OwnedLayout
if (!$key) { throw 'Install the layout before adding it to your keyboards.' }

$languages = Get-WinUserLanguageList
if (!$LanguageTag) { $LanguageTag = $languages[0].LanguageTag }
$language = $languages | Where-Object LanguageTag -EQ $LanguageTag
if (!$language) { throw "$LanguageTag is not in your existing preferred-language list." }
$languageId = Get-InputLanguageId $language.LanguageTag
$inputTip = "${languageId}:$($key.PSChildName.ToUpperInvariant())"
if (!$language.InputMethodTips.Contains($inputTip)) {
    $language.InputMethodTips.Add($inputTip)
    Set-WinUserLanguageList -LanguageList $languages -Force
}
$sessionEnabled = Set-KeyboardInCurrentSession $inputTip
$nativeId = 0xf000 -bor [Convert]::ToInt32($key.GetValue('Layout Id'), 16)
$loaded = [UsDeTrInput]::IsLoaded([uint32](([long]$nativeId -shl 16) -bor [Convert]::ToInt32($languageId, 16)))
$profileKey = Get-Item -LiteralPath "HKCU:\Control Panel\International\User Profile\$($language.LanguageTag)"
if ($profileKey.GetValueNames() -notcontains $inputTip) {
    throw "Windows did not retain the keyboard under $($language.LanguageTag). Open Language settings to review its keyboard options."
}
if (!$sessionEnabled -or !$loaded) {
    Write-Warning 'The keyboard profile is saved. The DLL is not yet available through this Windows session; verify after a new sign-in.'
}
[pscustomobject]@{ Language = $language.LanguageTag; InputTip = $inputTip; LoadedInSession = $loaded }
