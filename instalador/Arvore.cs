namespace Estrato.Captura {
    using System;
    using System.ComponentModel;
    using System.IO;
    using System.Runtime.InteropServices;
    using System.Text;
    using System.Threading;
    using Microsoft.Win32.SafeHandles;

    // JOB_LIST associates the first process at creation. A short-lived launcher
    // can start a child and exit before a monitoring process gets scheduled.
    public sealed class Arvore : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        struct Startup {
            public int cb;
            public IntPtr reserved, desktop, title;
            public int x, y, xSize, ySize, xChars, yChars, fill, flags;
            public short show, reservedSize;
            public IntPtr reservedBuffer, stdin, stdout, stderr, attributes;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Started { public IntPtr process, thread; public int pid, tid; }
        [StructLayout(LayoutKind.Sequential)]
        struct Accounting {
            public long user, kernel, periodUser, periodKernel;
            public uint pageFaults, total, active, terminated;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Memory {
            public uint cb, faults;
            public UIntPtr peak, working, peakPaged, paged, peakNonPaged, nonPaged, pageFile, peakPageFile, privateBytes;
        }
        [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateJobObjectW(IntPtr security, string name);
        [DllImport("kernel32", SetLastError=true)]
        static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
        [DllImport("kernel32", SetLastError=true)]
        static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr key, IntPtr value, IntPtr size, IntPtr previous, IntPtr returned);
        [DllImport("kernel32")] static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool CreateProcessW(string image, StringBuilder command, IntPtr sa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref Startup startup, out Started process);
        [DllImport("kernel32", SetLastError=true)]
        static extern bool QueryInformationJobObject(SafeFileHandle job, int info, out Accounting result, int size, IntPtr written);
        [DllImport("kernel32", SetLastError=true)]
        static extern bool GetProcessTimes(SafeFileHandle handle, out long created, out long finished, out long kernel, out long user);
        [DllImport("kernel32", SetLastError=true)]
        static extern bool GetExitCodeProcess(SafeFileHandle handle, out uint code);
        [DllImport("kernel32", SetLastError=true)]
        static extern uint WaitForSingleObject(SafeFileHandle handle, uint timeout);
        [DllImport("psapi", SetLastError=true)]
        static extern bool GetProcessMemoryInfo(SafeFileHandle handle, ref Memory counters, int size);
        readonly SafeFileHandle job;
        SafeFileHandle process;
        public int Pid { get; private set; }
        public DateTime Inicio { get; private set; }
        public long PicoResidente { get; private set; }
        public long MaxPrivado { get; private set; }
        public int Amostras { get; private set; }
        public int Saida { get; private set; }

        Arvore() { job=CreateJobObjectW(IntPtr.Zero,null); Check(!job.IsInvalid); }
        static void Check(bool ok) { if(!ok)throw new Win32Exception(Marshal.GetLastWin32Error()); }
        public static Arvore Iniciar(string image,string args,string directory) {
            var tree=new Arvore();
            try { tree.Launch(image,args,directory);return tree; }
            catch { tree.Dispose();throw; }
        }
        void Launch(string image,string args,string directory) {
            var size=IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero,1,0,ref size);
            if(size==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            IntPtr list=Marshal.AllocHGlobal(size), value=IntPtr.Zero;
            bool initialized=false;
            try {
                Check(InitializeProcThreadAttributeList(list,1,0,ref size));initialized=true;
                value=Marshal.AllocHGlobal(IntPtr.Size);
                Marshal.WriteIntPtr(value,job.DangerousGetHandle());
                Check(UpdateProcThreadAttribute(list,0,new IntPtr(0x2000D),value,new IntPtr(IntPtr.Size),IntPtr.Zero,IntPtr.Zero));
                var startup=new Startup { cb=Marshal.SizeOf(typeof(Startup)), attributes=list };
                var command=new StringBuilder("\""+image+"\" "+args);
                Started result;
                Check(CreateProcessW(image,command,IntPtr.Zero,IntPtr.Zero,false,0x80000,IntPtr.Zero,directory,ref startup,out result));
                process=new SafeFileHandle(result.process,true);
                using(new SafeFileHandle(result.thread,true)) { Pid=result.pid; }
                long created,finished,kernel,user;
                Check(GetProcessTimes(process,out created,out finished,out kernel,out user));
                Inicio=DateTime.FromFileTimeUtc(created);
            } finally {
                if(initialized)DeleteProcThreadAttributeList(list);
                Marshal.FreeHGlobal(list);
                if(value!=IntPtr.Zero)Marshal.FreeHGlobal(value);
            }
        }
        bool raizEncerrada;
        public void Aguardar() { while(!AguardarPor(Timeout.Infinite)){} }
        // Devolve true quando a raiz saiu e o job ficou sem processos; false quando o prazo passa antes.
        // Permite que o chamador meça o trace entre as esperas sem perder as amostras de memória.
        public bool AguardarPor(int milissegundos) {
            var relogio=System.Diagnostics.Stopwatch.StartNew();
            Func<bool> esgotado=()=>milissegundos!=Timeout.Infinite && relogio.ElapsedMilliseconds>=milissegundos;
            var mem=new Memory { cb=(uint)Marshal.SizeOf(typeof(Memory)) };
            while(!raizEncerrada) {
                if(GetProcessMemoryInfo(process,ref mem,(int)mem.cb)) {
                    PicoResidente=Math.Max(PicoResidente,(long)mem.peak.ToUInt64());
                    MaxPrivado=Math.Max(MaxPrivado,(long)mem.privateBytes.ToUInt64());
                    Amostras++;
                }
                uint wait=WaitForSingleObject(process,25);
                if(wait==0) {
                    uint code;Check(GetExitCodeProcess(process,out code));Saida=unchecked((int)code);
                    raizEncerrada=true;break;
                }
                if(wait!=258)throw new Win32Exception(Marshal.GetLastWin32Error());
                if(esgotado())return false;
            }
            for(;;) {
                Accounting counts;
                Check(QueryInformationJobObject(job,1,out counts,Marshal.SizeOf(typeof(Accounting)),IntPtr.Zero));
                if(counts.active==0)return true;
                if(esgotado())return false;
                Thread.Sleep(200);
            }
        }
        public void Dispose() { if(process!=null)process.Dispose();job.Dispose(); }
    }
}
