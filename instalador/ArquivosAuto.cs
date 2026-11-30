namespace Estrato.Reversao {
    using System;
    using System.IO;
    using System.Collections.Generic;
    using System.ComponentModel;
    using System.Diagnostics;
    using System.Linq;
    using System.Runtime.InteropServices;
    using System.Security.Cryptography;
    using System.Text;
    using System.Text.RegularExpressions;
    using System.Threading;
    using Microsoft.Win32;
    using Microsoft.Win32.SafeHandles;

    public static partial class Native {
        [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool GetVolumeNameForVolumeMountPointW(string root, StringBuilder name, uint count);
        static readonly StringComparer FileNames = StringComparer.OrdinalIgnoreCase;
        static void CheckFrozenName(SafeFileHandle handle, string expected) {
            var result = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(handle, result, (uint)result.Capacity, 2); // VOLUME_NAME_NT
            if (length == 0 || length >= result.Capacity ||
                !FileNames.Equals(result.ToString().TrimEnd('\\'), expected.TrimEnd('\\')))
                throw new IOException("A identidade física do caminho na fotografia diverge.");
        }
        static string MountedVolume(string drive) {
            var value = new StringBuilder(128);
            Check(GetVolumeNameForVolumeMountPointW(drive, value, (uint)value.Capacity));
            return value.ToString();
        }
        static bool Under(string path,string root) {
            return !String.IsNullOrEmpty(root) && path.StartsWith(root.TrimEnd('\\') + "\\",StringComparison.OrdinalIgnoreCase);
        }
        static bool Within(string path,string root) { return FileNames.Equals(path,root) || Under(path,root); }

        static void CheckAutomaticFileHeader(FileStream stream) {
            // A copied hive, key or wallet may have a different name. Classify the
            // header before retaining or hashing its body, including in fallback scans.
            byte[] head=new byte[128];int count=stream.Read(head,0,head.Length);stream.Position=0;
            string text=Encoding.ASCII.GetString(head,0,count);
            bool key=text.StartsWith("-----BEGIN ",StringComparison.Ordinal) && text.IndexOf("PRIVATE KEY-----",StringComparison.Ordinal)>=0;
            bool hive=text.StartsWith("regf",StringComparison.Ordinal);
            bool wallet=count>=8 && BitConverter.ToUInt32(head,0)==0x9aa2d903 &&
                (BitConverter.ToUInt32(head,4)==0xb54bfb67 || BitConverter.ToUInt32(head,4)==0xb54bfb65);
            if(key || hive || wallet)throw new IOException("Conteúdo privado ou banco de Registro fora da cobertura automática.");
        }

        sealed class RedirectedShadowAncestor : IOException {
            public RedirectedShadowAncestor() : base("Um ancestral na fotografia é um redirecionamento.") {}
        }
        sealed class FrozenDrive : IDisposable {
            Process process;
            string drive, original, device, nativeName;
            uint serial;
            public static FrozenDrive Create(string helper, string root) {
                var snapshot = new FrozenDrive();
                try {
                    snapshot.drive = root;
                    snapshot.original = MountedVolume(root);
                    using(var h=CreateFileW(root,0x80,7,IntPtr.Zero,OpenExisting,BackupSemantics|OpenReparse,IntPtr.Zero)) {
                        if(h.IsInvalid)throw new Win32Exception(Marshal.GetLastWin32Error());
                        ByHandle info;Check(GetFileInformationByHandle(h,out info));snapshot.serial=info.volume;
                        CheckPath(h,root);
                    }
                    var start = new ProcessStartInfo(helper, root.Substring(0,2).ToUpperInvariant());
                    start.UseShellExecute=false; start.CreateNoWindow=true;
                    start.RedirectStandardInput=true; start.RedirectStandardOutput=true;
                    snapshot.process=Process.Start(start);
                    var ready=snapshot.process.StandardOutput.ReadLineAsync();
                    if(!ready.Wait(110000))throw new TimeoutException("Tempo limite do VSS.");
                    string reply=ready.Result ?? "";
                    if (Regex.IsMatch(reply,@"^ERROR\|0x[0-9A-F]{8}$"))throw new IOException("VSS "+reply.Substring(6));
                    string[] parts=reply.Split('|');
                    if(parts.Length!=3 || parts[0]!="OK" || !FileNames.Equals(parts[1],snapshot.original) ||
                        !Regex.IsMatch(parts[2],@"^\\\\\?\\GLOBALROOT\\Device\\HarddiskVolumeShadowCopy[0-9]+$",RegexOptions.IgnoreCase))
                        throw new IOException("O provedor VSS não confirmou uma fotografia volátil deste volume.");
                    snapshot.device=parts[2];snapshot.nativeName=parts[2].Substring(@"\\?\GLOBALROOT".Length);
                    return snapshot;
                } catch {snapshot.Dispose();throw;}
            }
            public void AssertActive() {
                if(process==null)throw new IOException("A sessão VSS já foi encerrada.");
                if(process.HasExited)throw new IOException("O requester VSS da unidade encerrou antes da leitura (código "+process.ExitCode+").");
                if(!FileNames.Equals(MountedVolume(drive),original))throw new IOException("Letra de unidade reatribuída.");
            }
            public bool SameVolume(FrozenDrive other) {
                return FileNames.Equals(original,other.original) && serial==other.serial;
            }
            public Item Read(string path,bool keep) {
                AssertActive();
                string[] parts=path.Substring(3).Split('\\');
                string suffix=""; Item result=null;
                for(int index=-1;index<parts.Length;index++) {
                    if(index>=0)suffix+="\\"+parts[index];
                    string physical=device+(index<0?"\\":suffix);
                    bool leaf=index==parts.Length-1;
                    using(var h=CreateFileW(physical,leaf?GenericRead:0x80,7,IntPtr.Zero,OpenExisting,
                                            OpenReparse|BackupSemantics,IntPtr.Zero)) {
                        if(h.IsInvalid) {
                            int err=Marshal.GetLastWin32Error();
                            if(index>=0 && (err==ErrorFileNotFound || err==ErrorPathNotFound))break;
                            throw new Win32Exception(err);
                        }
                        CheckFrozenName(h,nativeName+suffix);
                        if(leaf) {result=FileItem(h,path,keep,nativeName+suffix,serial,true);break;}
                        ByHandle info;Check(GetFileInformationByHandle(h,out info));
                        if((info.attrs&0x400)!=0)throw new RedirectedShadowAncestor();
                        if((info.attrs&0x10)==0)throw new IOException("Um ancestral na fotografia é um arquivo.");
                        CheckCase(h);
                    }
                }
                AssertActive();return result;
            }
            public void Dispose() {
                if(process==null)return;
                // EOF releases only this copy. If VSS is still finishing a COM
                // operation, allow the requester to unwind after our bounded wait.
                try {process.StandardInput.Close();process.WaitForExit(6000);}
                finally {process.Dispose();process=null;}
            }
        }

        // Only immediate names are retained while preparing the fallback. Existing children
        // and their contents are never traversed. A changed container invalidates its listing.
        sealed class Inventory {
            public string Identity;
            public HashSet<string> Children=new HashSet<string>(FileNames);
            public static Inventory Get(string dir) {
                using(var parents=new Parents(dir))
                using(var h=CreateFileW(dir,0x81,3,IntPtr.Zero,OpenExisting,BackupSemantics|OpenReparse,IntPtr.Zero)) {
                    if(h.IsInvalid)throw new Win32Exception(Marshal.GetLastWin32Error());
                    CheckPath(h,dir);CheckCase(h); ByHandle info;Check(GetFileInformationByHandle(h,out info));
                    if((info.attrs&0x410)!=0x10)throw new IOException("Diretório redirecionado.");
                    BasicInfo start,end;uint size=(uint)Marshal.SizeOf(typeof(BasicInfo));
                    Check(GetBasicInfo(h,0,out start,size));
                    var result=new Inventory {Identity=info.volume+":"+info.idHigh+":"+info.idLow+":"+start.created};
                    foreach(string entry in Directory.EnumerateFileSystemEntries(dir)) {
                        if(result.Children.Count>=20000 || !result.Children.Add(Path.GetFileName(entry)))
                            throw new IOException("Inventário de nomes incompleto.");
                    }
                    Check(GetBasicInfo(h,0,out end,size));
                    if(start.changed!=end.changed)throw new IOException("O diretório mudou durante o inventário.");
                    return result;
                }
            }
        }
        public sealed class SevenZipShortcuts : IDisposable {
            readonly string[] paths;
            readonly string directory;
            readonly Dictionary<string,Item> snapshots=new Dictionary<string,Item>(FileNames);
            readonly System.Collections.Hashtable markers=new System.Collections.Hashtable(FileNames);
            readonly ManualResetEvent stop=new ManualResetEvent(false);
            readonly Thread worker;

            public SevenZipShortcuts(string directory) {
                this.directory=directory;
                string programs=Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms);
                if(String.IsNullOrEmpty(programs))throw new IOException("Menu Iniciar comum indisponível.");
                string menu=Path.Combine(CleanPath(programs),"7-Zip");
                paths=new[]{"7-Zip File Manager.lnk","7-Zip Help.lnk"}
                    .Select(name=>Path.Combine(menu,name)).Where(path=>!File.Exists(path)).ToArray();
                worker=new Thread(Watch){IsBackground=true};
                worker.Start();
            }

            void Watch() {
                do { CaptureAvailable(); }
                while(snapshots.Count<paths.Length && !stop.WaitOne(5));
            }

            void CaptureAvailable() {
                for(int i=0;i<paths.Length;i++) {
                    string path=paths[i];
                    if(snapshots.ContainsKey(path) || !File.Exists(path))continue;
                    try {
                        Item seen=ReadLocalFile(path,false,true,64*1024);
                        if(seen==null || seen.Kind!="File" || seen.Size<76)continue;
                        // Procmon must see this write after the installer wrote all bytes
                        // and before the first paging I/O on this exact shortcut.
                        string marker=Path.Combine(directory,"atalho-"+i+".probe");
                        File.WriteAllText(marker,"atalho",Encoding.ASCII);
                        markers.Add(marker,path);
                        snapshots.Add(path,seen);
                    } catch(IOException) { }
                      catch(Win32Exception) { }
                      catch(UnauthorizedAccessException) { }
                }
            }

            public System.Collections.Hashtable Finish() {
                stop.Set();
                worker.Join();
                CaptureAvailable();
                return markers;
            }

            public bool Matches(Item after) {
                Item early;
                return after!=null && after.Kind=="File" && after.Changed>0 &&
                    snapshots.TryGetValue(after.Path,out early) &&
                    early.Identity==after.Identity && early.Created==after.Created &&
                    early.Security==after.Security && early.Attributes==after.Attributes &&
                    early.Size==after.Size && early.Hash==after.Hash;
            }

            public void Dispose() {
                stop.Set();
                worker.Join();
                stop.Dispose();
            }
        }

        public sealed class FilePair { public Item Before,After; public string Issue=""; }
        public sealed class InstallFileBaseline : IDisposable {
            const string HelperHash="4EE2BFCFFE20D1FF46B47B13C22CBB09FE99D2FAF26AF203BFE98634E2D84E86";
            readonly Dictionary<string,FrozenDrive> before=new Dictionary<string,FrozenDrive>(FileNames);
            readonly Dictionary<string,FrozenDrive> after=new Dictionary<string,FrozenDrive>(FileNames);
            readonly Dictionary<string,Inventory> initialNames=new Dictionary<string,Inventory>(FileNames);
            readonly Dictionary<string,Item> fallback=new Dictionary<string,Item>(FileNames);
            readonly HashSet<string> areas=new HashSet<string>(FileNames);
            readonly HashSet<string> profiles=new HashSet<string>(FileNames);
            readonly HashSet<string> appData=new HashSet<string>(FileNames);
            readonly List<string> drives=new List<string>();
            string helper;
            bool closed,complete,branchesFrozen;
            long retained;
            int readCount;
            public string SessionId {get;private set;}
            public List<string> Warnings {get;private set;}
            public string[] Volumes { get {return before.Keys.Intersect(after.Keys,FileNames).ToArray();} }
            public string Mode { get {
                if((complete?Volumes.Length:before.Count)==0)return "Inventario";
                return (complete?Volumes.Length:before.Count)==drives.Count?"VSS":"VSS+Inventario";
            }}
            static readonly Regex PrivatePart=new Regex(@"^(?:\$.*|System Volume Information|Recovery|WindowsApps|WpSystem|Config.Msi|boot|efi|\.ssh|\.gnupg|\.aws|\.azure|\.kube|\.config|\.git|\.docker|\.mozilla|credentials?|protect|vault|crypto|keychains?|private keys|passwords?|user data|cookies|login data|local state|sam|sam\.log.*|security|security\.log.*|ntds(?:\.dit)?|ntuser(?:\.dat.*)?|usrclass\.dat.*|pagefile\.sys|hiberfil\.sys|swapfile\.sys|backups?|estrato|estrato-(?:privado|compilacao|sessao|instalacao|cofre|vss)[^\\]*|(?:.*\.(?:pfx|p12|pem|key|kdbx|age|hiv|vhdx?|dmp|pst|ost))|id_(?:rsa|dsa|ecdsa|ed25519).*)$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
            static readonly Regex UnusablePart=new Regex(@"^(?:\.{1,2}|(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\..*)?)$|[:*?""<>|/]|[. ]$|[\x00-\x1f]",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
            static readonly Regex PrivateApplication=new Regex(@"^(?:Microsoft|Windows(?: Defender(?: Advanced Threat Protection)?)?|Packages|Package Cache|Package Repository|Application Data|Comms|ConnectedDevicesPlatform|IdentityCache|TokenBroker|AAD.*|WebCache|Crypto|Keys|Keyrings?|Chromium|Google|BraveSoftware|Mozilla|Firefox|Waterfox|Thunderbird|Vivaldi|Opera(?: Software)?|Edge|LastPass|Bitwarden|1Password|KeePass.*|Dashlane|Authy|GnuPG|OpenSSH|AWS|Azure|Docker|Wallets?|Signal|Telegram Desktop|Slack|Discord)$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
            static readonly Regex SecretObject=new Regex(@"^(?:\.env(?:\..*)?|\.netrc|\.git-credentials|\.npmrc|credentials?(?:\..+)?|secrets?(?:\..+)?|wallet\.dat|web data|logins\.json|key[34]\.db|cert[89]\.db|cookies\.sqlite|tokens?\.json|account(s)?\.json)$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
            static readonly Regex SystemArea=new Regex(@"^(?:Windows\.old|WinSxS|System32|SysWOW64|Windows Defender(?: Advanced Threat Protection)?|Windows Security|Windows NT|WindowsPowerShell|Windows Kits)$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
            public InstallFileBaseline(string helperPath,Guid sessionId) {
                if(sessionId==Guid.Empty)throw new ArgumentException("Sessão sem identificador.");
                SessionId=sessionId.ToString("N");Warnings=new List<string>();
                foreach(var id in new[]{Environment.SpecialFolder.ProgramFiles,Environment.SpecialFolder.ProgramFilesX86,
                    Environment.SpecialFolder.Programs,Environment.SpecialFolder.CommonPrograms})
                    AddArea(Environment.GetFolderPath(id));
                string local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if(!String.IsNullOrEmpty(local))AddArea(Path.Combine(local,"Programs"));
                foreach(var id in new[]{Environment.SpecialFolder.ApplicationData,Environment.SpecialFolder.LocalApplicationData,
                                        Environment.SpecialFolder.CommonApplicationData}) {
                    string p=Environment.GetFolderPath(id);
                    if(!String.IsNullOrEmpty(p))appData.Add(Path.GetFullPath(p).TrimEnd('\\'));
                }
                AddArea(Path.GetTempPath());
                // Locate all registered profiles, including ones relocated to data volumes.
                using(var key=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,RegistryView.Registry64))
                using(var list=key.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList")) {
                    if(list==null)throw new IOException("Diretórios de perfis não identificados.");
                    string profileDir=Convert.ToString(list.GetValue("ProfilesDirectory"));
                    if(!String.IsNullOrEmpty(profileDir))profiles.Add(Path.GetFullPath(Environment.ExpandEnvironmentVariables(profileDir)).TrimEnd('\\'));
                    foreach(string name in list.GetSubKeyNames())using(var item=list.OpenSubKey(name)) {
                        if(item==null)throw new IOException("Perfil indisponível.");
                        string p=Convert.ToString(item.GetValue("ProfileImagePath"));
                        if(!String.IsNullOrEmpty(p))profiles.Add(Path.GetFullPath(Environment.ExpandEnvironmentVariables(p)).TrimEnd('\\'));
                    }
                }
                try {
                    helper=Path.GetFullPath(helperPath);
                    using(var binary=new FileStream(helper,FileMode.Open,FileAccess.Read,FileShare.Read))
                    using(var sha=SHA256.Create()) {
                        string actual=BitConverter.ToString(sha.ComputeHash(binary)).Replace("-","");
                        if(actual!=HelperHash)
                            throw new IOException("Integridade do requester VSS não confirmada.");
                        foreach(var d in DriveInfo.GetDrives()) {
                            try {
                                if(d.DriveType!=DriveType.Fixed)continue;
                                if(!d.IsReady || d.DriveFormat!="NTFS") {Warn(d.Name+" fora da cobertura de arquivos (unidade indisponível ou sistema diferente de NTFS).");continue;}
                                drives.Add(d.Name); before.Add(d.Name,FrozenDrive.Create(helper,d.Name));
                            } catch(Exception e){Warn(d.Name+" sem pré-imagem VSS: "+e.Message);}
                        }
                    }
                    foreach(string dir in areas) {
                        try {initialNames[dir]=Inventory.Get(dir);}
                        catch(Exception e){if(!before.ContainsKey(Path.GetPathRoot(dir)))Warn("Sem inventário em "+dir+": "+e.Message);}
                    }
                }catch{Dispose();throw;}
            }
            void AddArea(string path) { if(!String.IsNullOrEmpty(path))areas.Add(Path.GetFullPath(path).TrimEnd('\\')); }
            void Warn(string message) {if(Warnings.Count<120 && !Warnings.Contains(message))Warnings.Add(message);}
            void CheckTarget(string path) {
                if(path!=CleanPath(path) || path.Length<=3 || path.EndsWith("\\",StringComparison.Ordinal))
                    throw new IOException("Destino de arquivo não canônico.");
                string[] parts=path.Substring(3).Split('\\');
                foreach(string name in parts)if(String.IsNullOrEmpty(name)||FileNames.Equals("cofre",name)||UnusablePart.IsMatch(name)||PrivatePart.IsMatch(name)||SecretObject.IsMatch(name)||SystemArea.IsMatch(name))
                    throw new IOException("Destino reservado, privado ou não representável.");
                bool softwareArea=areas.Any(a=>Under(path,a));
                if(areas.Any(a=>FileNames.Equals(path,a)))throw new IOException("Diretório compartilhado de instalação.");
                var windows=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                var common=Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
                if(!softwareArea) {
                    if(Within(path,windows)||FileNames.Equals(parts[0],"Windows")||FileNames.Equals(parts[0],"WinNT"))throw new IOException("Área protegida do Windows.");
                    string dataRoot=appData.FirstOrDefault(p=>Under(path,p));
                    if(dataRoot!=null) {
                        var relative=path.Substring(dataRoot.Length+1).Split('\\');
                        if(relative.Any(p=>PrivateApplication.IsMatch(p)))throw new IOException("Área privada, de credenciais ou de serviço.");
                    } else if(Within(path,common)||profiles.Any(p=>Within(path,p))||FileNames.Equals(parts[0],"Users")||
                              FileNames.Equals(parts[0],"Documents and Settings")||FileNames.Equals(parts[0],"ProgramData")) {
                        throw new IOException("Área protegida do Windows ou de um perfil de usuário.");
                    }
                }
            }
            // Updates are collected only under a new, first-level branch of an unchanged root.
            // Skip entire branches after budget exhaustion; incomplete maps never prove absence.
            void InventoryNewBranches(string dir,Inventory old,ref int records,ref long byteBudget) {
                Inventory now=Inventory.Get(dir);
                if(old.Identity!=now.Identity)throw new IOException("Identidade do diretório mudou.");
                var pending=new Stack<string>(now.Children.Except(old.Children,FileNames).Select(n=>Path.Combine(dir,n)));
                while(pending.Count>0) {
                    string p=pending.Pop();
                    if(++records>25000 || byteBudget>=1024L*1024*1024)throw new IOException("Limite do inventário de criações atingido.");
                    try {
                        CheckTarget(p);
                        var file=ReadLocalFile(p,false,true);
                        if(file==null)continue;
                        if(file.Kind=="Directory") {
                            foreach(var name in Inventory.Get(p).Children)pending.Push(Path.Combine(p,name));
                        } else byteBudget+=file.Size;
                        fallback[p]=file;
                    }catch(Exception){ /* An unavailable item never enters the eligible map. */ }
                }
            }
            public void FreezeNewBranches() {
                if(closed||complete)throw new InvalidOperationException("Captura encerrada.");
                if(branchesFrozen)return;
                int records=0;long bytes=0;
                foreach(var kv in initialNames) {
                    try{InventoryNewBranches(kv.Key,kv.Value,ref records,ref bytes);}
                    catch(Exception e){Warn("Inventário parcial em "+kv.Key+": "+e.Message);}
                }
                branchesFrozen=true;
            }
            public void Complete() {
                if(closed||complete)throw new InvalidOperationException("Captura encerrada.");
                FreezeNewBranches();
                // Pin and authenticate the helper again after the installer has executed.
                using(var bin=new FileStream(helper,FileMode.Open,FileAccess.Read,FileShare.Read))
                using(var sha=SHA256.Create()) {
                    if(BitConverter.ToString(sha.ComputeHash(bin)).Replace("-","")!=HelperHash)
                        throw new IOException("O requester VSS foi modificado durante a instalação.");
                    foreach(var kv in before)try{
                        kv.Value.AssertActive();var end=FrozenDrive.Create(helper,kv.Key);
                        if(!end.SameVolume(kv.Value)){end.Dispose();throw new IOException("Unidade substituída.");}
                        after.Add(kv.Key,end);
                    }catch(Exception e){Warn(kv.Key+" sem pós-imagem VSS: "+e.Message);}
                }
                complete=true;
            }
            string EvidencePath(object evidence) {
                if(closed||!complete)throw new InvalidOperationException("Capturas antes e depois indisponíveis.");
                if(evidence==null || evidence.GetType().FullName!="Estrato.Captura.Item")throw new IOException("Alvo sem evento do instalador.");
                var t=evidence.GetType();
                string path=(string)t.GetField("caminho").GetValue(evidence);
                if(!FileNames.Equals("file",(string)t.GetField("kind").GetValue(evidence)) ||
                   (bool)t.GetField("conflito").GetValue(evidence) ||
                   !String.IsNullOrEmpty((string)t.GetField("motivo").GetValue(evidence)) ||
                   (string)t.GetField("chaveEstado").GetValue(evidence)!="F|"+path ||
                   ((string[])t.GetField("terceiros").GetValue(evidence)??new string[0]).Length!=0 ||
                   ((string[])t.GetField("processos").GetValue(evidence)??new string[0]).Length==0)
                    throw new IOException("Autoria do evento de arquivo não confirmada.");
                CheckTarget(path);return path;
            }
            Item InventoryCreation(string path,object evidence) {
                var operations=(string[])evidence.GetType().GetField("operacoes").GetValue(evidence);
                Item frozen;
                if(operations==null || !operations.Contains("criado") || !fallback.TryGetValue(path,out frozen))return null;
                return frozen.Kind=="File" && frozen.Changed>0?frozen:null;
            }
            static bool SameFrozenFile(Item current,Item frozen) {
                return current!=null && current.Kind=="File" && current.Changed==frozen.Changed && current.Fingerprint==frozen.Fingerprint;
            }
            public bool MatchesFrozenCreation(object evidence) {
                try {
                    string path=EvidencePath(evidence);Item frozen=InventoryCreation(path,evidence);
                    if(frozen==null)return false;
                    string root=Path.GetPathRoot(path);FrozenDrive pre,post;
                    try {
                        if(before.TryGetValue(root,out pre) && pre.Read(path,false)!=null)return false;
                        if(after.TryGetValue(root,out post))return SameFrozenFile(post.Read(path,false),frozen);
                    }catch(RedirectedShadowAncestor){ /* The independent inventory can still prove a new branch. */ }
                    return SameFrozenFile(ReadLocalFile(path,false,true),frozen);
                }catch(Exception){return false;}
            }
            public FilePair ReadInstallerEvidence(object evidence) {
                try {
                    string path=EvidencePath(evidence);
                    if(++readCount>100000)throw new IOException("Limite de itens por sessão atingido.");
                    string root=Path.GetPathRoot(path);FrozenDrive pre,post;
                    if(before.TryGetValue(root,out pre) && after.TryGetValue(root,out post)) {
                        if(retained>512L*1024*1024)throw new IOException("Limite de pré-imagens da sessão atingido.");
                        Item old=null,current;
                        try {old=pre.Read(path,true);current=post.Read(path,false);}
                        catch(RedirectedShadowAncestor) {
                            // No error establishes absence. The two independent live
                            // inventories proved this branch did not exist and then froze
                            // this object, validating all live ancestors without reparse.
                            Item frozen=InventoryCreation(path,evidence);
                            if(old!=null || frozen==null || !SameFrozenFile(ReadLocalFile(path,false,true),frozen))throw;
                            return new FilePair{After=frozen};
                        }
                        if(old!=null) {
                            if(old.Size+retained>512L*1024*1024)throw new IOException("Limite de pré-imagens da sessão atingido.");
                            retained+=old.Size;
                        }
                        return new FilePair{Before=old,After=current};
                    }
                    Item created;
                    if(fallback.TryGetValue(path,out created))return new FilePair{After=created};
                    throw new IOException("Sem par VSS ou criação comprovada pelo inventário nesta unidade.");
                }catch(Exception e){return new FilePair{Issue=e.GetBaseException().Message};}
            }
            // Before and after of an object another process wrote, for review only. No content is
            // retained and the result never enters the undo catalog. Same target rules as the undo path.
            public FilePair ReadObservedChange(string path) {
                try {
                    if(closed||!complete)throw new InvalidOperationException("Capturas antes e depois indisponíveis.");
                    CheckTarget(path);
                    if(++readCount>100000)throw new IOException("Limite de itens por sessão atingido.");
                    string root=Path.GetPathRoot(path);FrozenDrive pre,post;
                    if(!before.TryGetValue(root,out pre) || !after.TryGetValue(root,out post))
                        throw new IOException("Sem par VSS nesta unidade.");
                    return new FilePair{Before=pre.Read(path,false),After=post.Read(path,false)};
                }catch(Exception e){return new FilePair{Issue=e.GetBaseException().Message};}
            }
            public void Dispose() {
                if(closed)return;closed=true;
                foreach(var v in after.Values.Concat(before.Values))try{v.Dispose();}catch(Exception e){Warn("Falha ao fechar o requester VSS: "+e.Message);}
                after.Clear();before.Clear();initialNames.Clear();fallback.Clear();
            }
        }
    }
}
