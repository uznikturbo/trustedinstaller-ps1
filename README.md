# TrustedInstaller Shell (`ti.ps1`)

A lightweight, dependency-free PowerShell script with embedded C# (Win32 API via P/Invoke) that spawns an interactive command prompt or runs any command under the `NT SERVICE\TrustedInstaller` token. No third-party binaries required.

## Features

- **Zero external tools:** Pure PowerShell + inline C# using `advapi32.dll` and `kernel32.dll`.
- **Clean inline executions:** Uses `WaitForSingleObject` so the spawned `cmd.exe` shares the current console cleanly without stdin conflicts.
- **Session-aware:** Switches the duplicated token's `TokenSessionId` to match the caller's active session.
- **Tested on Windows 11.**

## How It Works

1. Enables `SeDebugPrivilege` and `SeImpersonatePrivilege` on the current elevated process token.
2. Opens `winlogon.exe`, duplicates its token as an impersonation token with `TOKEN_ALL_ACCESS` (`0x000F01FF`), enables `SeAssignPrimaryTokenPrivilege`, `SeIncreaseQuotaPrivilege`, and `SeTcbPrivilege`, and calls `ImpersonateLoggedOnUser`.
3. Opens `TrustedInstaller.exe` (make sure the `TrustedInstaller` service is running), opens its token with `TOKEN_DUPLICATE | TOKEN_QUERY` (`0x0002 | 0x0008`), and duplicates it into a primary token (`DuplicateTokenEx`).
4. Updates the duplicated token's `TokenSessionId` (`12`) via `SetTokenInformation` to match the current session.
5. Spawns the target process with `CreateProcessAsUserW` and waits for it to exit via `WaitForSingleObject`.

## Key Win32 Gotchas Handled

- **`TOKEN_PRIVILIGES` alignment:** Declared with `[StructLayout(LayoutKind.Sequential, Pack = 4)]` so `AdjustTokenPrivileges` receives a 16-byte struct instead of a padded 24-byte one.
- **Unicode `STARTUPINFO`:** Declared with `CharSet = CharSet.Unicode` for proper `CreateProcessAsUserW` marshaling.
- **Token access split:** Original system tokens (`winlogon`, `TrustedInstaller`) are opened only with `TOKEN_DUPLICATE | TOKEN_QUERY`, while elevated rights (`TOKEN_ALL_ACCESS`) are requested on the duplicated copy.
- **`0xC0000142` avoidance:** Setting `si.desktop = null` with `dwCreationFlags = 0` and syncing `TokenSessionId` prevents child processes from failing DLL initialization.

## Requirements

- Windows 10 / 11
- PowerShell run **as Administrator**
- The `TrustedInstaller` service (`Windows Modules Installer`) running

## Usage

Open PowerShell **as Administrator** and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\ti.ps1
```

To run a specific command:

```powershell
powershell -ExecutionPolicy Bypass -File .\ti.ps1 -Command "C:\Windows\System32\cmd.exe /l whoami /groups"
```

### Verify Privileges

Inside the spawned `cmd.exe`, run:

```cmd
whoami
whoami /groups | findstr /i "TrustedInstaller"
```

Expected output:
- `whoami` -> `nt authority\system`
- `whoami /groups` -> contains `NT SERVICE\TrustedInstaller`

Type `exit` to return to your PowerShell session.

## Disclaimer

This script is intended for system administration, debugging, and educational purposes. Modifying or deleting protected system files and registry keys with `TrustedInstaller` privileges can break your Windows installation. Use at your own risk.
