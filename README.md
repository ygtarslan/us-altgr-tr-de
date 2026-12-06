# US AltGr — Turkish & German

US ANSI QWERTY with Turkish and German characters on Right Alt. Windows
lists the layout as **US QWERTY – Turkish & German** under English
(United States). It also works with a standard US ANSI keyboard.

The x64 release is validated on Windows 11 Pro 26H2, build 26300.10075.
Setup requires an administrator for the system-wide DLL registration.
The installed layout uses Windows' native keyboard engine and runs without
a background application or additional runtime.

## Install

1. Download `us-altgr-tr-de-1.0.0-x64.zip` and its `.sha256` file from the
   release. Compare the published checksum with the output of
   `Get-FileHash .\us-altgr-tr-de-1.0.0-x64.zip -Algorithm SHA256`.
2. Extract the archive and open PowerShell in its `us-altgr-tr-de` folder. Run
   the command below while signed in as the account that will use the
   layout. Approve Windows' prompt for machine-wide registration.
3. Press **Win+Space** and select **English (United States) → US QWERTY –
   Turkish & German**. In Notepad, Right Alt+A should type `ä`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\install.ps1
```

The process-level execution policy in the command leaves system policy
alone. If Windows marked the extracted scripts as downloaded and
RemoteSigned rejects them, verify the release checksum and inspect the
scripts first. You can then remove the download marker from just those
scripts with `Get-ChildItem .\scripts -Filter '*.ps1' | Unblock-File`.

The installer keeps the current default keyboard and other input methods.
It adds **US** as a fallback if needed. If you enter a different
administrator's credentials, the keyboard is still enabled for the
account that started the installer.

## Key map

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
| Minus | – | — |

Caps Lock affects base letters as it does on stock US. It also inverts
AltGr case on C, G, I, O, S and U. Shift alone controls AltGr case on A and
B. Windows treats AltGr as Ctrl+Alt, so application shortcuts bound to
Ctrl+Alt can intercept the same chords.

## Verify or remove

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\test.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\uninstall.ps1
```

To check round-trip switching, use **Win+Space** to select stock **US**,
then select the custom layout again. In the custom layout, type
`abcgiosu` normally, with Right Alt, and with Right Alt+Shift. The two
modified lines should be `äßçğıöşü` and `ÄẞÇĞİÖŞÜ`.

If Win+Space still shows an old list after installation, save your work
and try again after signing out and back in. Windows Settings may label
the custom entry **Unavailable input method**. On the tested PC, that
label was observed before the layout later appeared and was selected in
Win+Space. The step that refreshed the picker was not established.

Uninstall removes the project-owned keyboard and preserves stock US.
If Windows has the DLL open, switch to **US** and retry after closing
applications or signing out and back in.

## Build from source

Mount the [Microsoft Enterprise WDK](https://learn.microsoft.com/windows-hardware/drivers/download-the-wdk),
or use an installed MSVC toolset with matching Windows SDK and WDK builds.
Then run:

```powershell
.\scripts\build.ps1
.\scripts\package.ps1
```

Use `-KitRoot` and `-MsvcRoot` with `build.ps1` for tools in custom
locations. The build first compiles the vendored US sample, then checks
the project DLL for the expected PE architecture, the
`KbdLayerDescriptor` export, and absence of an entry point or imported
libraries. Tool versions and the DLL checksum are written to
`artifacts\x64\build-info.json`.

## Validation and credits

- **Automated:** 1,672 assertions passed on Windows 11 x64, covering scan
  codes, stock US translation, AltGr, Caps Lock and Text Services registration.
- **Windows GUI:** The layout was observed selected in the Win+Space picker
  on the tested PC. Physical input, Notepad round-trip switching with this
  native build, and fresh-machine installation remain unverified.
- **Build:** Verified with Enterprise WDK 28000.3231, SDK 10.0.28000.0
  and MSVC 19.51.36252. Only x64 has been built and validated for release.

Microsoft's [US keyboard sample](https://github.com/microsoft/Windows-driver-samples/tree/main/input/layout/kbdus)
is the source baseline. Microsoft's [German keyboard sample](https://github.com/microsoft/Windows-driver-samples/tree/main/input/layout/all_kbds/kbdgr)
informed the modifier and AltGr flag design. Microsoft notices are preserved
in the vendored source and its derivative. See the [Microsoft Public License](LICENSE).
