[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'layout.ps1')
[void](Assert-NativeProcess)
$project = Split-Path $PSScriptRoot -Parent
if (!('KeyboardApi' -as [type])) { Add-Type -Path (Join-Path $project 'tests\KeyboardApi.cs') }

$registered = Get-OwnedLayout
if (!$registered) { throw 'US-DE-TR is not registered.' }
$klid = $registered.PSChildName.ToUpperInvariant()
$tip = "0409:$klid"
$systemFile = Join-Path ([Environment]::SystemDirectory) $dllName
if ((Get-FileHash -LiteralPath $systemFile).Hash -ne $registered.GetValue($hashName)) { throw 'Installed DLL differs from its registration record.' }
if ([KeyboardApi]::DisplayName($systemFile) -cne $layoutName) { throw 'The DLL display-name resource is incorrect.' }
$profileKey = Get-Item -LiteralPath 'HKCU:\Control Panel\International\User Profile\en-US'
$inputTips = $profileKey.GetValueNames()
if ($tip -notin $inputTips -or $fallback -notin $inputTips) { throw 'Both custom and stock US keyboards must be enabled.' }

$nativeId = 0xf000 -bor [Convert]::ToInt32($registered.GetValue('Layout Id'), 16)
$loaded = @{}
foreach ($layout in [KeyboardApi]::Layouts()) {
    $loaded[('{0:X8}' -f ($layout.ToInt64() -band 0xffffffffL))] = $layout
}
$customId = '{0:X4}0409' -f $nativeId
$custom = $loaded[$customId]
$us = $loaded['04090409']
if (!$custom -or !$us) {
    throw "Both keyboards must be loaded in this session. Custom HKL $customId, US HKL 04090409. Loaded: $($loaded.Keys -join ', '). Try a new sign-in if installation was just completed."
}

$script:verified = 0
function Assert-Equal {
    param([string]$Label, [object]$Actual, [object]$Expected)
    if ($Actual -cne $Expected) {
        if ($Actual -is [string] -and $Expected -is [string]) {
            $actualCodes = ($Actual.ToCharArray() | ForEach-Object { 'U+{0:X4}' -f [int]$_ }) -join ' '
            $expectedCodes = ($Expected.ToCharArray() | ForEach-Object { 'U+{0:X4}' -f [int]$_ }) -join ' '
            throw "$Label expected [$expectedCodes], got [$actualCodes]."
        }
        throw "$Label expected [$Expected], got [$Actual]."
    }
    $script:verified++
}
Assert-Equal 'Custom keyboard is enabled in Windows Text Services' ([KeyboardApi]::IsEnabledInTextServices($custom)) $true
Assert-Equal 'US fallback is enabled in Windows Text Services' ([KeyboardApi]::IsEnabledInTextServices($us)) $true

$shift = @(0x10, 0xa0)
$ctrl = @(0x11, 0xa2)
$altGr = @(0x11, 0xa2, 0x12, 0xa5)
$leftAlt = @(0x12, 0xa4)
$ctrlLeftAlt = @(0x11, 0xa2, 0x12, 0xa4)
$scans = @(1..0x7f) + @(0x10,0x19,0x1c,0x1d,0x20,0x21,0x22,0x24,0x2e,0x30,0x32,0x35,0x37,
    0x38,0x46,0x47,0x48,0x49,0x4b,0x4d,0x4f,0x50,0x51,0x52,0x53,0x5b,0x5c,0x5d | ForEach-Object { 0xe000 -bor $_ }) + 0xe11d

foreach ($scan in $scans) {
    $vk = [KeyboardApi]::MapVirtualKeyExW($scan, 3, $us)
    Assert-Equal "Scan $('{0:X4}' -f $scan)" ([KeyboardApi]::MapVirtualKeyExW($scan, 3, $custom)) $vk
    if (!$vk) { continue }
    $scanByte = $scan -band 0xff
    foreach ($caps in $false, $true) {
        foreach ($mode in 'Base', 'Shift', 'Ctrl', 'CtrlShift', 'LeftAlt') {
            $state = [int[]]@(switch ($mode) {
                Shift { $shift }
                Ctrl { $ctrl }
                CtrlShift { $ctrl + $shift }
                LeftAlt { $leftAlt }
            })
            $label = ('Scan {0:X4} VK {1:X2} {2} Caps={3}' -f $scan, $vk, $mode, $caps)
            Assert-Equal $label ([KeyboardApi]::Character($vk, $scanByte, $custom, $caps, 0, $state)) (
                [KeyboardApi]::Character($vk, $scanByte, $us, $caps, 0, $state))
        }
    }
}

for ($vk = 0x60; $vk -le 0x6f; $vk++) {
    $scan = [KeyboardApi]::MapVirtualKeyExW($vk, 0, $us)
    Assert-Equal ('Keypad VK {0:X2}' -f $vk) ([KeyboardApi]::Character($vk, $scan, $custom, $false, 0, @())) (
        [KeyboardApi]::Character($vk, $scan, $us, $false, 0, @()))
}

$pairs = @(
    @('A', 0x00e4, 0x00c4, $false), @('B', 0x00df, 0x1e9e, $false),
    @('C', 0x00e7, 0x00c7, $true),  @('G', 0x011f, 0x011e, $true),
    @('I', 0x0131, 0x0130, $true),  @('O', 0x00f6, 0x00d6, $true),
    @('S', 0x015f, 0x015e, $true),  @('U', 0x00fc, 0x00dc, $true)
)
foreach ($pair in $pairs) {
    $vk = [int][char]$pair[0]
    $scan = [KeyboardApi]::MapVirtualKeyExW($vk, 0, $custom)
    foreach ($caps in $false, $true) {
        foreach ($shifted in $false, $true) {
            $index = 1 + [int]($shifted -xor ($caps -and $pair[3]))
            $expected = [string][char]$pair[$index]
            $mods = if ($shifted) { $shift } else { @() }
            Assert-Equal "$($pair[0]) AltGr Shift=$shifted Caps=$caps" (
                [KeyboardApi]::Character($vk, $scan, $custom, $caps, 0, ($altGr + $mods))) $expected
            Assert-Equal "$($pair[0]) Ctrl+LeftAlt Shift=$shifted Caps=$caps" (
                [KeyboardApi]::Character($vk, $scan, $custom, $caps, 0, ($ctrlLeftAlt + $mods))) $expected
        }
    }
}
Assert-Equal 'AltGr+Minus' ([KeyboardApi]::Character(0xbd, 0x0c, $custom, $false, 0, $altGr)) ([string][char]0x2013)
Assert-Equal 'AltGr+Shift+Minus' ([KeyboardApi]::Character(0xbd, 0x0c, $custom, $false, 0, ($altGr + $shift))) ([string][char]0x2014)
Assert-Equal 'AltGr+T' ([KeyboardApi]::Character(0x54, 0x14, $custom, $false, 0, $altGr)) ([string][char]0x20ba)
Assert-Equal 'AltGr+Shift+T' ([KeyboardApi]::Character(0x54, 0x14, $custom, $false, 0, ($altGr + $shift))) ''

[pscustomobject]@{
    KLID = $klid
    InputTip = $tip
    CustomHKL = $customId
    UsHKL = '04090409'
    AssertionsPassed = $script:verified
    ListedByEnabledLayoutCatalog = $tip -in [KeyboardApi]::EnabledEnglishKeyboards()
}
