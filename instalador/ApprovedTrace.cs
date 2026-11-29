namespace Estrato.Reversao {
    using System;
    using System.Collections.Generic;
    using System.ComponentModel;
    using System.Diagnostics;
    using System.Diagnostics.Eventing.Reader;
    using System.IO;
    using System.Runtime.InteropServices;
    using System.Security.Principal;
    using System.Text;
    using Microsoft.Win32;

    // One bounded ETW flight recorder shared by installations on this boot.
    // A new recorder cannot authorize an old session: its start marker is missing.
    public static partial class ApprovedTrace {
        const string Logger = "DatFrag-Approved-v1";
        const uint Buffering = 0x400, SharedBuffers = 0x10000000;
        static readonly Guid Provider = new Guid("70eb4f03-c1de-4f73-a051-33d13d5413bd");
        static readonly Guid Session = new Guid("cd0b9aa5-27eb-4ff1-8eef-d9a684abec67");
        const string ExtensionKey = @"\REGISTRY\MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved";
        static readonly StringComparer Equal = StringComparer.OrdinalIgnoreCase;

        [StructLayout(LayoutKind.Sequential)]
        struct Properties {
            public uint Size, ProviderId;
            public ulong Context, Time;
            public Guid Guid;
            public uint Clock, Flags, BufferKB, MinBuffers, MaxBuffers, MaxFileMB, Mode,
                FlushTimer, EnableFlags, Age, Number, Free, EventsLost, Written, FileLost, RealLost;
            public IntPtr Thread;
            public uint FileOffset, NameOffset;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Filter { public ulong Address; public uint Size, Type; }
        [DllImport("advapi32", CharSet=CharSet.Unicode)] static extern uint StartTraceW(out ulong handle,string name,IntPtr props);
        [DllImport("advapi32", CharSet=CharSet.Unicode)] static extern uint ControlTraceW(ulong handle,string name,IntPtr props,uint control);
        [DllImport("advapi32")] static extern uint EnableTraceEx(ref Guid provider,IntPtr source,ulong session,uint enable,byte level,ulong any,ulong all,uint property,ref Filter filter);

        static void Check(uint rc) { if(rc!=0) throw new Win32Exception((int)rc); }
        static IntPtr Allocate(string file) {
            int header=Marshal.SizeOf(typeof(Properties)), size=header+4096;
            var p=new Properties { Size=(uint)size, Guid=Session, Clock=1, Flags=0x20000,
                BufferKB=64, MinBuffers=64, MaxBuffers=64, Mode=Buffering|SharedBuffers,
                NameOffset=(uint)header, FileOffset=file==null?0:(uint)(header+256) };
            IntPtr memory=Marshal.AllocHGlobal(size);
            Marshal.Copy(new byte[size],0,memory,size);
            Marshal.StructureToPtr(p,memory,false);
            if(file!=null) {
                byte[] path=Encoding.Unicode.GetBytes(file+"\0");
                if(path.Length>size-header-256){Marshal.FreeHGlobal(memory);throw new IOException("Caminho ETW longo demais.");}
                Marshal.Copy(path,0,IntPtr.Add(memory,header+256),path.Length);
            }
            return memory;
        }
        public static void Start() { StartLogger(null); }
        static void StartLogger(string archive, bool bootRecorder=false) {
            IntPtr p=Allocate(archive);
            try {
                string logger=Logger;
                if(archive!=null){
                    logger=bootRecorder?BootLogger:DiskLogger;
                    var props=(Properties)Marshal.PtrToStructure(p,typeof(Properties));
                    props.Guid=bootRecorder?BootSession:DiskSession; props.Mode=1|SharedBuffers; props.MaxFileMB=64;
                    props.FlushTimer=2;
                    Marshal.StructureToPtr(props,p,false);
                }
                ulong handle; uint rc=StartTraceW(out handle,logger,p);
                if(rc==183 && !bootRecorder)return;
                Check(rc);
                IntPtr options=Marshal.AllocHGlobal(4);
                try {
                    // Request physical key names. Unknown or missing names fail closed.
                    Marshal.WriteInt32(options,1);
                    var f=new Filter { Address=(ulong)options.ToInt64(), Size=4 };
                    Guid provider=Provider;
                    Check(EnableTraceEx(ref provider,IntPtr.Zero,handle,1,5,archive==null?0x4300UL:0x4000000000004300UL,0,0,ref f));
                } catch { ControlTraceW(handle,null,p,1); throw; }
                finally { Marshal.FreeHGlobal(options); }
            } finally { Marshal.FreeHGlobal(p); }
        }
        static string MarkerPath() {
            using(var identity=WindowsIdentity.GetCurrent())
                return @"\REGISTRY\USER\"+identity.User.Value+@"\Software\Estrato\Sondas";
        }
        static void Mark(string name) {
            using(var k=Registry.CurrentUser.CreateSubKey(@"Software\Estrato\Sondas")) {
                k.SetValue(name,1,RegistryValueKind.DWord);
                k.DeleteValue(name);
            }
        }
        public static string Begin() {
            Start();
            return Checkpoint();
        }
        public static string Begin(bool durable) {
            Start();
            if(durable){
                try{return BeginDurable();}
                catch(Exception ex){Trace.TraceWarning("Approved entre boots: "+ex.Message);}
            }
            return Checkpoint();
        }
        internal static string Checkpoint() {
            string marker="Approved-"+Guid.NewGuid().ToString("N");
            Mark(marker);
            return marker;
        }
        static void Snapshot(string file) {
            IntPtr p=Allocate(file);
            try {
                Check(ControlTraceW(0,Logger,p,3));
                var stats=(Properties)Marshal.PtrToStructure(p,typeof(Properties));
                if(stats.EventsLost!=0 || stats.FileLost!=0 || stats.RealLost!=0 ||
                    stats.Guid!=Session || (stats.Mode&(Buffering|SharedBuffers))!=(Buffering|SharedBuffers))
                    throw new IOException("O rastreamento de Approved perdeu cobertura.");
            } finally { Marshal.FreeHGlobal(p); }
        }
        static string Physical(string path) {
            if(!Native.IsApprovedExtensionList(path)) throw new ArgumentException("Vista fora de Approved.");
            return path.StartsWith("HKLM32",StringComparison.OrdinalIgnoreCase) ||
                path.StartsWith(@"HKLM64\Software\Wow6432Node\",StringComparison.OrdinalIgnoreCase)
                ? ExtensionKey.Replace(@"\SOFTWARE\",@"\SOFTWARE\WOW6432Node\") : ExtensionKey;
        }
        [DllImport("kernel32")] internal static extern uint GetCurrentThreadId();
        public static Dictionary<string,string> Review(string marker,string[] paths,string[] names,string dir) {
            Dictionary<string,string> previous;
            marker=Bridge(marker,paths,names,out previous);
            var current=Review(marker,paths,names,dir,null);
            foreach(var item in previous)current[item.Key]=item.Value;
            return current;
        }
        internal static Dictionary<string,string> Review(string marker,string[] paths,string[] names,string dir,string beforeDelete) {
            Guid id;
            if(marker==null || !marker.StartsWith("Approved-",StringComparison.Ordinal) ||
                !Guid.TryParseExact(marker.Substring(9),"N",out id) || paths.Length!=names.Length)
                throw new IOException("O histórico não contém o início do rastreamento de Approved.");
            string file=Path.Combine(dir,Guid.NewGuid().ToString("N")+".etl");
            string end="Approved-"+Guid.NewGuid().ToString("N");
            string probe=MarkerPath();
            var physical=new string[paths.Length];
            for(int i=0;i<paths.Length;i++) physical[i]=Physical(paths[i]);
            Mark(end);
            try {
                Snapshot(file);
                return ReadWrites(file,marker,paths,names,physical,probe,end,beforeDelete);
            } finally { if(File.Exists(file))File.Delete(file); }
        }
        static Dictionary<string,string> ReadWrites(string file,string marker,string[] paths,string[] names,string[] physical,string probe,string end,string beforeDelete,
            HashSet<string> namedWrites=null){
            var blocked=new Dictionary<string,string>(Equal);
            bool started=false,finished=false,staging=false,ownDeleteSeen=false;
            uint thread=GetCurrentThreadId();
            int pid;
            using(var proc=Process.GetCurrentProcess())pid=proc.Id;
            var query=new EventLogQuery(file,PathType.FilePath,"*");
            using(var reader=new EventLogReader(query)) {
                EventRecord evt;
                while((evt=reader.ReadEvent())!=null) using(evt) {
                    if(evt.ProviderId!=Provider)continue;
                    if(end==null && started && evt.Id==36)finished=true;
                    if(namedWrites!=null && started && (evt.Id==39 || evt.Id==20)){
                        // Hive restore/unload may bypass individual value operations.
                        var fields=evt.Properties;
                        if(evt.Id==39 || fields.Count<2 ||
                            Equal.Equals((string)fields[1].Value,@"\REGISTRY\MACHINE\SOFTWARE"))throw Gap();
                    }
                    if(evt.Id!=3 && evt.Id!=5 && evt.Id!=6)
                        continue;
                    var data=evt.Properties;
                    if(Convert.ToUInt32(data[1].Value)!=0)continue;
                    string key=(string)data[evt.Id==5?4:2].Value;
                    string name=evt.Id==3?null:(string)data[evt.Id==5?5:3].Value;
                    if(evt.Id==5 && Equal.Equals(key,probe)) {
                        if(name==marker)started=true;
                        if(started && beforeDelete!=null && name==beforeDelete && evt.ThreadId==thread && evt.ProcessId==pid)staging=true;
                        if(end!=null && name==end && started)finished=true;
                    }
                    if(!started)continue;
                    bool unknownKey=key==null || !key.StartsWith(@"\REGISTRY\",StringComparison.OrdinalIgnoreCase);
                    if(namedWrites!=null){
                        if(unknownKey || (evt.Id!=3 && name==null))throw Gap();
                        if(evt.Id!=3)namedWrites.Add(key);
                    }
                    for(int i=0;i<paths.Length;i++) {
                        bool relevant=evt.Id==3 ? unknownKey || Equal.Equals(key,physical[i]) ||
                            physical[i].StartsWith(key+"\\",StringComparison.OrdinalIgnoreCase) :
                            Equal.Equals(name,names[i]) && (Equal.Equals(key,physical[i]) || unknownKey);
                        if(relevant && evt.Id==6 && staging && !ownDeleteSeen && evt.ThreadId==thread &&
                            evt.ProcessId==pid && Equal.Equals(key,physical[i])){ownDeleteSeen=true;continue;}
                        string item=paths[i]+"|"+names[i];
                        if(relevant && !blocked.ContainsKey(item)) {
                            string operation=evt.Id==5?"Gravação":"Exclusão";
                            blocked[item]=operation+" posterior à captura em Approved (PID "+evt.ProcessId+
                                ", "+evt.TimeCreated.Value.ToUniversalTime().ToString("u")+").";
                        }
                    }
                }
            }
            if(!started || !finished || (beforeDelete!=null && !staging)) throw new IOException("Falta cobertura contínua entre a captura e a revisão de Approved.");
            return blocked;
        }
    }
}
