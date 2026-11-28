namespace Estrato {
    using System;
    using System.Collections.Concurrent;
    using System.Collections.Generic;
    using System.Globalization;
    using System.IO;
    using System.IO.Compression;
    using System.Linq;
    using System.Runtime.InteropServices;
    using System.Security.Cryptography;
    using System.Text;
    using System.Threading;
    using System.Web.Script.Serialization;
    using Microsoft.Win32.SafeHandles;

    public sealed class StatusPico {
        public string volume, relativo, caminho, horaPico, mensagem;
        public bool ativo, pronto, parcial;
        public long? atualBytes, picoBytes;
    }
    public sealed class PontoPico {
        public string hora;
        public long bytes;
        public int intervalo;
    }
    public sealed class IntervaloPico { public string inicio, fim; }
    public sealed class DiaPico {
        public string data, horaPico;
        public bool monitorado, parcial;
        public long? picoBytes, ultimoBytes;
        public PontoPico[] pontos;
        public IntervaloPico[] intervalos;
        public string[] avisos, dias;
    }
    internal sealed class ConfigPico {
        public string volume, relativo, caminho, disco, sufixo;
        public bool ativo;
    }
    internal sealed class MinutoPico {
        public long minuto;
        public PontoPico primeiro, minimo, maximo, ultimo;
    }
    internal sealed class ArquivoDiaPico {
        public string data;
        public List<MinutoPico> minutos=new List<MinutoPico>();
        public List<IntervaloPico> intervalos=new List<IntervaloPico>();
        public List<string> avisos=new List<string>();
        public long? pico;
        public string horaPico;
    }
    public sealed class PicosDisco : IDisposable {
        readonly string baseDados;
        readonly Func<DateTimeOffset> horaLocal;
        readonly object trava=new object();
        readonly Dictionary<string, PastaPicos> pastas=new Dictionary<string, PastaPicos>();
        bool fechado;
        static readonly UTF8Encoding Utf8=new UTF8Encoding(false,true);
        static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength=8*1024*1024 }; }
        static string Chave(string volume,string relativo) {
            if(String.IsNullOrEmpty(volume) || relativo==null || volume.Length>1024 || relativo.Length>32767)
                throw new ArgumentException("Identificação da pasta inválida.");
            using(var sha=SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(Utf8.GetBytes(volume+"\0"+relativo))).Replace("-","").ToLowerInvariant();
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool GetVolumeNameForVolumeMountPoint(string mount,StringBuilder name,int length);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool GetVolumePathNamesForVolumeName(string volume,[Out] char[] names,int length,out int required);
        [StructLayout(LayoutKind.Sequential)]
        struct InfoDiretorio {
            public uint atributos;
            public System.Runtime.InteropServices.ComTypes.FILETIME criacao,acesso,escrita;
            public uint volume,tamanhoAlto,tamanhoBaixo,links,idAlto,idBaixo;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr security,uint creation,uint flags,IntPtr template);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle handle,out InfoDiretorio info);
        static ulong IdentidadePasta(string path){
            // FILE_SHARE_DELETE lets a build replace its target directory while we query it.
            using(var h=CreateFile(path,0,7,IntPtr.Zero,3,0x02200000,IntPtr.Zero)){
                InfoDiretorio i;
                if(h.IsInvalid || !GetFileInformationByHandle(h,out i))
                    throw new IOException("Não foi possível verificar a identidade da pasta.");
                if((i.atributos&(uint)FileAttributes.ReparsePoint)!=0)throw new IOException("A pasta contém um redirecionamento.");
                return ((ulong)i.idAlto<<32)|i.idBaixo;
            }
        }
        static string Disco(string mount) {
            var b=new StringBuilder(128);
            return GetVolumeNameForVolumeMountPoint(mount,b,b.Capacity)?b.ToString():null;
        }
        static string Resolver(ConfigPico c) {
            string antiga=Path.GetPathRoot(c.caminho);
            if(String.Equals(Disco(antiga),c.disco,StringComparison.OrdinalIgnoreCase))return Path.Combine(antiga,c.sufixo);
            int n;var nomes=new char[32768];
            if(!GetVolumePathNamesForVolumeName(c.disco,nomes,nomes.Length,out n))return null;
            foreach(var p in new string(nomes).Split(new[]{'\0'},StringSplitOptions.RemoveEmptyEntries)){
                if(p.Length==3 && p[1]==':' && String.Equals(Disco(p),c.disco,StringComparison.OrdinalIgnoreCase))return Path.Combine(p,c.sufixo);
            }
            return null;
        }
        static bool Dentro(string p,string raiz){
            return String.Equals(p,raiz,StringComparison.OrdinalIgnoreCase) || p.StartsWith(raiz+"\\",StringComparison.OrdinalIgnoreCase);
        }
        // Check each existing ancestor before opening descendants. A broken link is not an empty directory.
        static bool PastaRegular(string p) {
            string raiz=Path.GetPathRoot(p), atual=raiz;
            foreach(string nome in p.Substring(raiz.Length).Split(new[]{'\\'},StringSplitOptions.RemoveEmptyEntries)){
                atual=Path.Combine(atual,nome);
                try{
                    FileAttributes a=File.GetAttributes(atual);
                    if((a & FileAttributes.ReparsePoint)!=0)throw new IOException("A pasta contém um redirecionamento.");
                    if((a & FileAttributes.Directory)==0)throw new IOException("Um componente do caminho deixou de ser uma pasta.");
                } catch(FileNotFoundException){return false;}catch(DirectoryNotFoundException){return false;}
            }
            return true;
        }
        static void Gravar(string destino,Action<Stream> escrever) {
            Directory.CreateDirectory(Path.GetDirectoryName(destino));
            string temp=destino+"."+Guid.NewGuid().ToString("N")+".tmp";
            try{
                using(var s=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                    escrever(s);s.Flush(true);
                }
                if(File.Exists(destino))File.Replace(temp,destino,null);else File.Move(temp,destino);
            }finally{if(File.Exists(temp))File.Delete(temp);}
        }
        public PicosDisco(string pastaPrivada) : this(pastaPrivada,()=>DateTimeOffset.Now) {}
        internal PicosDisco(string pastaPrivada,Func<DateTimeOffset> horaLocal) {
            this.horaLocal=horaLocal;
            baseDados=Path.GetFullPath(pastaPrivada).TrimEnd('\\');
            string cfg=Path.Combine(baseDados,"pastas.json");
            if(!File.Exists(cfg))return;
            var configuracoes=Json().Deserialize<List<ConfigPico>>(File.ReadAllText(cfg,Utf8));
            if(configuracoes==null)throw new InvalidDataException("Catálogo de pastas monitoradas inválido.");
            foreach(var c in configuracoes){
                string id=Chave(c.volume,c.relativo);
                if(String.IsNullOrEmpty(c.disco) || !c.disco.StartsWith(@"\\?\Volume{",StringComparison.OrdinalIgnoreCase) ||
                    String.IsNullOrEmpty(c.sufixo) || Path.IsPathRooted(c.sufixo) || c.sufixo.Split('\\').Any(x=>x==".."||x==".") ||
                    String.IsNullOrEmpty(c.caminho) || !Path.IsPathRooted(c.caminho))throw new InvalidDataException("Identidade de volume inválida.");
                pastas.Add(id,new PastaPicos(c,Path.Combine(baseDados,id),baseDados,horaLocal));
            }
            foreach(var pasta in pastas.Values)if(pasta.Config.ativo)pasta.Iniciar();
        }
        void SalvarConfig() {
            byte[] bytes=Utf8.GetBytes(Json().Serialize(pastas.Values.Select(p=>p.Config).ToArray()));
            Gravar(Path.Combine(baseDados,"pastas.json"),s=>s.Write(bytes,0,bytes.Length));
        }
        public StatusPico Ativar(string volume,string relativo,string caminhoAbsolutoValidado){
            string id=Chave(volume,relativo);
            if(String.IsNullOrWhiteSpace(caminhoAbsolutoValidado) || !Path.IsPathRooted(caminhoAbsolutoValidado))throw new ArgumentException("Escolha uma pasta local.");
            string p=Path.GetFullPath(caminhoAbsolutoValidado).TrimEnd('\\'), raiz=Path.GetPathRoot(p);
            if(raiz==null || raiz.Length!=3 || p.Length<=3 || p[1]!=':' || Dentro(p,baseDados))throw new ArgumentException("Escolha uma subpasta de projeto em um volume local.");
            string disco=Disco(raiz);
            if(String.IsNullOrEmpty(disco))throw new IOException("Identidade do volume indisponível.");
            PastaRegular(p);
            lock(trava){
                if(fechado)throw new ObjectDisposedException("PicosDisco");
                PastaPicos pasta;
                if(pastas.TryGetValue(id,out pasta)){
                    if(!String.Equals(pasta.Config.disco,disco,StringComparison.OrdinalIgnoreCase) ||
                       !String.Equals(pasta.Config.sufixo,p.Substring(raiz.Length),StringComparison.OrdinalIgnoreCase))
                        throw new InvalidOperationException("O caminho não corresponde ao volume e à pasta cadastrados.");
                    if(pasta.Config.ativo)return pasta.Status();
                }
                if(pastas.Values.Count(x=>x.Config.ativo)>=8)throw new InvalidOperationException("Já existem oito pastas em observação. Desative uma para adicionar outra.");
                bool novo=pasta==null;
                if(novo){
                    var cfg=new ConfigPico{volume=volume,relativo=relativo,caminho=p,disco=disco,sufixo=p.Substring(raiz.Length)};
                    pastas[id]=pasta=new PastaPicos(cfg,Path.Combine(baseDados,id),baseDados,horaLocal);
                }
                pasta.Config.ativo=true;
                try{SalvarConfig();}catch{pasta.Config.ativo=false;if(novo)pastas.Remove(id);throw;}
                pasta.Iniciar();return pasta.Status();
            }
        }
        public StatusPico Desativar(string volume,string relativo){
            lock(trava){
                if(fechado)throw new ObjectDisposedException("PicosDisco");
                PastaPicos p;
                if(!pastas.TryGetValue(Chave(volume,relativo),out p))return Estado(volume,relativo);
                if(p.Config.ativo){
                    p.Config.ativo=false;
                    try{SalvarConfig();}catch{p.Config.ativo=true;throw;}
                    p.Parar();
                }
                return p.Status();
            }
        }
        public StatusPico Estado(string volume,string relativo){
            lock(trava){
                PastaPicos p;
                return pastas.TryGetValue(Chave(volume,relativo),out p)?p.Status():
                    new StatusPico{volume=volume,relativo=relativo,mensagem="Pasta sem monitoramento de picos."};
            }
        }
        public StatusPico[] Listar(){lock(trava)return pastas.Values.Select(p=>p.Status()).ToArray();}
        public DiaPico Dia(string volume,string relativo,string dataISO){
            DateTime dia;
            if(!DateTime.TryParseExact(dataISO,"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out dia))throw new ArgumentException("Data de pico inválida.");
            lock(trava){
                PastaPicos p;
                return pastas.TryGetValue(Chave(volume,relativo),out p)?p.Consultar(dataISO):
                    new DiaPico{data=dataISO,pontos=new PontoPico[0],avisos=new string[0],intervalos=new IntervaloPico[0],dias=new string[0]};
            }
        }
        public void Dispose(){lock(trava){if(fechado)return;fechado=true;foreach(var p in pastas.Values)p.Parar();}}

        sealed class PastaPicos {
            internal readonly ConfigPico Config;
            readonly string local,ignorar;
            readonly Func<DateTimeOffset> horaLocal;
            readonly object dados=new object();
            readonly AutoResetEvent sinal=new AutoResetEvent(false);
            readonly ConcurrentQueue<Alteracao> fila=new ConcurrentQueue<Alteracao>();
            const int LimiteNomes=350000, LimiteFila=8192;
            readonly Dictionary<string,long> arquivos=new Dictionary<string,long>(StringComparer.Ordinal);
            readonly HashSet<string> pastas=new HashSet<string>(StringComparer.Ordinal);
            Thread thread;
            volatile bool parar;
            int pendentes, falha, geracao;
            FileSystemWatcher watcher;
            string raiz, mensagem="", falhaGravacao="";
            bool pronto, parcial, ativoNoDia, sujo;
            long bytes;
            long? medicao;
            ArquivoDiaPico dia;
            DateTimeOffset ultimaMedicao;
            internal PastaPicos(ConfigPico cfg,string local,string ignorar,Func<DateTimeOffset> horaLocal){
                Config=cfg;this.local=local;this.ignorar=ignorar;this.horaLocal=horaLocal;
            }
            internal void Iniciar(){
                if(thread!=null)return;
                parar=false;
                lock(dados){pronto=false;ativoNoDia=false;mensagem="Medindo o estado inicial da pasta.";}
                thread=new Thread(Rodar){Name="Estrato • Picos",IsBackground=true};thread.Start();
            }
            internal void Parar(){
                if(thread==null)return;
                parar=true;sinal.Set();thread.Join();thread=null;
                lock(dados){pronto=false;mensagem="Monitoramento pausado.";ativoNoDia=false;}
            }
            internal StatusPico Status(){lock(dados){
                bool hoje=dia!=null && dia.data==Data(horaLocal());
                return new StatusPico{volume=Config.volume,relativo=Config.relativo,caminho=raiz??Config.caminho,
                    ativo=Config.ativo,pronto=Config.ativo&&pronto,atualBytes=Config.ativo&&pronto?medicao:null,
                    parcial=parcial||falhaGravacao.Length!=0,picoBytes=hoje?dia.pico:null,horaPico=hoje?dia.horaPico:null,
                    mensagem=falhaGravacao.Length==0?mensagem:falhaGravacao};
            }}
            static string Data(DateTimeOffset hora){return hora.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture);}
            static string Hora(DateTimeOffset hora){return hora.ToString("o",CultureInfo.InvariantCulture);}
            string Arquivo(string data){return Path.Combine(local,data+".json.gz");}
            ArquivoDiaPico LerDia(string data){
                if(!File.Exists(Arquivo(data)))return new ArquivoDiaPico{data=data};
                using(var fs=File.OpenRead(Arquivo(data)))using(var zip=new GZipStream(fs,CompressionMode.Decompress))
                using(var leitor=new StreamReader(zip,Utf8)){
                    var d=Json().Deserialize<ArquivoDiaPico>(leitor.ReadToEnd());
                    if(d==null || d.data!=data || d.minutos==null || d.intervalos==null || d.avisos==null)throw new InvalidDataException("Histórico diário de picos inválido.");
                    return d;
                }
            }
            void Escrever(){
                if(!sujo||dia==null)return;
                byte[] texto=Utf8.GetBytes(Json().Serialize(dia));
                Gravar(Arquivo(dia.data),s=>{using(var gz=new GZipStream(s,CompressionMode.Compress,true))gz.Write(texto,0,texto.Length);});
                sujo=false;falhaGravacao="";
            }
            void Salvar(){lock(dados){try{Escrever();}catch(Exception e){falhaGravacao="Falha ao salvar medições: "+e.Message;}}}
            void AbrirDia(DateTimeOffset agora){
                string hoje=Data(agora);
                if(dia!=null && dia.data==hoje)return;
                Escrever();dia=LerDia(hoje);ativoNoDia=false;
            }
            void Nota(string texto){
                if(dia!=null && dia.avisos.Count<30 && !dia.avisos.Contains(texto)){dia.avisos.Add(texto);sujo=true;}
            }
            void Amostra(bool incompleta,string aviso,bool baseline){
                DateTimeOffset agora=horaLocal();
                lock(dados){
                    AbrirDia(agora);
                    if(ativoNoDia && ((agora-ultimaMedicao).TotalMinutes>2 || agora<ultimaMedicao)){
                        ativoNoDia=false;Nota("Houve uma interrupção no relógio de coleta.");
                    }
                    long minuto=agora.UtcDateTime.Ticks/TimeSpan.TicksPerMinute;
                    bool novoIntervalo=!ativoNoDia;
                    if(!baseline && !novoIntervalo && medicao==bytes && minuto==ultimaMedicao.UtcDateTime.Ticks/TimeSpan.TicksPerMinute && parcial==incompleta)return;
                    string hora=Hora(agora);
                    if(novoIntervalo){
                        if(dia.intervalos.Count>0)Nota("A coleta deste dia contém intervalos separados.");
                        dia.intervalos.Add(new IntervaloPico{inicio=hora,fim=hora});ativoNoDia=true;
                    }
                    int indice=dia.intervalos.Count-1;
                    var ponto=new PontoPico{hora=hora,bytes=bytes,intervalo=indice};
                    MinutoPico m=dia.minutos.LastOrDefault();
                    if(m==null || m.minuto!=minuto || m.ultimo.intervalo!=indice){
                        m=new MinutoPico{minuto=minuto,primeiro=ponto,minimo=ponto,maximo=ponto,ultimo=ponto};dia.minutos.Add(m);
                    }else{if(bytes<m.minimo.bytes)m.minimo=ponto;if(bytes>m.maximo.bytes)m.maximo=ponto;m.ultimo=ponto;}
                    if(!dia.pico.HasValue||bytes>dia.pico.Value){dia.pico=bytes;dia.horaPico=hora;}
                    dia.intervalos[indice].fim=hora;
                    medicao=bytes;ultimaMedicao=agora;pronto=true;parcial=incompleta;
                    mensagem=aviso;
                    if(incompleta && !String.IsNullOrEmpty(aviso))Nota(aviso);
                    sujo=true;
                }
            }
            internal DiaPico Consultar(string data){
                lock(dados){
                    ArquivoDiaPico d=(dia!=null&&dia.data==data)?dia:LerDia(data);
                    var pontos=new List<PontoPico>();
                    foreach(var m in d.minutos){
                        var valores=new[]{m.primeiro,m.minimo,m.maximo,m.ultimo}.OrderBy(x=>DateTimeOffset.Parse(x.hora,CultureInfo.InvariantCulture));
                        foreach(var v in valores){
                            var ant=pontos.Count==0?null:pontos[pontos.Count-1];
                            if(ant==null||ant.hora!=v.hora||ant.bytes!=v.bytes||ant.intervalo!=v.intervalo)pontos.Add(v);
                        }
                    }
                    var dias=new SortedSet<string>(StringComparer.Ordinal);
                    if(Directory.Exists(local))foreach(var f in Directory.EnumerateFiles(local,"????-??-??.json.gz")){
                        string n=Path.GetFileName(f);if(n.Length==18)dias.Add(n.Substring(0,10));
                    }
                    if(dia!=null && dia.minutos.Count>0)dias.Add(dia.data);
                    return new DiaPico{data=data,monitorado=Config.ativo,parcial=d.avisos.Count>0,picoBytes=d.pico,horaPico=d.horaPico,
                        ultimoBytes=d.minutos.Count==0?(long?)null:d.minutos[d.minutos.Count-1].ultimo.bytes,
                        pontos=pontos.ToArray(),avisos=d.avisos.ToArray(),dias=dias.Reverse().ToArray(),
                        intervalos=d.intervalos.Select(i=>new IntervaloPico{inicio=i.inicio,fim=i.fim}).ToArray()};
                }
            }
            sealed class Alteracao {public int geracao;public string caminho,anterior;public bool mudanca;}
            void Enfileirar(int versao,string caminho,string anterior,bool mudanca){
                if(parar || versao!=Thread.VolatileRead(ref geracao))return;
                if(Interlocked.Increment(ref pendentes)>LimiteFila){
                    Interlocked.Decrement(ref pendentes);Interlocked.Exchange(ref falha,1);
                }else fila.Enqueue(new Alteracao{geracao=versao,caminho=caminho,anterior=anterior,mudanca=mudanca});
                sinal.Set();
            }
            void FecharWatcher(){
                Interlocked.Increment(ref geracao);
                if(watcher!=null){watcher.Dispose();watcher=null;}
            }
            void AbrirWatcher(string path){
                int versao=Interlocked.Increment(ref geracao);
                var w=new FileSystemWatcher(path){IncludeSubdirectories=true,InternalBufferSize=32768,
                    NotifyFilter=NotifyFilters.FileName|NotifyFilters.DirectoryName|NotifyFilters.Size|NotifyFilters.LastWrite};
                try{
                    w.Created+=(s,e)=>Enfileirar(versao,e.FullPath,null,false);
                    w.Changed+=(s,e)=>Enfileirar(versao,e.FullPath,null,true);
                    w.Deleted+=(s,e)=>Enfileirar(versao,e.FullPath,null,false);
                    w.Renamed+=(s,e)=>Enfileirar(versao,e.FullPath,e.OldFullPath,false);
                    w.Error+=(s,e)=>{if(versao==Thread.VolatileRead(ref geracao)){Interlocked.Exchange(ref falha,1);sinal.Set();}};
                    w.EnableRaisingEvents=true;watcher=w;
                }catch{w.Dispose();throw;}
            }
            void Esquecer(string p){
                long anterior;
                if(arquivos.TryGetValue(p,out anterior)){bytes-=anterior;arquivos.Remove(p);}
                if(!pastas.Remove(p))return;
                string prefixo=p+"\\";
                foreach(var f in arquivos.Keys.Where(x=>x.StartsWith(prefixo,StringComparison.Ordinal)).ToArray()){bytes-=arquivos[f];arquivos.Remove(f);}
                pastas.RemoveWhere(x=>x.StartsWith(prefixo,StringComparison.Ordinal));
            }
            bool enumeracaoParcial;
            void Registrar(FileInfo f){
                long anterior;bool existe=arquivos.TryGetValue(f.FullName,out anterior);
                if(!existe && arquivos.Count+pastas.Count>=LimiteNomes){enumeracaoParcial=true;return;}
                long tamanho=f.Length;
                bytes=checked(bytes+tamanho-anterior);arquivos[f.FullName]=tamanho;
            }
            void Inventariar(string dir){
                var pilha=new Stack<string>();pilha.Push(dir);
                while(pilha.Count>0 && !parar){
                    string p=pilha.Pop();
                    if(arquivos.Count+pastas.Count>=LimiteNomes){enumeracaoParcial=true;return;}
                    try{
                        if(!PastaRegular(p)||Dentro(p,ignorar))continue;
                        pastas.Add(p);
                        foreach(FileSystemInfo entry in new DirectoryInfo(p).EnumerateFileSystemInfos()){
                            if(parar)return;
                            if((entry.Attributes&FileAttributes.ReparsePoint)!=0 || Dentro(entry.FullName,ignorar))continue;
                            if((entry.Attributes&FileAttributes.Directory)!=0)pilha.Push(entry.FullName);
                            else try{Registrar((FileInfo)entry);}catch(FileNotFoundException){}catch(DirectoryNotFoundException){}
                            if(arquivos.Count+pastas.Count>=LimiteNomes){enumeracaoParcial=true;return;}
                        }
                    }catch(FileNotFoundException){}catch(DirectoryNotFoundException){}
                    catch(UnauthorizedAccessException){enumeracaoParcial=true;}catch(IOException){enumeracaoParcial=true;}
                }
            }
            void Aplicar(string p,bool soMudanca){
                if(!Dentro(p,raiz)||Dentro(p,ignorar))return;
                try{
                    // Never count a descendant through a reparse point introduced while monitoring.
                    if(!PastaRegular(Path.GetDirectoryName(p))){Esquecer(p);return;}
                    FileAttributes a=File.GetAttributes(p);
                    if((a&FileAttributes.ReparsePoint)!=0){Esquecer(p);return;}
                    if((a&FileAttributes.Directory)==0){
                        if(pastas.Contains(p))Esquecer(p);
                        Registrar(new FileInfo(p));
                    }else if(!soMudanca || !pastas.Contains(p)){
                        Esquecer(p);Inventariar(p);
                    }
                }catch(FileNotFoundException){Esquecer(p);}catch(DirectoryNotFoundException){Esquecer(p);}
                catch(UnauthorizedAccessException){enumeracaoParcial=true;}catch(IOException){enumeracaoParcial=true;}
            }
            void NomeAnterior(Alteracao evento,Dictionary<string,bool> sujos){
                string antigo=evento.anterior;
                if(antigo==null)return;
                if(!String.Equals(antigo,evento.caminho,StringComparison.OrdinalIgnoreCase)){
                    sujos[antigo]=false;
                    return;
                }
                // On case-insensitive NTFS, a stat of the old spelling also finds the new name.
                // Drop the old spelling before re-reading the subtree with its current name.
                if(pastas.Contains(antigo) || Directory.Exists(evento.caminho)){
                    string prefixo=antigo+"\\";
                    foreach(string nome in sujos.Keys.Where(p=>p.StartsWith(prefixo,StringComparison.Ordinal)).ToArray())
                        sujos.Remove(nome);
                }
                sujos.Remove(antigo);
                Esquecer(antigo);
            }
            void Rodar(){
                var relogio=System.Diagnostics.Stopwatch.StartNew();
                long rever=0, conferir=0, gravar=0;bool existencia=false, lacuna=false;
                ulong identidade=0;
                try{
                    while(!parar){
                        try{
                            long agora=relogio.ElapsedMilliseconds;
                            if(Interlocked.Exchange(ref falha,0)!=0){
                                lacuna=true;FecharWatcher();conferir=0;rever=0;
                                lock(dados){Nota("Houve perda de eventos. O tamanho foi reconciliado e um pico breve pode ter escapado.");ativoNoDia=false;}
                            }
                            if(agora>=conferir){
                                string p=Resolver(Config);
                                if(p==null)throw new IOException("Volume desconectado. Aguardando o volume original.");
                                bool presente=PastaRegular(p);
                                ulong atual=presente?IdentidadePasta(p):0;
                                if(!String.Equals(p,raiz,StringComparison.Ordinal) || presente!=existencia || atual!=identidade || (presente && watcher==null)){
                                    if(existencia && presente && atual!=identidade){
                                        lock(dados){Nota("A pasta foi substituída durante a coleta.");ativoNoDia=false;}
                                    }
                                    FecharWatcher();
                                    lock(dados){raiz=p;}
                                    existencia=presente;identidade=atual;rever=0;
                                    if(presente)AbrirWatcher(p);
                                }
                                conferir=agora+1000;
                            }
                            bool baseline=agora>=rever;
                            if(baseline){
                                bytes=0;arquivos.Clear();pastas.Clear();enumeracaoParcial=false;
                                if(existencia)Inventariar(raiz);
                                if(parar)break;
                                // Notifications were already armed. Re-stat touched names before publishing.
                                rever=relogio.ElapsedMilliseconds+120000;
                            }
                            var sujos=new Dictionary<string,bool>(StringComparer.Ordinal);
                            Alteracao ev;
                            for(int n=0;n<LimiteFila && fila.TryDequeue(out ev);n++){
                                Interlocked.Decrement(ref pendentes);
                                if(ev.geracao!=Thread.VolatileRead(ref geracao))continue;
                                NomeAnterior(ev,sujos);
                                bool soMudanca;
                                sujos[ev.caminho]=ev.mudanca && (!sujos.TryGetValue(ev.caminho,out soMudanca)||soMudanca);
                            }
                            if(existencia)foreach(var item in sujos){if(parar)break;Aplicar(item.Key,item.Value);}
                            if(parar)break;
                            if(baseline && !String.Equals(raiz,Resolver(Config),StringComparison.OrdinalIgnoreCase))throw new IOException("O volume mudou durante a leitura.");
                            string msg=enumeracaoParcial?"Parte da pasta ficou inacessível ou o limite de nomes foi atingido.":
                                lacuna?"A coleta teve uma lacuna; os tamanhos atuais foram reconciliados.":
                                existencia?"Observando alterações de tamanho.":"Pasta ausente no volume. Aguardando a recriação.";
                            Amostra(enumeracaoParcial||lacuna,msg,baseline);
                            if(baseline)lacuna=false;
                            if(agora>=gravar){Salvar();gravar=agora+5000;}
                        }catch(Exception e){
                            FecharWatcher();existencia=false;conferir=0;rever=0;
                            lock(dados){pronto=false;medicao=null;parcial=true;mensagem=e.Message;Nota(e.Message);ativoNoDia=false;}
                            sinal.WaitOne(1000);
                        }
                        if(!parar)sinal.WaitOne(175);
                    }
                }finally{
                    FecharWatcher();Salvar();arquivos.Clear();pastas.Clear();bytes=0;
                    Alteracao ignorada;while(fila.TryDequeue(out ignorada))Interlocked.Decrement(ref pendentes);
                }
            }
        }
    }
}
