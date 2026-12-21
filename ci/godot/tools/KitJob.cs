// Ties the processes the kit starts to the kit's own life on Windows (#462). On first use the kit's own process joins a job
// object; every process it starts from then on is in that job from its creation, so a child that starts children of its own
// at once (Godot's console wrapper starting godot.exe, dotnet test starting a testhost) leaves none outside it. While at least
// one tied program runs, the job has JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: if the kit's process then ends, however it ends (an
// exception, or an agent stopping it with TaskStop), Windows closes the job's only handle and ends everything in it. When the
// last tied program has ended the limit is cleared, so what a program left running on purpose (a build server) lives on, and
// so does anything the kit starts outside a tied run. The handle is not inheritable, so no child keeps the job open.
// Compiled into the PowerShell session with Add-Type (lib/Common.ps1, Open-KitTie), on Windows only.
using System;
using System.ComponentModel;
using System.Diagnostics;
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

        static readonly object Gate = new object();
        static IntPtr job = IntPtr.Zero;
        static string failed;
        static int running;

        static bool SetKillOnClose(bool kill)
        {
            var info = new ExtendedLimitInformation();
            info.BasicLimitInformation.LimitFlags = kill ? JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE : 0;
            return SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref info, Marshal.SizeOf(typeof(ExtendedLimitInformation)));
        }

        static string LastError() { return new Win32Exception(Marshal.GetLastWin32Error()).Message; }

        // Before a tied program starts. Returns null, or why the kit cannot be tied (then the run goes on without it, and every
        // later call returns the same reason at once).
        public static string Enter()
        {
            lock (Gate)
            {
                if (failed != null) return failed;
                if (job == IntPtr.Zero)
                {
                    IntPtr handle = CreateJobObject(IntPtr.Zero, null);
                    if (handle == IntPtr.Zero) return failed = "CreateJobObject: " + LastError();
                    if (!AssignProcessToJobObject(handle, Process.GetCurrentProcess().Handle))
                    {
                        failed = "AssignProcessToJobObject: " + LastError();
                        CloseHandle(handle);
                        return failed;
                    }
                    job = handle;
                }
                if (running == 0 && !SetKillOnClose(true)) return "SetInformationJobObject: " + LastError();
                running++;
                return null;
            }
        }

        // After a tied program has ended (once per Enter that returned null).
        public static void Leave()
        {
            lock (Gate)
            {
                if (running == 0) return;
                running--;
                if (running == 0) SetKillOnClose(false);
            }
        }
    }
}
