using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace Estrato.Reversao {
    public sealed class Item {
        public string Kind, Path, Name, Data, Hash, Fingerprint, Identity, Security;
        public long Size, Created, Written, Changed;
        public int Type, Attributes;
    }

    // Transactions abort when a later check, write or commit fails. No path-based
    // fallback after an error; continuing without conflict detection could lose data.
    public static partial class Native {
        [StructLayout(LayoutKind.Sequential)] struct NativeTime {
            public uint low, high;
            public long Long { get { return ((long)high << 32) | low; } }
        }
        [StructLayout(LayoutKind.Sequential)] struct ByHandle {
            public uint attrs;
            public NativeTime creation, access, write;
            public uint volume, sizeHigh, sizeLow, links, idHigh, idLow;
        }
        [StructLayout(LayoutKind.Sequential)] struct IoStatus { public IntPtr status, info; }
        [StructLayout(LayoutKind.Sequential)] struct BasicInfo { public long created, accessed, written, changed; public uint attrs; }

        const uint ShareRead = 1, OpenExisting = 3, CreateNew = 1;
        const uint GenericRead = 0x80000000, GenericWrite = 0x40000000, Delete = 0x10000;
        const uint OpenReparse = 0x00200000, BackupSemantics = 0x02000000;
        const int ErrorFileNotFound = 2, ErrorPathNotFound = 3;
        const int LimitFile = 64*1024*1024, LimitValue = 2*1024*1024;

        [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr sa, uint creation, uint flags, IntPtr template);
        [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFileTransactedW(string path, uint access, uint share, IntPtr sa, uint creation, uint flags, IntPtr template, SafeFileHandle transaction, IntPtr miniversion, IntPtr extended);
        [DllImport("kernel32",SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle handle,out ByHandle info);
        [DllImport("kernel32",SetLastError=true)] static extern bool GetFileInformationByHandleEx(SafeFileHandle handle,int cls,IntPtr info,uint size);
        [DllImport("kernel32",EntryPoint="GetFileInformationByHandleEx",SetLastError=true)] static extern bool GetUintInfo(SafeFileHandle handle,int cls,out uint info,uint size);
        [DllImport("kernel32",EntryPoint="GetFileInformationByHandleEx",SetLastError=true)] static extern bool GetBasicInfo(SafeFileHandle handle,int cls,out BasicInfo info,uint size);
        [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle,StringBuilder path,uint length,uint flags);
        [DllImport("kernel32",SetLastError=true)] static extern bool SetFileTime(SafeFileHandle h,ref long create,IntPtr access,ref long write);
        [DllImport("kernel32",SetLastError=true)] static extern bool SetFileInformationByHandle(SafeFileHandle h,int cls,ref int info,uint size);
        [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool SetFileAttributesTransactedW(string path,uint attrs,SafeFileHandle tx);
        [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool CreateDirectoryTransactedW(string template,string target,IntPtr attrs,SafeFileHandle tx);
        [DllImport("ntdll")] static extern int NtQueryInformationFile(SafeFileHandle h,out IoStatus io,out uint size,uint length,int cls);
        [DllImport("advapi32",SetLastError=true)] static extern bool GetKernelObjectSecurity(SafeFileHandle h,int info,byte[] data,int length,out int needed);
        [DllImport("ktmw32",CharSet=CharSet.Unicode,SetLastError=true)] static extern SafeFileHandle CreateTransaction(IntPtr sa,IntPtr id,uint options,uint isol,uint flags,uint timeout,string description);
        [DllImport("ktmw32",SetLastError=true)] static extern bool CommitTransaction(SafeFileHandle h);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegOpenKeyTransactedW(IntPtr baseKey,string name,uint opts,int access,out SafeRegistryHandle h,SafeFileHandle tx,IntPtr ext);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegCreateKeyTransactedW(IntPtr parent,string child,int reserved,string cls,int options,int access,IntPtr security,out SafeRegistryHandle key,out int disposition,SafeFileHandle tx,IntPtr ext);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegQueryInfoKeyW(SafeRegistryHandle key,StringBuilder cls,ref uint clsSize,IntPtr reserved,IntPtr subkeys,IntPtr maxSubkey,IntPtr maxClass,IntPtr values,IntPtr maxValueName,IntPtr maxValueData,IntPtr securitySize,IntPtr written);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegQueryValueExW(SafeRegistryHandle key,string name,IntPtr reserved,out int type,byte[] data,ref uint size);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegSetValueExW(SafeRegistryHandle key,string name,uint reserved,int type,byte[] data,int size);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegDeleteValueW(SafeRegistryHandle key,string name);
        [DllImport("advapi32",CharSet=CharSet.Unicode)] static extern int RegDeleteKeyTransactedW(IntPtr baseKey,string sub,int view,int reserved,SafeFileHandle tx,IntPtr ext);
        [DllImport("ntdll")] static extern int NtQueryKey(SafeRegistryHandle key,int cls,IntPtr info,int len,out int result);
        static void Check(bool ok){if(!ok)throw new Win32Exception(Marshal.GetLastWin32Error());}
        static void RegistryCheck(int e){if(e!=0)throw new Win32Exception(e);}
        static string Sha(byte[] data){using(var sha=SHA256.Create())return BitConverter.ToString(sha.ComputeHash(data)).Replace("-","");}
        public static string Digest(string text){return Sha(Encoding.UTF8.GetBytes(text));}
        static string Fingerprint(params object[] values){return Digest(String.Join("\0",values.Select(v=>Convert.ToString(v,System.Globalization.CultureInfo.InvariantCulture))));}
        static bool Matches(Item file,string expected){
            if(file.Fingerprint==expected)return true;
            // First recorded sessions predate the NTFS change-time guard.
            return file.Kind=="File" && expected==Fingerprint(file.Kind,file.Identity,file.Created,file.Written,file.Security,file.Attributes,file.Size,file.Hash);
        }
        static SafeFileHandle Transaction(){var t=CreateTransaction(IntPtr.Zero,IntPtr.Zero,0,0,0,120000,"DatFrag - reversão de um item");if(t.IsInvalid){int e=Marshal.GetLastWin32Error();t.Dispose();throw new Win32Exception(e);}return t;}
        static string CleanPath(string path){
            if(path==null || !System.Text.RegularExpressions.Regex.IsMatch(path,@"^[A-Za-z]:\\") || path.IndexOf(':',2)>=0)throw new IOException("Apenas caminhos locais de unidade.");
            string full=Path.GetFullPath(path);
            if(!String.Equals(full.TrimEnd('\\'),path.TrimEnd('\\'),StringComparison.OrdinalIgnoreCase) || path.Substring(3).Split('\\').Any(s=>s.EndsWith(".")||s.EndsWith(" ")))throw new IOException("Caminho não canônico.");
            if(new DriveInfo(Path.GetPathRoot(full)).DriveFormat!="NTFS")throw new IOException("A reversão exige volume NTFS.");
            return full;
        }
        static string Final(SafeFileHandle h){var b=new StringBuilder(32768);uint n=GetFinalPathNameByHandleW(h,b,(uint)b.Capacity,0);if(n==0 || n>=b.Capacity)throw new IOException("Nome físico indisponível.");string s=b.ToString();return s.StartsWith(@"\\?\",StringComparison.Ordinal)?s.Substring(4):s;}
        static void CheckPath(SafeFileHandle h,string path){if(!String.Equals(Final(h).TrimEnd('\\'),path.TrimEnd('\\'),StringComparison.OrdinalIgnoreCase))throw new IOException("O caminho físico foi redirecionado.");}
        static void CheckCase(SafeFileHandle h){uint flags;Check(GetUintInfo(h,23,out flags,4));if((flags&1)!=0)throw new IOException("Diretório diferencia maiúsculas e minúsculas.");}
        static string FileSecurity(SafeFileHandle h){
            int size;
            GetKernelObjectSecurity(h,7,null,0,out size);
            if(size<1||size>1024*1024)throw new IOException("Descritor de segurança indisponível.");
            byte[] data=new byte[size];Check(GetKernelObjectSecurity(h,7,data,data.Length,out size));
            return new RawSecurityDescriptor(data,0).GetSddlForm(AccessControlSections.Owner|AccessControlSections.Group|AccessControlSections.Access);
        }
        static void Extra(SafeFileHandle h,bool dir){
            IoStatus io;uint ea;
            if(NtQueryInformationFile(h,out io,out ea,4,7)!=0 || ea!=0)throw new IOException("Atributos estendidos presentes ou ilegíveis.");
            // FileStreamInfo includes alternate named streams, even when empty.
            IntPtr p=Marshal.AllocHGlobal(65536);
            try{
                if(!GetFileInformationByHandleEx(h,7,p,65536)){
                    int e=Marshal.GetLastWin32Error();
                    if(dir && e==38)return;
                    throw new Win32Exception(e);
                }
                for(int pos=0;;){
                    int next=Marshal.ReadInt32(p,pos),size=Marshal.ReadInt32(p,pos+4);
                    if(size<0 || size%2!=0 || pos+24+size>65536)throw new IOException("Metadados de fluxo inválidos.");
                    string name=Marshal.PtrToStringUni(IntPtr.Add(p,pos+24),size/2);
                    if(!String.Equals(name,"::$DATA",StringComparison.OrdinalIgnoreCase))throw new IOException("Fluxo NTFS adicional.");
                    if(next==0)break;
                    if(next<24 || pos+next>65536-24)throw new IOException("Fluxos NTFS não enumeráveis.");
                    pos+=next;
                }
            }finally{Marshal.FreeHGlobal(p);}
        }
        // Hold the directory chain without delete sharing. Changes through a junction or
        // an alias fail the final handle-name check. Do not traverse reparse points.
        sealed class Parents:IDisposable{
            readonly List<SafeFileHandle> handles=new List<SafeFileHandle>();
            public Parents(string file){
                try{
                    var d=Path.GetDirectoryName(file);var stack=new Stack<string>();
                    while(!String.IsNullOrEmpty(d)){stack.Push(d);string u=Path.GetDirectoryName(d);if(d==u)break;d=u;}
                    while(stack.Count>0){string path=stack.Pop();var h=CreateFileW(path,0x80,3,IntPtr.Zero,OpenExisting,OpenReparse|BackupSemantics,IntPtr.Zero);
                        if(h.IsInvalid){int e=Marshal.GetLastWin32Error();h.Dispose();throw new Win32Exception(e);}
                        handles.Add(h);ByHandle i;Check(GetFileInformationByHandle(h,out i));
                        if((i.attrs&0x410)!=0x10)throw new IOException("Ancestral redirecionado.");CheckPath(h,path);CheckCase(h);
                    }
                }catch{Dispose();throw;}
            }
            public void Dispose(){foreach(var h in handles)h.Dispose();}
        }
        static Item FileItem(SafeFileHandle h,string path,bool keep,string frozenNtName=null,uint? originalVolume=null,bool automatic=false,long maxSize=Int64.MaxValue){
            if(frozenNtName==null)CheckPath(h,path);else CheckFrozenName(h,frozenNtName);
            ByHandle s;Check(GetFileInformationByHandle(h,out s));bool dir=(s.attrs&16)!=0;
            var supported = FileAttributes.Normal | FileAttributes.Archive | FileAttributes.Directory;
            if(!dir) supported |= FileAttributes.NotContentIndexed;
            var unsupported = (FileAttributes)s.attrs & ~supported;
            if(unsupported!=0)throw new IOException(String.Format("Atributos de arquivo não cobertos: {0} (0x{1:X8}).",unsupported,(uint)unsupported));
            if(!dir && s.links!=1)throw new IOException("Arquivo com hard links.");
            if(dir)CheckCase(h);
            Extra(h,dir);
            long length=((long)s.sizeHigh<<32)|s.sizeLow;
            if(length>maxSize)throw new IOException("Arquivo excede o limite desta leitura.");
            if(!dir && keep && length>LimitFile)throw new IOException("A pré-imagem do arquivo excede 64 MiB.");
            if(!dir && !keep && length>8L*1024*1024*1024)throw new IOException("Arquivo excede o limite de 8 GiB da verificação por hash.");
            string acl=FileSecurity(h);
            BasicInfo basic;Check(GetBasicInfo(h,0,out basic,(uint)Marshal.SizeOf(typeof(BasicInfo))));
            var item=new Item{Path=path,Name="",Kind=dir?"Directory":"File",Identity=(originalVolume??s.volume)+":"+s.idHigh+":"+s.idLow,
              Security=acl,Attributes=(int)s.attrs,Created=s.creation.Long,Written=s.write.Long,Changed=basic.changed,Size=dir?0:length};
            if(!dir){
                var stream=new FileStream(new SafeFileHandle(h.DangerousGetHandle(),false),FileAccess.Read);
                using(stream){stream.Position=0;if(automatic)CheckAutomaticFileHeader(stream);using(var sha=SHA256.Create()){
                    if(keep){byte[] data=new byte[checked((int)length)];int offset=0;
                        while(offset<data.Length){int n=stream.Read(data,offset,data.Length-offset);if(n==0)throw new EndOfStreamException();offset+=n;}
                        item.Hash=Sha(data);item.Data=Convert.ToBase64String(data);
                    }else{item.Hash=BitConverter.ToString(sha.ComputeHash(stream)).Replace("-","");}
                }}
            }
            item.Fingerprint=dir?Fingerprint(item.Kind,item.Identity,item.Created,item.Security,item.Attributes):
                Fingerprint(item.Kind,item.Identity,item.Created,item.Written,item.Changed,item.Security,item.Attributes,item.Size,item.Hash);
            return item;
        }
        public static Item ReadFile(string path,bool keep){return ReadLocalFile(path,keep,false);}
        static Item ReadLocalFile(string path,bool keep,bool automatic,long maxSize=Int64.MaxValue){
            path=CleanPath(path);
            Parents parents;
            try{parents=new Parents(path);}
            catch(Win32Exception e){if(e.NativeErrorCode==ErrorFileNotFound||e.NativeErrorCode==ErrorPathNotFound)return null;throw;}
            using(parents)
            using(var h=CreateFileW(path,GenericRead,ShareRead,IntPtr.Zero,OpenExisting,OpenReparse|BackupSemantics,IntPtr.Zero)){
                if(h.IsInvalid){int e=Marshal.GetLastWin32Error();if(e==ErrorFileNotFound||e==ErrorPathNotFound)return null;throw new Win32Exception(e);}
                return FileItem(h,path,keep,null,null,automatic,maxSize);
            }
        }
        // False means an object created by this session was already absent.
        public static bool UndoFile(string path,string expected,Item before,bool directory){
            path=CleanPath(path);
            if(before==null){
                if(String.IsNullOrEmpty(expected))throw new IOException("O estado anterior não foi capturado.");
                return RemoveCreated(path,expected,directory);
            }
            using(var parents=new Parents(path))
            using(var tx=Transaction()){
                bool create=String.IsNullOrEmpty(expected);
                if(create && directory)Check(CreateDirectoryTransactedW(null,path,IntPtr.Zero,tx));
                uint access=GenericRead|GenericWrite;
                using(var h=CreateFileTransactedW(path,access,0,IntPtr.Zero,create&&!directory?CreateNew:OpenExisting,BackupSemantics|OpenReparse,IntPtr.Zero,tx,IntPtr.Zero,IntPtr.Zero)){
                    if(h.IsInvalid)throw new Win32Exception(Marshal.GetLastWin32Error());
                    CheckPath(h,path);
                    if(!create){var now=FileItem(h,path,false);
                        if(!Matches(now,expected) || directory!=(now.Kind=="Directory"))throw new IOException("O estado atual diverge do estado pós-instalação.");
                    }
                    if(FileSecurity(h)!=before.Security)throw new IOException("As permissões anteriores não podem ser preservadas.");
                    if(!directory){
                        if(before.Kind!="File"||before.Data==null)throw new IOException("Pré-imagem do arquivo indisponível.");
                        byte[] data=Convert.FromBase64String(before.Data);
                        if(Sha(data)!=before.Hash || data.LongLength!=before.Size)throw new IOException("A cópia anterior não confere com o hash.");
                        using(var writer=new FileStream(new SafeFileHandle(h.DangerousGetHandle(),false),FileAccess.Write)){
                            writer.Position=0;writer.Write(data,0,data.Length);writer.SetLength(data.Length);writer.Flush(true);
                        }
                    }
                    long c=before.Created,w=before.Written;
                    Check(SetFileTime(h,ref c,IntPtr.Zero,ref w));
                }
                if(!directory)Check(SetFileAttributesTransactedW(path,(uint)before.Attributes,tx));
                Check(CommitTransaction(tx));
                return true;
            }
        }
        // Removing a created object is one atomic disposition on the very handle
        // that supplied its identity and SHA-256. This also works on NTFS layers
        // that decline TxF. No path-based delete, overwriting or recursion occurs.
        static bool RemoveCreated(string path,string expected,bool directory){
            Parents parents;
            try{parents=new Parents(path);}
            catch(Win32Exception e){if(e.NativeErrorCode==ErrorFileNotFound||e.NativeErrorCode==ErrorPathNotFound)return false;throw;}
            using(parents)
            using(var h=CreateFileW(path,GenericRead|Delete,0,IntPtr.Zero,OpenExisting,BackupSemantics|OpenReparse,IntPtr.Zero)){
                if(h.IsInvalid){
                    int error=Marshal.GetLastWin32Error();
                    if(error==ErrorFileNotFound||error==ErrorPathNotFound)return false;
                    throw new Win32Exception(error);
                }
                Item live=FileItem(h,path,false);
                if(!Matches(live,expected) || (live.Kind=="Directory")!=directory)
                    throw new IOException("O objeto atual difere do estado pós-instalação.");
                // FILE_DISPOSITION_INFO: NTFS enforces directory emptiness and
                // rejects the operation when an unselected child still exists.
                int remove=1;
                Check(SetFileInformationByHandle(h,4,ref remove,4));
                return true;
            }
        }
        static string[] RegParts(string path){
            int i=path.IndexOf('\\');if(i<0)throw new ArgumentException("Caminho de Registro inválido.");
            string root=path.Substring(0,i).ToUpperInvariant(),sub=path.Substring(i+1);
            if(!(root=="HKLM64"||root=="HKLM32"||root=="HKCU64"||root=="HKCU32")||sub.Length==0||sub.IndexOf('|')>=0||sub.Split('\\').Any(s=>s.Length==0 || s=="." || s==".."))throw new ArgumentException("Informe hive, vista e subchave.");
            return new[]{root,sub};
        }
        static RegistryKey Root(string hive){return RegistryKey.OpenBaseKey(hive.StartsWith("HKCU")?RegistryHive.CurrentUser:RegistryHive.LocalMachine,hive.EndsWith("64")?RegistryView.Registry64:RegistryView.Registry32);}
        static void RegPhysical(SafeRegistryHandle h,string root,string sub){
            const int capacity=131072;IntPtr buf=Marshal.AllocHGlobal(capacity);
            try{int size;int status=NtQueryKey(h,3,buf,capacity,out size);if(status!=0||size<4||size>capacity)throw new IOException("Identidade física do Registro indisponível.");
                string name=Marshal.PtrToStringUni(IntPtr.Add(buf,4),Marshal.ReadInt32(buf)/2);
                string sid=null;
                if(root.StartsWith("HKCU")){using(var who=WindowsIdentity.GetCurrent()){sid=who.User.Value;}}
                string prefix=root.StartsWith("HKLM")?@"\REGISTRY\MACHINE\":@"\REGISTRY\USER\"+sid+@"\";
                string expected=prefix+sub;
                bool wow=root=="HKLM32" && sub.StartsWith(@"SOFTWARE\",StringComparison.OrdinalIgnoreCase)
                    && String.Equals(name,prefix+@"SOFTWARE\WOW6432Node\"+sub.Substring(9),StringComparison.OrdinalIgnoreCase);
                if(root=="HKLM32" && String.Equals(sub,"SOFTWARE",StringComparison.OrdinalIgnoreCase))wow=String.Equals(name,prefix+@"SOFTWARE\WOW6432Node",StringComparison.OrdinalIgnoreCase);
                if(Environment.Is64BitOperatingSystem && root=="HKLM32" && String.Equals(sub,ApprovedExtensions,StringComparison.OrdinalIgnoreCase) && !wow)
                    throw new IOException("A lista de extensões de 32 bits não tem uma identidade física separada.");
                bool systemAlias=sid=="S-1-5-18" &&
                    String.Equals(name,@"\REGISTRY\USER\.DEFAULT\"+sub,StringComparison.OrdinalIgnoreCase);
                if(!wow && !systemAlias && !String.Equals(name,expected,StringComparison.OrdinalIgnoreCase))throw new IOException("Chave de Registro redirecionada.");
            }finally{Marshal.FreeHGlobal(buf);}
        }
        static Item RegItem(SafeRegistryHandle h,string path,string name,bool keep){
            int type;uint n=0;int code=RegQueryValueExW(h,name,IntPtr.Zero,out type,null,ref n);
            if(code==2)return null;
            RegistryCheck(code);if(n>LimitValue)throw new IOException("Valor excede 2 MiB.");byte[] bytes=new byte[n];RegistryCheck(RegQueryValueExW(h,name,IntPtr.Zero,out type,bytes,ref n));
            if(n!=bytes.Length)Array.Resize(ref bytes,(int)n);
            if(type!=0 && type!=1 && type!=2 && type!=3 && type!=4 && type!=7 && type!=11)throw new IOException("Tipo de valor de Registro não coberto.");
            string hash=Sha(bytes);
            return new Item{Kind="RegistryValue",Path=path,Name=name,Size=n,Type=type,Hash=hash,Fingerprint=Fingerprint("RegistryValue",type,n,hash),Data=keep?Convert.ToBase64String(bytes):null};
        }
        static string KeySecurity(RegistryKey key){return key.GetAccessControl(AccessControlSections.Owner|AccessControlSections.Group|AccessControlSections.Access).GetSecurityDescriptorSddlForm(AccessControlSections.Owner|AccessControlSections.Group|AccessControlSections.Access);}
        public static Item[] ReadKey(string path,bool keep,out string[] children){
            string[] p=RegParts(path);children=new string[0];
            using(var root=Root(p[0]))using(var key=root.OpenSubKey(p[1],false)){
                if(key==null)return null;
                RegPhysical(key.Handle,p[0],p[1]);string acl=KeySecurity(key);
                uint chars=256;var regClass=new StringBuilder((int)chars);
                RegistryCheck(RegQueryInfoKeyW(key.Handle,regClass,ref chars,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero));
                if(chars!=0)throw new IOException("Chave contém metadados de classe não recuperáveis.");
                var result=new List<Item>{new Item{Kind="RegistryKey",Path=path,Name="",Security=acl,Fingerprint=Digest(acl)}};
                string[] names=key.GetValueNames();
                if(names.Length>100000)throw new IOException("Quantidade de valores da chave excede o orçamento.");
                long dataSize=0;
                foreach(string name in names){
                    if(name.IndexOfAny(new[]{'|','\\'})>=0 || name.Equals("(Default)",StringComparison.OrdinalIgnoreCase) || name.Equals("(Padrão)",StringComparison.OrdinalIgnoreCase))throw new IOException("Nome de valor ambíguo para a captura.");
                    var v=RegItem(key.Handle,path,name,keep);if(v==null)throw new IOException("Registro mudou durante a captura.");
                    dataSize+=v.Size;if(keep && dataSize>64L*1024*1024)throw new IOException("Os dados da chave de Registro excedem 64 MiB.");
                    result.Add(v);
                }
                children=key.GetSubKeyNames();return result.ToArray();
            }
        }
        public static bool UndoRegistry(string path,string name,string expected,Item before,bool keyOnly){
            if(IsApprovedExtensionList(path))throw new IOException("Approved exige a conferência do rastreamento da sessão.");
            return UndoRegistryCore(path,name,expected,before,keyOnly,null,null);
        }
        internal static long ApprovedKeyTime(string path){
            if(!IsApprovedExtensionList(path))throw new ArgumentException("Vista inválida.");
            string[] parts=RegParts(path);
            using(var root=Root(parts[0]))using(var key=root.OpenSubKey(parts[1])){
                if(key==null)throw new IOException("A chave Approved está ausente.");
                RegPhysical(key.Handle,parts[0],parts[1]);
                IntPtr time=Marshal.AllocHGlobal(8);
                try{
                    uint length=0;
                    RegistryCheck(RegQueryInfoKeyW(key.Handle,null,ref length,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,
                        IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,time));
                    return Marshal.ReadInt64(time);
                }finally{Marshal.FreeHGlobal(time);}
            }
        }
        public static bool UndoApproved(string path,string name,string expected,string marker,string dir){
            if(!IsApprovedExtensionList(path) || String.IsNullOrEmpty(expected))throw new IOException("Valor de Approved sem pós-imagem.");
            return UndoRegistryCore(path,name,expected,null,false,marker,dir);
        }
        static bool UndoRegistryCore(string path,string name,string expected,Item before,bool keyOnly,string marker,string dir){
            string[] p=RegParts(path);
            string beforeDelete=null;
            if(IsApprovedExtensionList(path)){
                Dictionary<string,string> prior;
                marker=ApprovedTrace.Bridge(marker,new[]{path},new[]{name},out prior);
                string reason;
                if(prior.TryGetValue(path+"|"+name,out reason))throw new IOException(reason);
                beforeDelete=ApprovedTrace.Checkpoint();
            }
            using(var tx=Transaction())using(var root=Root(p[0])){
                SafeRegistryHandle h;int view=p[0].EndsWith("64")?0x100:0x200;
                if(keyOnly && before!=null && String.IsNullOrEmpty(expected)){
                    int split=p[1].LastIndexOf('\\');
                    if(split<1)throw new IOException("Restauração de hive não permitida.");
                    string parent=p[1].Substring(0,split),leaf=p[1].Substring(split+1);
                    SafeRegistryHandle ph;RegistryCheck(RegOpenKeyTransactedW(root.Handle.DangerousGetHandle(),parent,0,0x20019|4|view,out ph,tx,IntPtr.Zero));
                    using(ph){
                        RegPhysical(ph,p[0],parent);int disposition;
                        RegistryCheck(RegCreateKeyTransactedW(ph.DangerousGetHandle(),leaf,0,null,0,0x20019|view,IntPtr.Zero,out h,out disposition,tx,IntPtr.Zero));
                        using(h){
                            if(disposition!=1)throw new IOException("O nome da chave já está ocupado.");
                            RegPhysical(h,p[0],p[1]);
                            using(var wrapper=RegistryKey.FromHandle(new SafeRegistryHandle(h.DangerousGetHandle(),false),p[0].EndsWith("64")?RegistryView.Registry64:RegistryView.Registry32)){
                                if(KeySecurity(wrapper)!=before.Security)throw new IOException("As permissões anteriores da chave não podem ser preservadas.");
                            }
                        }
                    }
                    Check(CommitTransaction(tx));return true;
                }
                int rc=RegOpenKeyTransactedW(root.Handle.DangerousGetHandle(),p[1],0,0x20019|2|view,out h,tx,IntPtr.Zero);
                if(rc!=0){
                    if(h!=null)h.Dispose();
                    if(before==null && !String.IsNullOrEmpty(expected) && (rc==ErrorFileNotFound||rc==ErrorPathNotFound))return false;
                    RegistryCheck(rc);
                }
                using(h){RegPhysical(h,p[0],p[1]);
                    if(keyOnly){
                        if(before!=null)throw new IOException("A recriação de chaves excluídas exige metadados adicionais.");
                        using(var wrapper=RegistryKey.FromHandle(new SafeRegistryHandle(h.DangerousGetHandle(),false),p[0].EndsWith("64")?RegistryView.Registry64:RegistryView.Registry32)){
                            if(Digest(KeySecurity(wrapper))!=expected || wrapper.SubKeyCount!=0 || wrapper.ValueCount!=0)throw new IOException("Esta chave contém dados ou suas permissões mudaram.");
                        }
                    }else{
                        Item live=RegItem(h,path,name,false);
                        if(live==null && before==null && !String.IsNullOrEmpty(expected))return false;
                        if((live==null?String.Empty:live.Fingerprint)!=(expected??String.Empty))throw new IOException("O valor atual diverge do estado pós-instalação.");
                        if(before==null){RegistryCheck(RegDeleteValueW(h,name));}
                        else{if(before.Data==null)throw new IOException("Pré-imagem de Registro indisponível.");
                            byte[] b=Convert.FromBase64String(before.Data);if(b.LongLength!=before.Size||Sha(b)!=before.Hash)throw new IOException("Pré-imagem de Registro inválida.");
                            RegistryCheck(RegSetValueExW(h,name,0,before.Type,b,b.Length));}
                    }
                }
                if(keyOnly)RegistryCheck(RegDeleteKeyTransactedW(root.Handle.DangerousGetHandle(),p[1],view,0,tx,IntPtr.Zero));
                if(IsApprovedExtensionList(path)){
                    // Check after staging the delete: a competing writer cannot slip
                    // between verification and commit of this transacted value.
                    var conflicts=ApprovedTrace.Review(marker,new[]{path},new[]{name},dir,beforeDelete);
                    string reason;
                    if(conflicts.TryGetValue(path+"|"+name,out reason))throw new IOException(reason);
                }
                Check(CommitTransaction(tx));
                return true;
            }
        }
    }
}
