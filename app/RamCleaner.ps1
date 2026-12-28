#Requires -Version 5.1
# RamCleaner.ps1 — Безопасная очистка резервной памяти Windows (Standby List),
# аналогично ISLC и Microsoft RAMMap. Не трогает процессы игр и безопасна для античита.

Set-StrictMode -Version Latest

if (-not ('PCHelper.StandbyCleaner' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace PCHelper
{
    public static class StandbyCleaner
    {
        private const int SystemMemoryListInformation = 80;
        private const int MemoryPurgeStandbyList = 4;
        private const uint TOKEN_ADJUST_PRIVILEGES = 0x0020;
        private const uint TOKEN_QUERY = 0x0008;
        private const uint SE_PRIVILEGE_ENABLED = 0x00000002;

        [StructLayout(LayoutKind.Sequential)]
        private struct LUID
        {
            public uint LowPart;
            public int HighPart;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct TOKEN_PRIVILEGES
        {
            public uint PrivilegeCount;
            public LUID Luid;
            public uint Attributes;
        }

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges,
            ref TOKEN_PRIVILEGES NewState, uint BufferLength, IntPtr PreviousState, IntPtr ReturnLength);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GetCurrentProcess();

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("ntdll.dll")]
        private static extern int NtSetSystemInformation(int SystemInformationClass, IntPtr SystemInformation, int SystemInformationLength);

        private static bool EnablePrivilege(string privilegeName)
        {
            IntPtr hToken;
            if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, out hToken))
                return false;
            try
            {
                LUID luid;
                if (!LookupPrivilegeValue(null, privilegeName, out luid))
                    return false;

                TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
                tp.PrivilegeCount = 1;
                tp.Luid = luid;
                tp.Attributes = SE_PRIVILEGE_ENABLED;

                return AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
            }
            finally
            {
                CloseHandle(hToken);
            }
        }

        public static int PurgeStandbyList()
        {
            EnablePrivilege("SeProfileSingleProcessPrivilege");
            int cmd = MemoryPurgeStandbyList;
            IntPtr ptr = Marshal.AllocHGlobal(sizeof(int));
            try
            {
                Marshal.WriteInt32(ptr, cmd);
                return NtSetSystemInformation(SystemMemoryListInformation, ptr, sizeof(int));
            }
            finally
            {
                Marshal.FreeHGlobal(ptr);
            }
        }
    }
}
'@ -ErrorAction Stop
}

function Get-RamStatusSnapshot {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $totalMb = [math]::Round($os.TotalVisibleMemorySize / 1KB, 0)
        $freeMb  = [math]::Round($os.FreePhysicalMemory / 1KB, 0)
        $usedMb  = $totalMb - $freeMb
        return [PSCustomObject]@{
            TotalMb = [int]$totalMb
            FreeMb  = [int]$freeMb
            UsedMb  = [int]$usedMb
            TotalGb = [math]::Round($totalMb / 1024, 1)
            FreeGb  = [math]::Round($freeMb / 1024, 1)
            UsedGb  = [math]::Round($usedMb / 1024, 1)
        }
    } catch {
        return [PSCustomObject]@{ TotalMb = 0; FreeMb = 0; UsedMb = 0; TotalGb = 0; FreeGb = 0; UsedGb = 0 }
    }
}

function Invoke-StandbyMemoryPurge {
    $before = Get-RamStatusSnapshot
    $status = [PCHelper.StandbyCleaner]::PurgeStandbyList()
    Start-Sleep -Milliseconds 150
    $after = Get-RamStatusSnapshot

    if ($status -eq 0) {
        return [PSCustomObject]@{
            Success  = $true
            NtStatus = $status
            BeforeGb = $before.FreeGb
            AfterGb  = $after.FreeGb
            Message  = "Резервная память (Standby List) очищена! Свободно ОЗУ: $($after.FreeGb) из $($after.TotalGb) ГБ."
        }
    } elseif ($status -eq -1073741727) {
        # 0xC0000061 = STATUS_PRIVILEGE_NOT_HELD
        return [PSCustomObject]@{
            Success  = $false
            NtStatus = $status
            BeforeGb = $before.FreeGb
            AfterGb  = $after.FreeGb
            Message  = 'Для очистки резервной памяти нужны права администратора (запусти через PC-Helper.bat).'
        }
    } else {
        return [PSCustomObject]@{
            Success  = $false
            NtStatus = $status
            BeforeGb = $before.FreeGb
            AfterGb  = $after.FreeGb
            Message  = "Не удалось очистить Standby List (код NTSTATUS: $status)."
        }
    }
}
