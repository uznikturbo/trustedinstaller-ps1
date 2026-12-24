param([string]$Command = "C:\Windows\System32\cmd.exe")

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
	Write-Host "Run PowerShell with admin privileges" -Foreground RED
	exit 1
}

$code = @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public class TI {
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool OpenProcessToken(IntPtr hProcess, uint access, out IntPtr hToken);
	[DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Auto)]
	static extern bool LookupPrivilegeValue(string host, string name, out long luid);
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool AdjustTokenPrivileges(IntPtr hToken, bool disableAll, ref TP newState, int len, IntPtr prev, IntPtr retLen);
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool ImpersonateLoggedOnUser(IntPtr hToken);
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool RevertToSelf();
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool SetTokenInformation(IntPtr hToken, int infoClass, ref uint info, int len);
	[DllImport("advapi32.dll", SetLastError=true)]
	static extern bool DuplicateTokenEx(IntPtr hExisting, uint access, IntPtr attr, int impLevel, int tokenType, out IntPtr hNew);
	[DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
	static extern bool CreateProcessAsUserW(IntPtr hToken, string app, string cmd, IntPtr procAttr, IntPtr threadAttr, bool inherit, int flags, IntPtr env, string dir, ref SI si, out PI pi);
	[DllImport("kernel32.dll", SetLastError=true)]
	static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
	[DllImport("kernel32.dll", SetLastError=true)]
	static extern bool CloseHandle(IntPtr h);
	[DllImport("kernel32.dll", SetLastError=true)]
	static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

	[StructLayout(LayoutKind.Sequential, Pack=4)]
	struct TP { public int Count; public long Luid; public int Attr; }

	[StructLayout(LayoutKind.Sequential)]
	struct SI {
		public int cb; public string r1, desktop, title;
		public int x, y, xs, ys, xcc, ycc, fa, flags;
		public short show, r2; public IntPtr r3, i, o, e;
	}

	[StructLayout(LayoutKind.Sequential)]
	struct PI { public IntPtr hP, hT; public int pid, tid; }

	static void EnablePriv(IntPtr hToken, string name) {
		long luid;
		LookupPrivilegeValue(null, name, out luid);
		TP tp = new TP { Count = 1, Luid = luid, Attr = 2 };
		AdjustTokenPrivileges(hToken, false, ref tp, Marshal.SizeOf(tp), IntPtr.Zero, IntPtr.Zero);
	}

	public static void Run(string cmdLine) {
		IntPtr selfTok;
		OpenProcessToken(Process.GetCurrentProcess().Handle, 0x0028, out selfTok);
		EnablePriv(selfTok, "SeDebugPrivilege");
		EnablePriv(selfTok, "SeImpersonatePrivilege");
		CloseHandle(selfTok);

		int wlPid = Process.GetProcessesByName("winlogon")[0].Id;
		IntPtr hWl = OpenProcess(0x0400, false, wlPid);
		if (hWl == IntPtr.Zero)
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "OpenProcess(WL) err=" + Marshal.GetLastWin32Error());

		IntPtr hWlTok, hSysTok;
		if (!OpenProcessToken(hWl, 0x0002 | 0x0008, out hWlTok))
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "OpenProcessToken(WL) err=" + Marshal.GetLastWin32Error());

		if (!DuplicateTokenEx(hWlTok, 0x000F01FF, IntPtr.Zero, 2, 2, out hSysTok))
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "DuplicateTokenEx(WL) err=" + Marshal.GetLastWin32Error());

		EnablePriv(hSysTok, "SeAssignPrimaryTokenPrivilege");
		EnablePriv(hSysTok, "SeIncreaseQuotaPrivilege");
		EnablePriv(hSysTok, "SeTcbPrivilege");

		if (!ImpersonateLoggedOnUser(hSysTok))
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "Impersonate(SYS) err=" + Marshal.GetLastWin32Error());

		int tiPid = Process.GetProcessesByName("TrustedInstaller")[0].Id;
		IntPtr hTi = OpenProcess(0x0400, false, tiPid);
		if (hTi == IntPtr.Zero)
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "OpenProcess(TI)");

		IntPtr hTiTok, hDupTok;
		if (!OpenProcessToken(hTi, 0x0002 | 0x0008, out hTiTok))
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "OpenProcessToken(TI) err=" + Marshal.GetLastWin32Error());

		if (!DuplicateTokenEx(hTiTok, 0x02000000, IntPtr.Zero, 2, 1, out hDupTok))
			throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "DuplicateTokenEx(TI)");

		uint sid = (uint)Process.GetCurrentProcess().SessionId;
		if (!SetTokenInformation(hDupTok, 12, ref sid, 4)) {
			Console.WriteLine("SetTokenInformation error: " + Marshal.GetLastWin32Error());
		}

		SI si = new SI();
		si.cb = Marshal.SizeOf(si);
		si.desktop = null;
		si.flags = 1;
		si.show = 5;
		PI pi;
		if (!CreateProcessAsUserW(hDupTok, null, cmdLine, IntPtr.Zero, IntPtr.Zero, false, 0, IntPtr.Zero, null, ref si, out pi)) {
			int err = Marshal.GetLastWin32Error();
			RevertToSelf();
			throw new System.ComponentModel.Win32Exception(err);
		}
		
		WaitForSingleObject(pi.hP, 0xFFFFFFFF);
		RevertToSelf();
		CloseHandle(pi.hP); CloseHandle(pi.hT);
		CloseHandle(hDupTok); CloseHandle(hTiTok); CloseHandle(hTi);
		CloseHandle(hSysTok); CloseHandle(hWlTok); CloseHandle(hWl);
	}
}
"@

Add-Type -TypeDefinition $code -Language CSharp
Start-Service TrustedInstaller -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300
[TI]::Run($Command)
