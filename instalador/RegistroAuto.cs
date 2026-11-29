namespace Estrato.Reversao {
    using System;
    using System.Collections.Generic;
    using System.ComponentModel;
    using System.Diagnostics;
    using System.IO;
    using System.Linq;
    using System.Runtime.InteropServices;
    using System.Text;
    using System.Text.RegularExpressions;
    using Microsoft.Win32;
    using Microsoft.Win32.SafeHandles;

    public static partial class Native {
        const string ApprovedExtensions = @"Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved";
        public static bool IsApprovedExtensionList(string path) {
            return String.Equals(path,@"HKLM64\"+ApprovedExtensions,StringComparison.OrdinalIgnoreCase) ||
                String.Equals(path,@"HKLM32\"+ApprovedExtensions,StringComparison.OrdinalIgnoreCase) ||
                String.Equals(path,@"HKLM64\Software\Wow6432Node\"+ApprovedExtensions.Substring(9),StringComparison.OrdinalIgnoreCase);
        }
        [DllImport("advapi32", CharSet=CharSet.Unicode)]
        static extern int RegOpenKeyExW(SafeRegistryHandle parent, string name, int options, int access, out SafeRegistryHandle handle);

        // Private, process-local index. Project only evidence-backed entries before
        // serializing a session. Do not persist the snapshot or expose a path reader.
        public sealed class ApplicationRegistrySnapshot : IDisposable {
            const int MaxKeys = 10000, MaxValues = 50000, MaxMembers = 8192;
            const long MaxStored = 48L * 1024 * 1024;
            static readonly StringComparer Comparer = StringComparer.OrdinalIgnoreCase;
            const string Software = "Software";
            const string Uninstall = @"Software\Microsoft\Windows\CurrentVersion\Uninstall";
            const string AppPaths = @"Software\Microsoft\Windows\CurrentVersion\App Paths";
            static bool ExtensionId(string name) {
                Guid id;
                return name!=null && Guid.TryParseExact(name,"B",out id);
            }
            static readonly Regex PrivateName = new Regex(
                @"password|passwd|credential|secret|token|api[ _-]?key|private[ _-]?key|passphrase|cookie|authenticat|serialnumber|licensekey|masterkey|connectionstring|productkey",
                RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
            static readonly HashSet<string> SkipSegments = new HashSet<string>(new[] {
                "MicrosoftAccount","Identity","Identities","Accounts","Certificates","SystemCertificates","Cryptography","Security",
                "Vault","DPAPI","Protect","Secrets","Login Data","Credentials","Authentication","Passwords","PuTTY","WinSCP","WinSCP 2",
                "Chrome","Chromium","Edge","Firefox","Brave-Browser","KeePass","1Password","Bitwarden","PrivateKeys"
            }, Comparer);
            static readonly HashSet<string> SkipRoots = new HashSet<string>(new[] {
                "Classes","Wow6432Node","WowAA32Node","Policies","PolicyManager","Clients","RegisteredApplications",
                "Estrato","Windows","MicrosoftWindows","SAM","SYSTEM","SECURITY","ODBC"
            }, Comparer);

            readonly Dictionary<string,Item> keys = new Dictionary<string,Item>(Comparer);
            readonly Dictionary<string,Item> values = new Dictionary<string,Item>(Comparer);
            readonly Dictionary<string,string[]> valueNames = new Dictionary<string,string[]>(Comparer);
            readonly Dictionary<string,string[]> childNames = new Dictionary<string,string[]>(Comparer);
            readonly Dictionary<string,string> keyGaps = new Dictionary<string,string>(Comparer);
            readonly Dictionary<string,string> valueGaps = new Dictionary<string,string>(Comparer);
            readonly HashSet<string> completed = new HashSet<string>(Comparer);
            readonly Stopwatch clock = new Stopwatch();
            long stored;
            int visited, inspected;
            bool disposed;
            public int PartialBranches { get { return keyGaps.Count; } }
            public int PartialValues { get { return valueGaps.Count; } }
            public int InspectedKeys { get { return visited; } }

            static bool Under(string key, string ancestor) {
                return Comparer.Equals(key,ancestor) || key.StartsWith(ancestor+"\\", StringComparison.OrdinalIgnoreCase);
            }
            // Structural ancestors are opened for enumeration only; their values
            // never enter the index. HKCU Classes and the system hives are excluded.
            static bool Area(string sub, bool structural) {
                if (Comparer.Equals(sub, Software)) return structural;
                if (!sub.StartsWith(@"Software\",StringComparison.OrdinalIgnoreCase)) return false;
                string[] parts = sub.Split('\\');
                if (parts.Length > 48 || parts.Any(p => p.Length==0 || p=="." || p==".." || p.IndexOf('|')>=0)) return false;
                if (parts.Skip(1).Any(p=>PrivateName.IsMatch(p) || SkipSegments.Contains(p))) return false;
                if (SkipRoots.Contains(parts[1])) return false;
                if (!Comparer.Equals(parts[1],"Microsoft")) return true;
                return Under(sub,Uninstall) || Under(sub,AppPaths) || Comparer.Equals(sub,ApprovedExtensions) ||
                    (structural && (Under(Uninstall,sub) || Under(AppPaths,sub) || Under(ApprovedExtensions,sub)));
            }
            static bool ReadableName(string name) {
                return name != null && name.IndexOfAny(new[]{'|','\\'}) < 0 &&
                    !Comparer.Equals(name,"(Default)") && !Comparer.Equals(name,"(Padrão)") && !PrivateName.IsMatch(name) && !SkipSegments.Contains(name);
            }
            static bool Quota(long stored, int count, int valueCount, Stopwatch elapsed) {
                return stored >= MaxStored || count >= MaxKeys || valueCount >= MaxValues || elapsed.ElapsedMilliseconds > 45000;
            }
            public static ApplicationRegistrySnapshot Capture() {
                var snapshot = new ApplicationRegistrySnapshot();
                try {
                    snapshot.clock.Start();
                    var work = new Queue<string>();
                    string[] views = Environment.Is64BitOperatingSystem ? new[]{"HKCU64","HKLM64","HKLM32"} : new[]{"HKCU32","HKLM32"};
                    foreach (string root in views) work.Enqueue(root+@"\Software");
                    while(work.Count>0) {
                        string path=work.Dequeue();
                        if(Quota(snapshot.stored,snapshot.visited,snapshot.inspected,snapshot.clock)) {
                            snapshot.keyGaps[path]="Limite de leitura de configurações de aplicativos atingido.";
                            continue;
                        }
                        try { snapshot.Visit(path,work); }
                        catch(Exception ex) {
                            if(!(ex is IOException || ex is Win32Exception || ex is UnauthorizedAccessException ||
                                ex is System.Security.SecurityException || ex is ArgumentException)) throw;
                            snapshot.keyGaps[path]="Leitura da chave incompleta: "+ex.Message;
                        }
                    }
                    return snapshot;
                } catch {snapshot.Dispose();throw;}
                finally {snapshot.clock.Stop();}
            }
            void Visit(string path, Queue<string> work) {
                visited++;
                string[] parts=RegParts(path);
                bool extensionList=Comparer.Equals(parts[1],ApprovedExtensions);
                if(extensionList && !parts[0].StartsWith("HKLM",StringComparison.Ordinal))return;
                bool collect=Area(parts[1],false);
                string[] children,names;
                using(var root=Root(parts[0])) {
                    SafeRegistryHandle opened;
                    int view=parts[0].EndsWith("64") ? 0x100 : 0x200;
                    int rc=RegOpenKeyExW(root.Handle,parts[1],0,0x20019|view,out opened);
                    using(opened) {
                        // An enumerated child that disappears is a gap, even when the
                        // open returned FILE_NOT_FOUND. Absence requires a complete parent.
                        RegistryCheck(rc);
                        using(var key=RegistryKey.FromHandle(new SafeRegistryHandle(opened.DangerousGetHandle(),false),
                                parts[0].EndsWith("64")?RegistryView.Registry64:RegistryView.Registry32)) {
                            RegPhysical(opened,parts[0],parts[1]);
                            if(key.SubKeyCount>MaxMembers || (collect && key.ValueCount>MaxMembers)) throw new IOException("Quantidade de entradas excede o limite por chave.");
                            children=key.GetSubKeyNames();
                            if(children.Length>MaxMembers)throw new IOException("Quantidade de subchaves excede o limite.");
                            if(collect) {
                                uint n=256;var cls=new StringBuilder((int)n);
                                RegistryCheck(RegQueryInfoKeyW(opened,cls,ref n,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero));
                                if(n!=0)throw new IOException("Metadados de classe sem restauração suportada.");
                                string security=KeySecurity(key);
                                keys.Add(path,new Item{Kind="RegistryKey",Path=path,Name="",Security=security,Fingerprint=Digest(security)});
                                childNames.Add(path,children);
                                names=key.GetValueNames();
                                if(names.Length>MaxMembers)throw new IOException("Quantidade de valores excede o limite.");
                                valueNames.Add(path,names);
                                foreach(string name in names) {
                                    if(!ReadableName(name) || (extensionList && !ExtensionId(name)))continue;
                                    inspected++;
                                    string token=path+"|"+name;
                                    if(stored>=MaxStored || inspected>MaxValues) {
                                        valueGaps[token]="Limite de conteúdo de configurações atingido.";continue;
                                    }
                                    try {
                                        Item item=RegItem(opened,path,name,true);
                                        if(item==null) throw new IOException("Valor mudou durante a leitura.");
                                        values.Add(token,item);
                                        stored+=item.Size;
                                    } catch(Exception ex) {
                                        if(!(ex is IOException || ex is Win32Exception || ex is UnauthorizedAccessException))throw;
                                        valueGaps[token]="Conteúdo ou tipo de valor indisponível.";
                                    }
                                }
                            }
                        }
                    }
                }
                Array.Sort(children,Comparer);
                foreach(string child in children) if(Area(parts[1]+"\\"+child,true)) work.Enqueue(path+"\\"+child);
                completed.Add(path);
            }
            public string Problem(string path,string name,bool isValue) {
                if(disposed)throw new ObjectDisposedException("ApplicationRegistrySnapshot");
                string[] p;
                try { p=RegParts(path); } catch(ArgumentException){return "Nome de chave sem correspondência física.";}
                if(!Area(p[1],false) || (isValue && !ReadableName(name)))return "Área fora das configurações de aplicativos cobertas pelo DatFrag.";
                if(Comparer.Equals(p[1],ApprovedExtensions) &&
                    (!p[0].StartsWith("HKLM",StringComparison.Ordinal) || !isValue || !ExtensionId(name)))
                    return "A cobertura da lista de extensões exige um valor individual identificado por CLSID.";
                if(Environment.Is64BitOperatingSystem && p[0]=="HKCU32")return "A chave HKCU compartilhada exige a identidade canônica de 64 bits.";
                if(p[0]=="HKLM32" && Under(p[1],AppPaths))return "App Paths é uma área compartilhada entre as vistas do Registro.";
                string problem;
                if(isValue && valueGaps.TryGetValue(path+"|"+name,out problem))return problem;
                for(string here=path; here.IndexOf('\\')>=0; here=here.Substring(0,here.LastIndexOf('\\'))) {
                    if(keyGaps.TryGetValue(here,out problem))return problem;
                }
                if(!completed.Contains(p[0]+@"\Software"))return "Raiz de configurações sem leitura comprovada.";
                return null;
            }
            public Item Lookup(string path,string name,bool isValue) {
                string problem=Problem(path,name,isValue);
                if(problem!=null)throw new IOException(problem);
                Item result;
                return (isValue ? values.TryGetValue(path+"|"+name,out result) : keys.TryGetValue(path,out result)) ? result : null;
            }
            public string[] PriorNames(string path) {
                string[] result;
                return valueNames.TryGetValue(path,out result) ? (string[])result.Clone() : new string[0];
            }
            public string[] PriorChildren(string path) {
                string[] result;
                return childNames.TryGetValue(path,out result) ? (string[])result.Clone() : new string[0];
            }
            public void Dispose() {
                keys.Clear();values.Clear();valueNames.Clear();childNames.Clear();keyGaps.Clear();valueGaps.Clear();completed.Clear();disposed=true;
            }
        }
    }
}
