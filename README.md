# US-DE-TR

**US QWERTY – Turkish & German** is an English (United States) Windows keyboard
layout DLL for ANSI QWERTY keyboards. Windows loads its standard
`KbdLayerDescriptor` export. The DLL contains keyboard tables and resources,
has no entry point, and imports no libraries.

| Key | Right Alt (AltGr) | Right Alt + Shift |
|---|---|---|
| A | ä | Ä |
| B | ß | ẞ |
| C | ç | Ç |
| G | ğ | Ğ |
| I | ı | İ |
| O | ö | Ö |
| S | ş | Ş |
| U | ü | Ü |
| T | ₺ | |
| - | – | — |

T and Minus preserve extra mappings from the Turkish reference. Caps Lock
affects base letters in the same way as stock US, so the base I key produces
`i` and `I`. On C, G, I, O, S and U, Caps Lock also inverts the AltGr case,
matching the Turkish reference. On A and B, Shift alone selects the case in
the AltGr layer. T and Minus keep their symbol mappings with Caps Lock on.

Windows translates Right Alt on an AltGr layout as Ctrl+Alt. Pressing Left
Ctrl+Left Alt can therefore produce the same characters, and an application
that handles Ctrl+Alt shortcuts may intercept these chords. Left Alt alone
retains its menu and shortcut behavior. Input changes are implemented wholly
by the layout tables.

## Build

Use the [Microsoft Enterprise WDK](https://learn.microsoft.com/windows-hardware/drivers/download-the-wdk)
or an installation with MSVC, the Windows SDK, and the WDK of matching build
versions. Mount the EWDK ISO, then run PowerShell from this directory.

```powershell
.\scripts\build.ps1
```

By default the build compiles the vendored Microsoft US sample first as a
toolchain check. The baseline DLL remains in the build output and is never
part of the keyboard installer. The build hashes and checks the custom DLL's
PE architecture, absence of an entry point and imports, and export of
`KbdLayerDescriptor` at ordinal 1. See `artifacts\<architecture>\build-info.json`
for tool versions and hashes. For a toolchain at a custom path, pass
`-KitRoot` (the `Windows Kits\10` directory) and `-MsvcRoot` (the specific
`VC\Tools\MSVC\<version>` directory). The build targets the native architecture
by default. Other target compilers can be requested with `-Architecture`
when present. A build on one architecture does not validate any other target.

## Install, test and remove

Run these commands from a native PowerShell session under the account that
will type with the keyboard. The installer asks for elevation for copying to
System32 and machine-wide layout registration. It assigns an unused custom
KLID and adds it to the current user's English (United States) input methods,
along with stock US as a fallback if needed. Other input methods and the
current default are preserved.

```powershell
.\scripts\install.ps1
.\scripts\test.ps1
.\scripts\uninstall.ps1
```

The install output includes the assigned KLID, input tip, installed path, and
SHA-256. The script records ownership and the artifact hash in the machine
registration and the input tip in the user's registry. Repeat installation of
the same build is safe. Uninstall removes the owned layout and leaves the US
fallback. If an in-use DLL cannot be removed or updated, switch to stock US
and try after closing applications or signing out and in.

The automated test compares the installed DLL to the running Windows US
layout through scan-code and Unicode translation APIs. It also checks the
display-name resource, the user input profile, and Windows Text Services
Framework enablement. This tests Windows' keyboard engine separately from
the visual input picker and physical keyboard.

On Windows 11 Pro 26H2 build 26300.10075 (x64), the native loader activated
KLID `A1000409` and 1,672 automated assertions passed against stock US.
Settings showed the registration as **Unavailable input method**, Windows'
enabled-layout catalog omitted it, and the PC owner confirmed its absence
from **Win+Space**. These checks measure separate Windows surfaces. The DLL
and its registration passed native validation, but this Windows build did
not offer the custom layout in its picker during the test. Notepad switching,
physical input and picker behavior after a fresh sign-in remain unverified.

## GUI and physical verification

1. In Windows Settings, open **Time & language → Language & region**,
   then **English (United States) → Language options**. Verify that both **US**
   and **US QWERTY – Turkish & German** are listed. Some Windows versions
   display the custom row as **Unavailable input method**.
2. With Notepad focused, select **US** using **Win+Space**. Press Right Alt+A.
   Then select the custom layout and repeat; it should produce `ä`. Repeat
   the switch away and back. If Windows has just installed a layout but the
   picker still shows the old list, save your work and sign out and back in
   to refresh the session.
3. On the Kemove DK61 Snowfox, use **Fn+W** to select Profile 2. In the custom
   layout, type `a b c g i o s u` and standard US punctuation. Repeat with
   Right Alt, then Right Alt+Shift, and compare with the table. On I, also
   test Caps Lock by itself and Caps Lock with Right Alt.

## Provenance

The [Microsoft US sample](https://github.com/microsoft/Windows-driver-samples/tree/main/input/layout/kbdus)
is vendored unchanged in `upstream/kbdus`. The
[Microsoft German sample](https://github.com/microsoft/Windows-driver-samples/tree/main/input/layout/all_kbds/kbdgr)
informed the modifier and AltGr flag design.
[bozbalci/win-traltq](https://github.com/bozbalci/win-traltq) provided the Turkish
key assignments. The Microsoft sample and its derivative retain Microsoft's
notices and use the included Microsoft Public License.
