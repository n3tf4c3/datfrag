namespace Estrato.Reversao {
    using System;
    using System.Collections.Generic;
    using System.Diagnostics.Eventing.Reader;
    using System.Globalization;
    using System.IO;
    using System.Linq;
    using System.Runtime.InteropServices;
    using System.Security.AccessControl;
    using System.Security.Principal;
    using System.Threading;
    using System.Xml;
    using Microsoft.Win32;

    public static partial class ApprovedTrace {
        const string DiskLogger="DatFrag-Approved-Disco-v1";
        static readonly Guid DiskSession=new Guid("0b18956e-2dec-40fd-a04b-fd538a4eecd5");
        const string BootLogger="DatFrag-Approved-Inicializacao-v1";
        static readonly Guid BootSession=new Guid("1a9ff110-87a7-4d6c-82dc-be58616de14a");
        const string BootStart="Approved-BootStart-", BootReady="Approved-BootReady-";
        const string ProbeKey=@"SOFTWARE\DatFrag\ApprovedAudit";
        const string KernelProbe=@"\REGISTRY\MACHINE\"+ProbeKey;
        const string ApprovedSuffix=@"\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved";
        static IOException Gap(){return new IOException("A evidência de Approved entre os boots está incompleta.");}

        static long Boot(){
            var q=new EventLogQuery("System",PathType.LogName,
                "*[System[Provider[@Name='Microsoft-Windows-Kernel-General'] and EventID=12]]");
            q.ReverseDirection=true;
            using(var r=new EventLogReader(q))using(var e=r.ReadEvent()){
                if(e==null || !e.RecordId.HasValue)throw Gap();
                return e.RecordId.Value;
            }
        }
        static long CountRestarts(long captureBoot,long currentBoot){
            string events="(Provider[@Name='Microsoft-Windows-Kernel-General'] and (EventID=12 or EventID=13)) or "+
                "(Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=41) or "+
                "(Provider[@Name='EventLog'] and EventID=6008) or "+
                "(Provider[@Name='Microsoft-Windows-Eventlog'] and EventID=104)";
            var query=new EventLogQuery("System",PathType.LogName,
                "*[System[EventRecordID >= "+captureBoot+" and ("+events+")]]");
            long restarts=0;
            long? latestBoot=null;
            bool shuttingDown=false;
            using(var reader=new EventLogReader(query)){
                EventRecord evt;
                while((evt=reader.ReadEvent())!=null)using(evt){
                    if(evt.Id==13){
                        if(!latestBoot.HasValue || shuttingDown)throw Gap();
                        shuttingDown=true;
                    }else if(evt.Id==12){
                        if(latestBoot.HasValue){
                            if(!shuttingDown)throw Gap();
                            restarts++;
                        }else if(evt.RecordId!=captureBoot)throw Gap();
                        latestBoot=evt.RecordId;
                        shuttingDown=false;
                    }else throw Gap();
                }
            }
            if(latestBoot!=currentBoot || shuttingDown || restarts==0)throw Gap();
            return restarts;
        }
        // LogFiles\WMI is under System32. Create the child atomically with a private ACL.
        public static string ApprovedRecorderDirectory(){
            return ArchiveDirectory(true);
        }
        static string ArchiveDirectory(bool create){
            string root=Path.Combine(Environment.SystemDirectory,@"LogFiles\WMI\DatFrag-Approved");
            if(create && !Directory.Exists(root)){
                var acl=new DirectorySecurity();acl.SetAccessRuleProtection(true,false);
                foreach(string sid in new[]{"S-1-5-18","S-1-5-32-544"})
                    acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,
                        InheritanceFlags.ObjectInherit|InheritanceFlags.ContainerInherit,PropagationFlags.None,AccessControlType.Allow));
                Directory.CreateDirectory(root,acl);
            }
            if((File.GetAttributes(root)&FileAttributes.ReparsePoint)!=0)throw Gap();
            var security=Directory.GetAccessControl(root);
            var trusted=new HashSet<string>{"S-1-5-18","S-1-5-32-544","S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"};
            if(!trusted.Contains(security.GetOwner(typeof(SecurityIdentifier)).Value))throw Gap();
            foreach(FileSystemAccessRule rule in security.GetAccessRules(true,true,typeof(SecurityIdentifier)))
                if(rule.AccessControlType==AccessControlType.Allow && !trusted.Contains(rule.IdentityReference.Value))throw Gap();
            return root;
        }
        static string Archive(long boot,bool create){
            string root=ArchiveDirectory(create);
            string file=Path.Combine(root,"approved-"+boot.ToString(CultureInfo.InvariantCulture)+".etl");
            if(File.Exists(file) && (File.GetAttributes(file)&FileAttributes.ReparsePoint)!=0)throw Gap();
            if(create){
                var old=new DirectoryInfo(root).GetFiles("approved-*.etl").Where(f=>!Equal.Equals(f.FullName,file))
                    .OrderByDescending(f=>f.LastWriteTimeUtc).Skip(3);
                foreach(var f in old){
                    long n;
                    if((f.Attributes&FileAttributes.ReparsePoint)==0 && Int64.TryParse(
                        Path.GetFileNameWithoutExtension(f.Name).Substring(9),out n))f.Delete();
                }
            }
            return file;
        }
        [DllImport("advapi32",SetLastError=true)] static extern bool AuditEnumeratePerUserPolicy(out IntPtr users);
        [DllImport("advapi32")] static extern void AuditFree(IntPtr memory);
        static void CheckUsers(){
            IntPtr list;
            if(!AuditEnumeratePerUserPolicy(out list))throw Gap();
            try{if(list==IntPtr.Zero || Marshal.ReadInt32(list)!=0)throw Gap();}
            finally{if(list!=IntPtr.Zero)AuditFree(list);}
        }
        static long AuditFence(string tag){
            MarkAuditKey(tag);
            string xpath="*[System[EventID=4657] and EventData[Data[@Name='ObjectValueName']='"+tag+"']]";
            for(int i=0;i<30;i++){
                using(var r=new EventLogReader(new EventLogQuery("Security",PathType.LogName,xpath)))
                using(var e=r.ReadEvent()){
                    if(e!=null && Equal.Equals(Field(e,"ObjectName"),KernelProbe))return e.RecordId.Value;
                }
                Thread.Sleep(100);
            }
            throw Gap();
        }
        static void MarkAuditKey(string tag){
            using(var key=Registry.LocalMachine.OpenSubKey(ProbeKey,true)){
                if(key==null)throw Gap();
                key.SetValue(tag,1,RegistryValueKind.DWord);
                key.DeleteValue(tag);
            }
        }
        static string BootArchive(string root,string id){
            Guid parsed;
            if(!Guid.TryParseExact(id,"N",out parsed))throw Gap();
            string path=Path.Combine(root,"boot-"+id+".etl");
            if(File.Exists(path) && (File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0)throw Gap();
            return path;
        }
        internal static int RunBootRecorder(){
            try{
                string root=ArchiveDirectory(false);
                string id=Guid.NewGuid().ToString("N");
                StartLogger(BootArchive(root,id),true);
                MarkAuditKey(BootStart+id);
                AuditFence(BootReady+id);
                foreach(var old in new DirectoryInfo(root).GetFiles("boot-*.etl").OrderByDescending(f=>f.LastWriteTimeUtc).Skip(8)){
                    Guid parsed;
                    if((old.Attributes&FileAttributes.ReparsePoint)==0 &&
                       Guid.TryParseExact(Path.GetFileNameWithoutExtension(old.Name).Substring(5),"N",out parsed))old.Delete();
                }
                return 0;
            }catch(Exception ex){
                System.Diagnostics.Trace.TraceError(ex.Message);
                return 1;
            }
        }
        static string BeginDurable(){
            CheckUsers();
            long boot=Boot();
            StartLogger(Archive(boot,true));
            string marker="Approved-"+Guid.NewGuid().ToString("N");
            long fence=AuditFence(marker);
            long time32=Native.ApprovedKeyTime("HKLM32"+ApprovedSuffix),time64=Native.ApprovedKeyTime("HKLM64"+ApprovedSuffix);
            Mark(marker);
            return String.Join("|","AB2",boot.ToString(CultureInfo.InvariantCulture),fence.ToString(CultureInfo.InvariantCulture),marker,
                time32.ToString(CultureInfo.InvariantCulture),time64.ToString(CultureInfo.InvariantCulture));
        }
        static string Field(EventRecord evt,string name){
            var xml=new XmlDocument();xml.XmlResolver=null;xml.LoadXml(evt.ToXml());
            var node=xml.SelectSingleNode("//*[local-name()='Data' and @Name='"+name+"']");
            return node==null?null:node.InnerText;
        }
        // ETW exposes loss counters and the closing time in TRACE_LOGFILE_HEADER.
        // The collector and installer run on 64-bit Windows with the x64 ABI.
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern ulong OpenTraceW(IntPtr properties);
        [DllImport("advapi32")] static extern uint CloseTrace(ulong handle);
        static void CheckArchive(string file){
            if(IntPtr.Size!=8)throw Gap();
            IntPtr args=Marshal.AllocHGlobal(2048),path=Marshal.StringToHGlobalUni(file);
            try{
                Marshal.Copy(new byte[2048],0,args,2048);Marshal.WriteIntPtr(args,path);
                ulong handle=OpenTraceW(args);
                if(handle==UInt64.MaxValue)throw Gap();
                try{
                    // Offset of EVENT_TRACE_LOGFILEW.LogfileHeader on Win64.
                    IntPtr header=IntPtr.Add(args,120);
                    if(Marshal.ReadInt64(header,16)==0 || Marshal.ReadInt32(header,48)!=0 ||
                       Marshal.ReadInt32(header,276)!=0 || Marshal.ReadInt32(header,36)==0)throw Gap();
                }finally{CloseTrace(handle);}
            }finally{Marshal.FreeHGlobal(path);Marshal.FreeHGlobal(args);}
        }
        sealed class BootAudit {
            internal string Id;
            internal readonly Dictionary<string,string> SinceReady=new Dictionary<string,string>(Equal);
        }
        static void FlushBootRecorder(string file){
            IntPtr properties=Allocate(file);
            try{
                Check(ControlTraceW(0,BootLogger,properties,3));
                var status=(Properties)Marshal.PtrToStructure(properties,typeof(Properties));
                if(status.Guid!=BootSession || (status.Mode&7)!=1 || status.EventsLost!=0 ||
                    status.FileLost!=0 || status.RealLost!=0 || status.FileOffset==0 || status.FileOffset>=status.Size)
                    throw Gap();
                if(!Equal.Equals(Marshal.PtrToStringUni(IntPtr.Add(properties,(int)status.FileOffset)),file))throw Gap();
            }finally{Marshal.FreeHGlobal(properties);}
        }
        static void FinishBoot(BootAudit boot,string end,string[] paths,string[] names,string[] physical,
            Dictionary<string,string> conflicts,HashSet<string> namedWrites){
            if(boot==null || boot.Id==null)return;
            // If the boot trace is unavailable, the Security log still guards this
            // interval at key granularity. A lost marker never authorizes a delete.
            try{
                string file=BootArchive(ArchiveDirectory(false),boot.Id);
                if(end==null)CheckArchive(file);
                else FlushBootRecorder(file);
                var writes=new HashSet<string>(Equal);
                var result=ReadWrites(file,BootStart+boot.Id,paths,names,physical,KernelProbe,end,null,writes);
                namedWrites.UnionWith(writes);
                foreach(var item in result)
                    if(!conflicts.ContainsKey(item.Key))conflicts.Add(item.Key,item.Value);
                return;
            }catch(Exception ex){
                System.Diagnostics.Trace.TraceWarning("Approved no boot: "+ex.Message);
            }
            foreach(var item in boot.SinceReady)
                if(!conflicts.ContainsKey(item.Key))conflicts.Add(item.Key,item.Value);
        }
        static HashSet<string> ReviewAudit(long fence,string tag,long expectedRestarts,string[] paths,string[] names,string[] physical,Dictionary<string,string> conflicts){
            CheckUsers();
            string end="Approved-"+Guid.NewGuid().ToString("N");
            long last=AuditFence(end);
            if(last<=fence)throw Gap();
            bool anchor=false,reachedEnd=false,awaitingStartup=false;
            long restarts=0;
            BootAudit boot=null;
            var namedWrites=new HashSet<string>(Equal);
            string ids="EventID=1100 or EventID=1101 or EventID=1102 or EventID=1104 or EventID=1108 or EventID=4608 or EventID=4612 or EventID=4663 or EventID=4657 or EventID=4670 or EventID=4715 or EventID=4719 or EventID=4817 or EventID=4907 or EventID=4912";
            string xpath="*[System[EventRecordID >= "+fence+" and EventRecordID <= "+last+" and ("+ids+")]]";
            using(var r=new EventLogReader(new EventLogQuery("Security",PathType.LogName,xpath))){
                EventRecord e;
                while((e=r.ReadEvent())!=null)using(e){
                    if(e.RecordId==fence){
                        anchor=e.Id==4657 && Equal.Equals(Field(e,"ObjectName"),KernelProbe) && Field(e,"ObjectValueName")==tag;
                        continue;
                    }
                    if(e.RecordId==last){
                        reachedEnd=e.Id==4657 && Equal.Equals(Field(e,"ObjectName"),KernelProbe) && Field(e,"ObjectValueName")==end;
                        continue;
                    }
                    if(e.Id==1100){
                        if(awaitingStartup || restarts==expectedRestarts)throw Gap();
                        FinishBoot(boot,null,paths,names,physical,conflicts,namedWrites);
                        boot=null;
                        awaitingStartup=true;continue;
                    }
                    if(e.Id==4608){
                        if(!awaitingStartup)throw Gap();
                        awaitingStartup=false;
                        restarts++;
                        boot=new BootAudit();
                        continue;
                    }
                    if(e.Id==4719){
                        string sub=Field(e,"SubcategoryGuid")??"";
                        if(!sub.StartsWith("{0cce921e-",StringComparison.OrdinalIgnoreCase) &&
                           !sub.StartsWith("{0cce922f-",StringComparison.OrdinalIgnoreCase))continue;
                        if(!(Field(e,"AuditPolicyChanges")??"").Contains("%%8448"))continue;
                        throw Gap();
                    }
                    if(e.Id!=4663 && e.Id!=4657 && e.Id!=4670 && e.Id!=4907 && e.Id!=4817 && e.Id!=4715)throw Gap();
                    string key=Field(e,"ObjectName");
                    if(String.IsNullOrEmpty(key))continue;
                    if(boot!=null && e.Id==4657 && Equal.Equals(key,KernelProbe)){
                        string value=Field(e,"ObjectValueName");
                        Guid id;
                        if(value!=null && value.StartsWith(BootReady,StringComparison.Ordinal) &&
                           Guid.TryParseExact(value.Substring(BootReady.Length),"N",out id)){
                            string ready=id.ToString("N");
                            if(boot.Id!=null && boot.Id!=ready)throw Gap();
                            boot.Id=ready;
                        }
                    }
                    for(int i=0;i<paths.Length;i++){
                        if(!Equal.Equals(key,physical[i]) && !physical[i].StartsWith(key+"\\",StringComparison.OrdinalIgnoreCase))continue;
                        if(e.Id!=4663 && e.Id!=4657)throw Gap();
                        // Across reboot every registry handle is new. Keep the FIRST
                        // audited use of a write right, even if later identical sets
                        // on that handle do not produce a second Security event.
                        if(restarts==0 && !awaitingStartup)continue;
                        if(!Equal.Equals(key,physical[i]))continue;
                        bool structural=false;
                        if(e.Id==4663){
                            string mask=Field(e,"AccessMask");
                            if(mask==null || !mask.StartsWith("0x",StringComparison.OrdinalIgnoreCase))throw Gap();
                            uint access=Convert.ToUInt32(mask.Substring(2),16);
                            if((access&0xD0002)==0)continue;
                            structural=(access&0xD0000)!=0;
                        }
                        var blocked=boot!=null && boot.Id!=null && !structural?boot.SinceReady:conflicts;
                        string item=paths[i]+"|"+names[i];
                        if(!blocked.ContainsKey(item))
                            blocked[item]="Acesso de escrita posterior ao reinício na chave Approved (Security "+e.Id+", registro "+e.RecordId+").";
                    }
                }
            }
            if(!anchor || !reachedEnd || awaitingStartup || restarts!=expectedRestarts)throw Gap();
            FinishBoot(boot,end,paths,names,physical,conflicts,namedWrites);
            return namedWrites;
        }
        internal static string Bridge(string token,string[] paths,string[] names,out Dictionary<string,string> conflicts){
            conflicts=new Dictionary<string,string>(Equal);
            if(token==null || !token.StartsWith("AB2|",StringComparison.Ordinal))return token;
            string[] p=token.Split('|');long boot,fence;Guid guid;
            long time32,time64;
            if(paths.Length!=names.Length || p.Length!=6 || !Int64.TryParse(p[4],out time32) || !Int64.TryParse(p[5],out time64) || !Int64.TryParse(p[1],out boot) ||
                !Int64.TryParse(p[2],out fence) || !p[3].StartsWith("Approved-",StringComparison.Ordinal) ||
                !Guid.TryParseExact(p[3].Substring(9),"N",out guid))throw Gap();
            long currentBoot=Boot();
            if(currentBoot==boot)return p[3];
            long restarts=CountRestarts(boot,currentBoot);
            // Start live coverage BEFORE reading durable evidence. The transaction
            // subsequently verifies this same marker after staging its own delete.
            string live=Begin();
            var physical=Array.ConvertAll(paths,Physical);
            string file=Archive(boot,false);
            CheckArchive(file);
            conflicts=ReadWrites(file,p[3],paths,names,physical,MarkerPath(),null,null);
            var namedWrites=ReviewAudit(fence,p[3],restarts,paths,names,physical,conflicts);
            for(int i=0;i<paths.Length;i++){
                string item=paths[i]+"|"+names[i];
                long captured=Equal.Equals(physical[i],ExtensionKey)?time64:time32;
                if(!conflicts.ContainsKey(item) && !namedWrites.Contains(physical[i]) && Native.ApprovedKeyTime(paths[i])!=captured)
                    conflicts[item]="A data de alteração da chave Approved diverge da captura.";
            }
            return live;
        }
    }
}
