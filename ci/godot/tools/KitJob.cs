// Ties the processes the kit starts to the kit's own life on Windows (#462): each child goes into a job object of its own,
// made with JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE, whose only handle the kit's process holds while the child runs. When the
// kit's process ends first, however it ends (an exception, or an agent stopping it with TaskStop), Windows closes the
// handle and ends every process in the job, with the children they started after joining it. When the child ends first,
// Release clears the limit before closing the handle, so what it left running on purpose lives on. Compiled into the
// PowerShell session with Add-Type (lib/Common.ps1, Register-KitChild), on Windows only.
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace GodotCi
{
    public static class KitJob
    {
        const int JobObjectExtendedLimitInformation = 9;
        const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000;

        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimitInformation
        {
            public long PerProcessUserTimeLimit;
            public long PerJobUserTimeLimit;
            public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize;
            public UIntPtr MaximumWorkingSetSize;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass;
            public uint SchedulingClass;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct IoCounters
        {
            public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct ExtendedLimitInformation
        {
            public BasicLimitInformation BasicLimitInformation;
            public IoCounters IoInfo;
            public UIntPtr ProcessMemoryLimit;
            public UIntPtr JobMemoryLimit;
            public UIntPtr PeakProcessMemoryUsed;
            public UIntPtr PeakJobMemoryUsed;
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern IntPtr CreateJobObject(IntPtr attributes, string name);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref ExtendedLimitInformation info, int length);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr handle);

        static bool SetKillOnClose(IntPtr job, bool kill)
        {
            var info = new ExtendedLimitInformation();
            info.BasicLimitInformation.LimitFlags = kill ? JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE : 0;
            return SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref info, Marshal.SizeOf(typeof(ExtendedLimitInformation)));
        }

        // Puts a started process in a job of its own that ends it, and the children it starts from then on, when the kit's
        // process ends. Returns the job for Release, or IntPtr.Zero with the reason when Windows refuses: the run goes on
        // without the tie rather than failing.
        public static IntPtr Add(IntPtr processHandle, out string reason)
        {
            reason = null;
            IntPtr job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) { reason = new Win32Exception(Marshal.GetLastWin32Error()).Message; return IntPtr.Zero; }
            if (SetKillOnClose(job, true) && AssignProcessToJobObject(job, processHandle)) return job;
            reason = new Win32Exception(Marshal.GetLastWin32Error()).Message;
            CloseHandle(job);
            return IntPtr.Zero;
        }

        // After the process has ended normally: lets what it left running on purpose (a build server) live on, as without
        // the job, and closes the handle.
        public static void Release(IntPtr job)
        {
            if (job == IntPtr.Zero) return;
            SetKillOnClose(job, false);
            CloseHandle(job);
        }
    }
}