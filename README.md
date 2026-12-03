This is a Windows PowerShell tool that removes MuMu Player 12's hidden adware store and replaces its system-privileged Sogou keyboard with Gboard, with an optional telemetry block and a restore path.

## What it does

MuMu Player hides its store from `pm list packages`, so normal Android debloat scripts never see it. This tool compares `dumpsys package` with `pm list packages`, resolves hidden packages with `pm path`, and disables the store for user 0. It can also hide the package and clear its data when ADB is rooted.

The Sogou keyboard (`com.sohu.inputmethod.sogou.chuizi`) runs as `android.uid.system` and is the only installed IME on a default image. The tool only removes it after Gboard is installed, enabled, and confirmed as the current input method.

Optional host telemetry blocking adds a marked block to the Windows hosts file for MuMu's ad and fingerprint domains. It does not use firewall rules.

## Requirements

- Windows 10 or Windows 11
- PowerShell 5.1 or newer
- MuMu Player 12 with ADB enabled
- Gboard installed from Play Store for the keyboard replacement
- ADB root enabled in MuMu settings for package hiding (disabling still works without root)

## Usage

```powershell
git clone https://github.com/Denveous/MuMuPlayerClean.git
cd MuMuPlayerClean
powershell -ExecutionPolicy Bypass -File .\MuMuPlayerClean.ps1 -WhatIf
powershell -ExecutionPolicy Bypass -File .\MuMuPlayerClean.ps1
```

Add the telemetry block:

```powershell
powershell -ExecutionPolicy Bypass -File .\MuMuPlayerClean.ps1 -BlockTelemetry
```

The tool auto-detects the MuMu ADB port. For multiple instances, pass the port or serial:

```powershell
.\MuMuPlayerClean.ps1 -Port 16416
.\MuMuPlayerClean.ps1 -Serial 127.0.0.1:16384
```

## Options

| Option | Effect |
|---|---|
| `-WhatIf` | Shows planned changes without applying them |
| `-Port` | MuMu ADB port, such as `16384` or `16416` |
| `-Serial` | Full ADB serial, such as `127.0.0.1:16384` |
| `-Packages` | Additional package names to disable |
| `-RemoveCloner` | Also removes the optional App Cloner package |
| `-BlockTelemetry` | Adds the MuMu telemetry block to the Windows hosts file |
| `-NoKeyboard` | Leaves the keyboard setup unchanged |
| `-KeepData` | Disables packages without clearing their data |
| `-Restore` | Re-enables the managed packages and removes the hosts block |
| `-AdbPath` | Explicit path to MuMu's `adb.exe` |

## Restore

```powershell
.\MuMuPlayerClean.ps1 -Restore
```

Restore unhides and enables the managed packages, attempts to reinstall any uninstalled system stubs for user 0, re-enables the Sogou IME, and removes the hosts block. It does not change the default input method back.

## Behavior and safety

- The store is disabled and cleared, not uninstalled. System stubs stay in `/system/priv-app` so the change is reversible.
- `pm hide` is used only when ADB is rooted. Without root, the package is still disabled with `pm disable-user`.
- The keyboard path aborts if Gboard is missing, fails to enable, or is not selected successfully. It never leaves the emulator without an IME.
- Protected MuMu components (`nemu-vapi`, OAID, NLP, input packs) are never touched.
- The hosts block is opt-in, uses a marker, and writes a `.mumuplayer-clean.bak` backup before the first edit.
- No firewall rules are added or removed.
- MuMu updates can restore packages. Run the tool again after an update.

## Compatibility

Tested on MuMu Player 12 Global 5.11 with the Android 12 x86_64 image. The package discovery path is version-independent, but the exact store, cloner, and Sogou packages may differ in regional images. Unsupported versions fail without changing packages.

The host gateway on ports 23573 and 24576 is not handled by this tool. See [docs/HOST-HARDENING.md](docs/HOST-HARDENING.md).

## License

MIT. See [LICENSE](LICENSE).
