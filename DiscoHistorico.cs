namespace Estrato {
    using System;
    using System.IO;
    using System.Text;
    using System.Linq;
    using System.Threading;
    using System.Globalization;
    using System.Collections.Generic;
    using System.Runtime.InteropServices;
    using System.Security.AccessControl;
    using System.Security.Principal;
    using Microsoft.Win32.SafeHandles;

    // The SQLite library ships with Windows 10/11. All paths and selector values
    // are bound parameters. There is no SQL or filesystem path API on the wire.
    internal sealed class BancoDisco : IDisposable {
        const string Lib = "winsqlite3.dll";
        IntPtr db;
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)] static extern int sqlite3_open16(string path, out IntPtr db);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_close_v2(IntPtr db);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_errmsg16(IntPtr db);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_busy_timeout(IntPtr db,int ms);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern long sqlite3_last_insert_rowid(IntPtr db);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_changes(IntPtr db);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Ansi)] static extern int sqlite3_exec(IntPtr db,string sql,IntPtr fn,IntPtr arg,IntPtr msg);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)] static extern int sqlite3_prepare16_v2(IntPtr db,string sql,int bytes,out IntPtr stmt,IntPtr tail);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr stmt);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_reset(IntPtr stmt);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr stmt);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_int64(IntPtr stmt,int i,long v);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl, CharSet=CharSet.Unicode)] static extern int sqlite3_bind_text16(IntPtr stmt,int i,string v,int length,IntPtr transient);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern long sqlite3_column_int64(IntPtr stmt,int i);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text16(IntPtr stmt,int i);
        [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_type(IntPtr stmt,int i);

        public BancoDisco(string path) {
            try { Check(sqlite3_open16(path,out db));Check(sqlite3_busy_timeout(db,6000)); }
            catch { Dispose();throw; }
        }
        public void Exec(string sql) { Check(sqlite3_exec(db,sql,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero)); }
        internal void Check(int status) {
            if(status!=0) throw new IOException("Histórico SQLite ("+status+"): "+(db==IntPtr.Zero?"falha ao abrir o arquivo":Marshal.PtrToStringUni(sqlite3_errmsg16(db))));
        }
        public long UltimoId {get {return sqlite3_last_insert_rowid(db);}}
        public bool Alterou {get {return sqlite3_changes(db)>0;}}
        public Comando Sql(string sql,params object[] args) { return new Comando(this,sql,args); }
        public void Dispose(){if(db!=IntPtr.Zero){sqlite3_close_v2(db);db=IntPtr.Zero;}}
        internal sealed class Comando : IDisposable {
            BancoDisco banco; IntPtr stmt;
            internal Comando(BancoDisco b,string query,object[] args) {
                banco=b;
                try { b.Check(sqlite3_prepare16_v2(b.db,query,-1,out stmt,IntPtr.Zero));Vincular(args); }
                catch { Dispose();throw; }
            }
            void Vincular(object[] args) {
                for(int i=0;i<args.Length;i++) {
                    string s=args[i] as string;
                    banco.Check(s!=null ? sqlite3_bind_text16(stmt,i+1,s,-1,new IntPtr(-1)) : sqlite3_bind_int64(stmt,i+1,Convert.ToInt64(args[i],CultureInfo.InvariantCulture)));
                }
            }
            public void Executar(params object[] args) {
                banco.Check(sqlite3_reset(stmt));Vincular(args);
                int rc=sqlite3_step(stmt);if(rc!=101)banco.Check(rc);
            }
            public long Escalar(params object[] args) {
                banco.Check(sqlite3_reset(stmt));Vincular(args);
                if(!Proximo())throw new InvalidDataException("Pasta ausente do catálogo.");
                return Numero(0);
            }
            public bool Proximo() {int rc=sqlite3_step(stmt);if(rc==100)return true;if(rc!=101)banco.Check(rc);return false;}
            public string Texto(int i){return Marshal.PtrToStringUni(sqlite3_column_text16(stmt,i));}
            public long Numero(int i){return sqlite3_column_int64(stmt,i);}
            public bool Nulo(int i){return sqlite3_column_type(stmt,i)==5;}
            public void Dispose(){if(stmt!=IntPtr.Zero){sqlite3_finalize(stmt);stmt=IntPtr.Zero;}}
        }
    }

    public sealed class DiscoHistorico : IDisposable {
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool GetVolumeNameForVolumeMountPointW(string root,StringBuilder name,int size);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr sa,uint how,uint flags,IntPtr template);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder target,uint size,uint flags);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetFileInformationByHandleEx(SafeFileHandle h,int tipo,IntPtr buffer,uint bytes);
        const uint BufferTam=65536;
        const long RaizId=1;
        static readonly CultureInfo Cultura=CultureInfo.InvariantCulture;
        static readonly StringComparison CI=StringComparison.OrdinalIgnoreCase;
        readonly object sync=new object(), controle=new object();
        readonly Dictionary<string,Vol> cadastro=new Dictionary<string,Vol>();
        readonly Dictionary<string,string> falhas=new Dictionary<string,string>();
        readonly Dictionary<string,DateTime> novatentativa=new Dictionary<string,DateTime>();
        readonly HashSet<string> pedidos=new HashSet<string>();
        readonly AutoResetEvent sinal=new AutoResetEvent(false);
        readonly Thread worker;
        readonly string deposito,baseExcluida,raizTeste;
        readonly Func<DateTimeOffset> agora;
        volatile bool fim;
        Trabalho atual;

        internal sealed class Vol {
            public string Id,Nome,Raiz,Fisico; public bool Ativo,Online;public long Capacidade,Livre;
        }
        sealed class Trabalho {
            public Vol V; public DateTimeOffset Inicio; public long Bytes,Arquivos,Pastas;
            public readonly Dictionary<int,Grupo> Grupos=new Dictionary<int,Grupo>();
            public bool Lendo;
            public volatile bool Cancelado;
        }
        sealed class Grupo { public int Id; public string Nome; public long Bytes; }
        sealed class No {
            public string Nome; public int Pai,Grupo; public long Id,Direto,Arquivos,Total,Erros,ErrosTotal;
            public bool Ignorado;
        }
        struct Chave : IEquatable<Chave> {
            public long Pai;public string Nome;
            public Chave(long p,string n){Pai=p;Nome=n;}
            public bool Equals(Chave b){return Pai==b.Pai && String.Equals(Nome,b.Nome,StringComparison.Ordinal);}
            public override bool Equals(object v){return v is Chave && Equals((Chave)v);}
            public override int GetHashCode(){return Pai.GetHashCode()*397 ^ Nome.GetHashCode();}
        }
        sealed class Anterior {
            public long Id,Direto,Arquivos,Total,Erros,ErrosTotal;
            public bool Visto;
            public bool Igual(No n) {return Direto==n.Direto && Arquivos==n.Arquivos && Total==n.Total && Erros==n.Erros && ErrosTotal==n.ErrosTotal;}
        }
        static string Dia(DateTimeOffset t){return t.ToString("yyyy-MM-dd",Cultura);}
        static string CaminhoNormal(string path){return Path.GetFullPath(path).TrimEnd('\\');}
        static bool Dentro(string path,string parent){return path.Equals(parent,CI) || path.StartsWith(parent+"\\",CI);}
        static void Privado(string path) {
            var acl=new DirectorySecurity();acl.SetAccessRuleProtection(true,false);
            using(var who=WindowsIdentity.GetCurrent())foreach(var sid in new[]{who.User,new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid,null)})
                acl.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.FullControl,InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
            if(!Directory.Exists(path))Directory.CreateDirectory(path,acl);
            if((File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0)throw new IOException("O armazenamento local redireciona para outro diretório.");
            Directory.SetAccessControl(path,acl);
        }
        public DiscoHistorico(string armazenamento,string raizDeTeste) : this(armazenamento,raizDeTeste,()=>DateTimeOffset.Now,false) { }
        // Simulation of dates is solely available to the isolated integration fixture.
        public DiscoHistorico(string armazenamento,string raizDeTeste,Func<DateTimeOffset> relogio) : this(armazenamento,raizDeTeste,relogio,true) { }
        DiscoHistorico(string armazenamento,string raizDeTeste,Func<DateTimeOffset> relogio,bool exigeTeste) {
            deposito=CaminhoNormal(armazenamento);agora=relogio;
            raizTeste=String.IsNullOrEmpty(raizDeTeste)?null:CaminhoNormal(raizDeTeste);
            if(raizTeste!=null){
                var area=new DirectoryInfo(raizTeste).Parent;
                bool temporaria=area!=null && area.Parent!=null &&
                    (area.Parent.FullName.TrimEnd('\\').Equals(CaminhoNormal(Path.GetTempPath()),CI) ||
                     (area.Parent.Name.Equals(".temporarios",CI) && area.Parent.Parent!=null && area.Parent.Parent.Name.Equals("qa",CI)));
                if(!temporaria ||
                    !area.Name.StartsWith("estrato-teste-",CI) || !Dentro(deposito,area.FullName) || Dentro(deposito,raizTeste) || Dentro(raizTeste,deposito))
                    throw new ArgumentException("Teste de disco requer duas áreas separadas dentro da pasta temporária do teste.");
            } else if(exigeTeste) throw new ArgumentException("Relógio de teste requer um volume virtual temporário.");
            var parent=Directory.GetParent(deposito);
            baseExcluida=parent!=null && parent.Parent!=null && parent.Parent.Name.Equals("dados-locais",CI)?parent.Parent.FullName:deposito;
            Privado(deposito);
            using(var db=new BancoDisco(Path.Combine(deposito,"volumes.sqlite3"))) {
                db.Exec("PRAGMA journal_mode=WAL;CREATE TABLE IF NOT EXISTS volumes(id TEXT PRIMARY KEY, nome TEXT NOT NULL, raiz TEXT NOT NULL, ativo INTEGER NOT NULL);"+
                    "CREATE TABLE IF NOT EXISTS adiamentos(id TEXT PRIMARY KEY, ate TEXT NOT NULL)");
                using(var cmd=db.Sql("SELECT id,nome,raiz,ativo FROM volumes"))while(cmd.Proximo()){
                    var v=new Vol{Id=cmd.Texto(0),Nome=cmd.Texto(1),Raiz=cmd.Texto(2),Ativo=cmd.Numero(3)!=0};
                    if(IdValido(v.Id))cadastro[v.Id]=v;
                }
                using(var q=db.Sql("SELECT id,ate FROM adiamentos"))while(q.Proximo()){
                    DateTime ate;
                    // An interruption never postpones beyond tomorrow. A later date means
                    // that the clock was set back, so the daily photo resumes.
                    if(cadastro.ContainsKey(q.Texto(0)) && DateTime.TryParseExact(q.Texto(1),"yyyy-MM-dd",Cultura,DateTimeStyles.AssumeLocal,out ate) &&
                        ate>DateTime.Now && ate<=DateTime.Today.AddDays(1))novatentativa[q.Texto(0)]=ate.ToUniversalTime();
                }
            }
            worker=new Thread(Executar){IsBackground=true,Name="Estrato: fotografias diárias",Priority=ThreadPriority.BelowNormal};worker.Start();
        }
        bool IdValido(string id) {
            Guid g;return (raizTeste!=null && id=="teste") || (id!=null && id.StartsWith("vol-",StringComparison.Ordinal) && Guid.TryParseExact(id.Substring(4),"N",out g));
        }
        List<Vol> Montados() {
            var list=new List<Vol>();
            if(raizTeste!=null){
                if(Directory.Exists(raizTeste))list.Add(new Vol{Id="teste",Nome="Volume de teste",Raiz=raizTeste+"\\",Fisico=@"\\?\"+raizTeste,Online=true});
                return list;
            }
            foreach(var drive in DriveInfo.GetDrives()){
                try {
                    if(drive.DriveType!=DriveType.Fixed && drive.DriveType!=DriveType.Removable)continue;
                    if(!drive.IsReady)continue;
                    var guid=new StringBuilder(64);Guid g;
                    if(!GetVolumeNameForVolumeMountPointW(drive.Name,guid,guid.Capacity))continue;
                    string physical=guid.ToString();
                    if(!physical.StartsWith(@"\\?\Volume{",CI) || !Guid.TryParse(physical.Substring(10).TrimEnd('\\'),out g))continue;
                    var volume=new Vol{Id="vol-"+g.ToString("N"),Nome=String.IsNullOrWhiteSpace(drive.VolumeLabel)?"Disco local":drive.VolumeLabel,
                        Raiz=drive.Name,Fisico=physical.TrimEnd('\\'),Online=true,Capacidade=drive.TotalSize,Livre=drive.TotalFreeSpace};
                    if(!list.Any(x=>x.Id==volume.Id))list.Add(volume);
                }catch(IOException){}catch(UnauthorizedAccessException){}catch(System.Security.SecurityException){}
            }
            return list;
        }
        List<Vol> Volumes() {
            var on=Montados();
            lock(sync){
                foreach(var v in on){Vol old;if(cadastro.TryGetValue(v.Id,out old))v.Ativo=old.Ativo;}
                on.AddRange(cadastro.Values.Where(v=>!on.Any(o=>o.Id==v.Id)).Select(v=>new Vol{Id=v.Id,Nome=v.Nome,Raiz=v.Raiz,Ativo=v.Ativo}));
            }
            return on.OrderBy(v=>v.Raiz,StringComparer.OrdinalIgnoreCase).ToList();
        }
        Vol Volume(string id,bool online){
            if(!IdValido(id))throw new ErroApi(400,"Identidade de volume inválida.");
            var v=Volumes().FirstOrDefault(x=>x.Id==id);
            if(v==null)throw new ErroApi(404,"Volume desconhecido.");
            if(online && !v.Online)throw new ErroApi(409,"O volume está desconectado.");
            return v;
        }
        string ArquivoBanco(string id){return Path.Combine(deposito,id+".sqlite3");}
        BancoDisco AbrirLeitura(string id){
            string path=ArquivoBanco(id);if(!File.Exists(path))throw new ErroApi(404,"O volume ainda não tem fotografia.");
            return new BancoDisco(path);
        }
        static void Esquema(BancoDisco db) {
            db.Exec("PRAGMA journal_mode=WAL;PRAGMA synchronous=FULL;"+
                "CREATE TABLE IF NOT EXISTS fotos(dia TEXT PRIMARY KEY, inicio TEXT NOT NULL, fim TEXT NOT NULL, arquivos INTEGER, pastas INTEGER, erros INTEGER);"+
                "CREATE TABLE IF NOT EXISTS pastas(id INTEGER PRIMARY KEY,pai INTEGER NOT NULL,nome TEXT NOT NULL,UNIQUE(pai,nome));"+
                "CREATE INDEX IF NOT EXISTS nome_pasta ON pastas(nome COLLATE NOCASE);"+
                "CREATE TABLE IF NOT EXISTS medidas(pasta INTEGER NOT NULL,de TEXT NOT NULL,ate TEXT,direto INTEGER,arquivos INTEGER,total INTEGER,erros INTEGER,erros_total INTEGER,PRIMARY KEY(pasta,de)) WITHOUT ROWID;"+
                "CREATE UNIQUE INDEX IF NOT EXISTS intervalo_aberto ON medidas(pasta) WHERE ate IS NULL;");
        }
        static string[] Datas(BancoDisco db){
            var dias=new List<string>();using(var q=db.Sql("SELECT dia FROM fotos ORDER BY dia"))while(q.Proximo())dias.Add(q.Texto(0));return dias.ToArray();
        }
        string[] DatasExistentes(string id) {
            if(!File.Exists(ArquivoBanco(id)))return new string[0];
            using(var db=AbrirLeitura(id)){
                using(var s=db.Sql("SELECT 1 FROM sqlite_master WHERE type='table' AND name='fotos'"))
                    if(!s.Proximo())return new string[0];
                return Datas(db);
            }
        }
        public object Estado(){
            var vs=new List<object>();
            foreach(var v in Volumes()){
                string falha;lock(sync)falhas.TryGetValue(v.Id,out falha);
                string[] dias;
                try {dias=DatasExistentes(v.Id);}catch(IOException e){dias=new string[0];falha=e.Message;}
                vs.Add(new {id=v.Id,nome=v.Nome,raiz=v.Raiz,monitorado=v.Ativo,disponivel=v.Online,capacidade=v.Capacidade,livre=v.Livre,datas=dias,erro=falha});
            }
            lock(sync){
                var a=atual;
                return new {volumes=vs,captura=a==null || !a.Lendo?null:new {volume=a.V.Id,inicio=a.Inicio.ToString("o"),
                    bytes=Interlocked.Read(ref a.Bytes),arquivos=Interlocked.Read(ref a.Arquivos),pastas=Interlocked.Read(ref a.Pastas),
                    itens=a.Grupos.Values.OrderByDescending(g=>g.Bytes).ThenBy(g=>g.Id).Take(32)
                        .Select(g=>new {id="scan-"+g.Id.ToString(Cultura),nome=g.Nome,bytes=g.Bytes}).ToArray()}};
            }
        }
        void Registrar(Vol v,bool ativo) {
            using(var db=new BancoDisco(Path.Combine(deposito,"volumes.sqlite3")))
            using(var q=db.Sql("INSERT OR REPLACE INTO volumes(id,nome,raiz,ativo) VALUES(?,?,?,?)"))q.Executar(v.Id,v.Nome,v.Raiz,ativo?1:0);
            var registrado=new Vol{Id=v.Id,Nome=v.Nome,Raiz=v.Raiz,Ativo=ativo};
            lock(sync)cadastro[v.Id]=registrado;
        }
        // Keeps the postponed day across restarts of the tray. Null resumes the daily photo.
        void Adiar(string id,DateTime? ate){
            using(var db=new BancoDisco(Path.Combine(deposito,"volumes.sqlite3"))){
                if(ate==null)using(var q=db.Sql("DELETE FROM adiamentos WHERE id=?"))q.Executar(id);
                else using(var q=db.Sql("INSERT OR REPLACE INTO adiamentos(id,ate) VALUES(?,?)"))q.Executar(id,ate.Value.ToString("yyyy-MM-dd",Cultura));
            }
        }
        public void Monitorar(string id,bool ativo){
            lock(controle){
                var v=Volume(id,ativo);
                Registrar(v,ativo);
                if(ativo)Adiar(id,null);
                lock(sync){
                    if(ativo){novatentativa.Remove(id);falhas.Remove(id);}
                    else{pedidos.Remove(id);if(atual!=null && atual.V.Id==id)atual.Cancelado=true;}
                }
                sinal.Set();
            }
        }
        public void Capturar(string id){
            lock(controle){
                Vol v=Volume(id,true);Registrar(v,v.Ativo);Adiar(id,null);
                lock(sync){pedidos.Add(id);novatentativa.Remove(id);}
                sinal.Set();
            }
        }
        // Stops the reading in progress and any manual request. With daily photos active,
        // the next attempt waits until the next local day instead of restarting at once.
        public void Interromper(string id){
            lock(controle){
                Volume(id,false);
                DateTime amanha=DateTime.Today.AddDays(1);
                bool diaria;
                lock(sync){
                    pedidos.Remove(id);
                    if(atual!=null && atual.V.Id==id)atual.Cancelado=true;
                    Vol escolha;
                    diaria=cadastro.TryGetValue(id,out escolha) && escolha.Ativo;
                    if(diaria)novatentativa[id]=amanha.ToUniversalTime();
                }
                sinal.Set();
                if(diaria)Adiar(id,amanha);
            }
        }
        void Executar(){
            while(!fim){
                try{
                    foreach(var v in Volumes()){
                        if(fim)break;
                        Trabalho t=null;
                        lock(sync){
                            bool pedido=pedidos.Remove(v.Id);DateTime retomar;
                            Vol escolha;bool ativo=cadastro.TryGetValue(v.Id,out escolha)&&escolha.Ativo;
                            if(v.Online && (pedido || ativo) && (!novatentativa.TryGetValue(v.Id,out retomar)||retomar<=DateTime.UtcNow)){
                                t=new Trabalho{V=v,Inicio=agora()};
                                atual=t;
                            }
                        }
                        if(t==null)continue;
                        try{
                            var dias=DatasExistentes(v.Id);
                            string dia=Dia(t.Inicio);
                            if(dias.Length>0 && String.CompareOrdinal(dias[dias.Length-1],dia)>=0)continue;
                            Checar(t);
                            lock(sync)t.Lendo=true;
                            var tree=LerVolume(t);
                            Checar(t);
                            if(!Montados().Any(m=>m.Id==v.Id))throw new IOException("O volume foi desconectado durante a leitura.");
                            Gravar(t,tree);
                            lock(sync){falhas.Remove(v.Id);novatentativa.Remove(v.Id);}
                        }catch(OperationCanceledException){}
                        catch(Exception e){lock(sync){falhas[v.Id]=e.Message;novatentativa[v.Id]=DateTime.UtcNow.AddMinutes(5);}}
                        finally{lock(sync){if(atual==t)atual=null;}}
                    }
                }catch(Exception e){lock(sync){foreach(var v in cadastro.Values.Where(k=>k.Ativo))falhas[v.Id]=e.Message;}}
                if(!fim)sinal.WaitOne(30000);
            }
        }
        void Checar(Trabalho t){if(fim || t.Cancelado)throw new OperationCanceledException();}
        static string NomeRelativo(List<No> nos,int idx){
            var parts=new Stack<string>();for(int i=idx;i>0;i=nos[i].Pai)parts.Push(nos[i].Nome);
            return String.Join("\\",parts.ToArray());
        }
        SafeFileHandle AbrirPasta(Vol v,string relativo) {
            string esperado=v.Fisico+(relativo.Length>0?"\\"+relativo:"");
            string aberto=esperado+(relativo.Length==0 && raizTeste==null?"\\":"");
            // OPEN_REPARSE_POINT inspects the leaf. The final physical path check also
            // rejects a junction inserted in an ancestor after it was enumerated.
            var h=CreateFileW(aberto,0x81,7,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
            try {
                if(h.IsInvalid)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                var attrs=Marshal.AllocHGlobal(8);
                try{
                    if(!GetFileInformationByHandleEx(h,9,attrs,8))throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                    int a=Marshal.ReadInt32(attrs);
                    if((a&0x410)!=0x10)throw new IOException("Pasta redirecionada ou substituída.");
                }finally{Marshal.FreeHGlobal(attrs);}
                var nome=new StringBuilder(512);
                uint flags=raizTeste!=null?0u:1u;
                uint n=GetFinalPathNameByHandleW(h,nome,(uint)nome.Capacity,flags);
                if(n>=(uint)nome.Capacity && n<32768){nome.Capacity=(int)n+1;n=GetFinalPathNameByHandleW(h,nome,(uint)nome.Capacity,flags);}
                if(n==0 || n>=nome.Capacity || !nome.ToString().TrimEnd('\\').Equals(esperado,CI))throw new IOException("Identidade física da pasta divergente.");
                return h;
            }catch{h.Dispose();throw;}
        }
        List<No> LerVolume(Trabalho t){
            var nos=new List<No>{new No{Pai=-1,Nome=""}};
            IntPtr buf=Marshal.AllocHGlobal((int)BufferTam);
            try{
                for(int i=0;i<nos.Count;i++){
                    Checar(t);var no=nos[i];
                    if(no.Ignorado)continue;
                    string rel=NomeRelativo(nos,i);
                    try{
                        using(var h=AbrirPasta(t.V,rel)){
                            HashSet<string> nomes=null;
                            bool primeiro=true;
                            while(true){
                                Checar(t);
                                if(!GetFileInformationByHandleEx(h,primeiro?15:14,buf,BufferTam)){
                                    int err=Marshal.GetLastWin32Error();if(err==18)break;
                                    throw new System.ComponentModel.Win32Exception(err);
                                }
                                primeiro=false;int pos=0;
                                while(true){
                                    // FILE_FULL_DIR_INFO reads the directory entries without
                                    // requesting an MFT lookup for each file's ID or short name.
                                    int next=Marshal.ReadInt32(buf,pos),attr=Marshal.ReadInt32(buf,pos+56);
                                    int len=Marshal.ReadInt32(buf,pos+60);
                                    const int InicioNome=68;
                                    if(len<2||len%2!=0||pos+InicioNome+len>BufferTam)throw new IOException("Registro de diretório inválido.");
                                    if((attr&16)!=0){
                                        string name=Marshal.PtrToStringUni(IntPtr.Add(buf,pos+InicioNome),len/2);
                                        if(name!="." && name!=".."){
                                            if(nomes==null)nomes=new HashSet<string>(StringComparer.Ordinal);
                                            string caminho=t.V.Raiz+(rel.Length==0?"":rel+"\\")+name;
                                            if(!nomes.Add(name))no.Erros++;
                                            else if(!caminho.Equals(baseExcluida,CI)){
                                                bool link=(attr&1024)!=0;
                                                nos.Add(new No{Pai=i,Nome=name,Grupo=i==0?nos.Count:no.Grupo,Ignorado=link,Erros=link?1:0});
                                            }
                                        }
                                    }else if((attr&1024)!=0)no.Erros++;
                                    else{long size=Marshal.ReadInt64(buf,pos+40);if(size<0)no.Erros++;else{no.Direto=checked(no.Direto+size);no.Arquivos++;}}
                                    if(next==0)break;
                                    if(next<InicioNome+len || pos+next>BufferTam-InicioNome)throw new IOException("Encadeamento de diretório inválido.");
                                    pos+=next;
                                }
                            }
                        }
                    }catch(Exception e){
                        if(!(e is System.ComponentModel.Win32Exception || e is IOException || e is UnauthorizedAccessException))throw;
                        if(i==0)throw new IOException("Falha ao enumerar a raiz do volume. "+e.Message,e);
                        no.Erros++;
                    }
                    Interlocked.Add(ref t.Bytes,no.Direto);Interlocked.Add(ref t.Arquivos,no.Arquivos);Interlocked.Increment(ref t.Pastas);
                    if(no.Direto>0)lock(sync){
                        Grupo grupo;
                        if(!t.Grupos.TryGetValue(no.Grupo,out grupo)){
                            grupo=new Grupo{Id=no.Grupo,Nome=no.Grupo==0?"Arquivos nesta pasta":nos[no.Grupo].Nome};
                            t.Grupos.Add(no.Grupo,grupo);
                        }
                        grupo.Bytes+=no.Direto;
                    }
                }
            }finally{Marshal.FreeHGlobal(buf);}
            for(int i=nos.Count-1;i>=0;i--){
                var n=nos[i];n.Total=checked(n.Total+n.Direto);n.ErrosTotal+=n.Erros;
                if(n.Pai>=0){var pai=nos[n.Pai];pai.Total=checked(pai.Total+n.Total);pai.ErrosTotal+=n.ErrosTotal;}
            }
            return nos;
        }
        void Gravar(Trabalho t,List<No> nos){
            using(var db=new BancoDisco(ArquivoBanco(t.V.Id))){
                Esquema(db);db.Exec("BEGIN IMMEDIATE");
                try{
                    string dia=Dia(t.Inicio);
                    using(var outra=db.Sql("SELECT 1 FROM fotos WHERE dia>=? LIMIT 1",dia)){
                        if(outra.Proximo()){db.Exec("ROLLBACK");return;}
                    }
                    var anteriores=new Dictionary<Chave,Anterior>();
                    using(var q=db.Sql("SELECT p.id,p.pai,p.nome,m.total,m.direto,m.arquivos,m.erros,m.erros_total "+
                        "FROM medidas m JOIN pastas p ON p.id=m.pasta WHERE m.ate IS NULL"))
                        while(q.Proximo())anteriores.Add(new Chave(q.Numero(1),q.Texto(2)),new Anterior{Id=q.Numero(0),Total=q.Numero(3),Direto=q.Numero(4),Arquivos=q.Numero(5),Erros=q.Numero(6),ErrosTotal=q.Numero(7)});
                    using(var ins=db.Sql("INSERT OR IGNORE INTO pastas(pai,nome) VALUES(?,?)"))
                    using(var idExistente=db.Sql("SELECT id FROM pastas WHERE pai=? AND nome=?"))
                    using(var close=db.Sql("UPDATE medidas SET ate=? WHERE pasta=? AND ate IS NULL"))
                    using(var add=db.Sql("INSERT INTO medidas(pasta,de,direto,arquivos,total,erros,erros_total) VALUES(?,?,?,?,?,?,?)")){
                        foreach(var n in nos){
                            Checar(t);
                            long pai=n.Pai<0?0:nos[n.Pai].Id;
                            Anterior a;
                            if(anteriores.TryGetValue(new Chave(pai,n.Nome),out a)){
                                n.Id=a.Id;a.Visto=true;if(a.Igual(n))continue;
                                close.Executar(dia,n.Id);
                            }else{
                                ins.Executar(pai,n.Nome);
                                n.Id=db.Alterou?db.UltimoId:idExistente.Escalar(pai,n.Nome);
                            }
                            add.Executar(n.Id,dia,n.Direto,n.Arquivos,n.Total,n.Erros,n.ErrosTotal);
                        }
                        foreach(var a in anteriores.Values){Checar(t);if(!a.Visto)close.Executar(dia,a.Id);}
                    }
                    using(var q=db.Sql("INSERT INTO fotos(dia,inicio,fim,arquivos,pastas,erros) VALUES(?,?,?,?,?,?)"))
                        q.Executar(dia,t.Inicio.ToString("o"),agora().ToString("o"),t.Arquivos,nos.Count-1,nos[0].ErrosTotal);
                    Checar(t);db.Exec("COMMIT");
                }catch{db.Exec("ROLLBACK");throw;}
            }
        }

        sealed class Pasta {
            public long Id,Pai;
            public string Nome,Relativo;
        }
        sealed class Medida {
            public long Total,Direto,Arquivos;
            public bool LocalParcial,Parcial,Presente;
            public long? Bytes {get{return Presente || !Parcial ? (long?)Total : null;}}
            public long? BytesDiretos {get{return Presente || !LocalParcial ? (long?)Direto : null;}}
        }
        public sealed class ItemMapa {
            public string id,nome,tipo;
            public long? antes,depois,delta;
            public bool parcialAntes,parcialDepois;
        }
        static long NumeroPasta(string id) {
            if(id=="raiz")return RaizId;
            long n;
            if(!Int64.TryParse(id,NumberStyles.None,Cultura,out n) || n<=RaizId || n.ToString(Cultura)!=id)
                throw new ErroApi(400,"Identidade de pasta inválida.");
            return n;
        }
        static string IdPasta(long n){return n==RaizId?"raiz":n.ToString(Cultura);}
        static Pasta Identificar(BancoDisco db,long id) {
            var partes=new Stack<string>();var pasta=new Pasta{Id=id};
            for(long atual=id;atual>0;){
                using(var s=db.Sql("SELECT pai,nome FROM pastas WHERE id=?",atual)){
                    if(!s.Proximo())throw new ErroApi(404,"Pasta ausente do catálogo.");
                    long pai=s.Numero(0);
                    string nome=s.Texto(1);
                    if(atual==id){pasta.Pai=pai;pasta.Nome=nome;}
                    if(atual!=RaizId)partes.Push(nome);
                    if(pai>=atual)throw new InvalidDataException("Catálogo contém uma ascendência inválida.");
                    atual=pai;
                }
            }
            pasta.Relativo=String.Join("\\",partes.ToArray());
            return pasta;
        }
        static void ValidarData(string dia) {
            DateTime d;
            if(!DateTime.TryParseExact(dia,"yyyy-MM-dd",Cultura,DateTimeStyles.None,out d))
                throw new ErroApi(400,"Data inválida. Use AAAA-MM-DD.");
        }
        static void ExigirData(BancoDisco db,string dia) {
            using(var q=db.Sql("SELECT 1 FROM fotos WHERE dia=?",dia))
                if(!q.Proximo())throw new ErroApi(404,"Não há fotografia na data selecionada.");
        }
        // An absent path can be measured as zero only if its nearest visible
        // ancestor could enumerate its direct entries on that date.
        static Medida Medir(BancoDisco db,long id,string dia) {
            for(long atual=id;atual>0;){
                using(var q=db.Sql("SELECT p.pai,m.total,m.direto,m.arquivos,m.erros,m.erros_total FROM pastas p "+
                    "LEFT JOIN medidas m ON m.pasta=p.id AND m.de<=? AND (m.ate IS NULL OR m.ate>?) WHERE p.id=?",dia,dia,atual)){
                    if(!q.Proximo())throw new ErroApi(404,"Pasta ausente do catálogo.");
                    if(!q.Nulo(1)){
                        bool local=q.Numero(4)!=0;
                        if(atual!=id)return new Medida{LocalParcial=local,Parcial=local};
                        return new Medida{Presente=true,Total=q.Numero(1),Direto=q.Numero(2),Arquivos=q.Numero(3),LocalParcial=local,Parcial=q.Numero(5)!=0};
                    }
                    long pai=q.Numero(0);
                    if(pai>=atual)throw new InvalidDataException("Catálogo contém uma ascendência inválida.");
                    atual=pai;
                }
            }
            throw new InvalidDataException("Fotografia sem raiz.");
        }
        static ItemMapa Linha(string id,string nome,string tipo,long? a,long? b,bool pa,bool pb){
            return new ItemMapa{id=id,nome=nome,tipo=tipo,antes=a,depois=b,delta=pa||pb?null:b-a,parcialAntes=pa,parcialDepois=pb};
        }
        public object Comparar(string volume,string antes,string depois,string pasta,int offset,int limite,string ordem) {
            var v=Volume(volume,false);long n=NumeroPasta(pasta);
            ValidarData(antes);ValidarData(depois);
            if(String.CompareOrdinal(antes,depois)>0 || offset<0 || limite<1 || limite>1000 || (ordem!="tamanho" && ordem!="variacao"))
                throw new ErroApi(400,"Intervalo, paginação ou ordem inválidos.");
            using(var db=AbrirLeitura(volume)){
                ExigirData(db,antes);ExigirData(db,depois);
                var dir=Identificar(db,n);
                var a=Medir(db,n,antes);var b=Medir(db,n,depois);
                var itens=new List<ItemMapa>();
                using(var q=db.Sql("SELECT p.id,p.nome,a.total,a.erros_total,b.total,b.erros_total FROM pastas p "+
                    "LEFT JOIN medidas a ON a.pasta=p.id AND a.de<=? AND (a.ate IS NULL OR a.ate>?) "+
                    "LEFT JOIN medidas b ON b.pasta=p.id AND b.de<=? AND (b.ate IS NULL OR b.ate>?) "+
                    "WHERE p.pai=? AND (a.pasta IS NOT NULL OR b.pasta IS NOT NULL)",antes,antes,depois,depois,n)){
                    while(q.Proximo()){
                        bool pa=q.Nulo(2)?a.LocalParcial:q.Numero(3)>0;
                        bool pb=q.Nulo(4)?b.LocalParcial:q.Numero(5)>0;
                        long? ab=q.Nulo(2)&&pa?null:(long?)q.Numero(2);
                        long? bb=q.Nulo(4)&&pb?null:(long?)q.Numero(4);
                        itens.Add(Linha(IdPasta(q.Numero(0)),q.Texto(1),"pasta",ab,bb,pa,pb));
                    }
                }
                if(a.Arquivos>0 || b.Arquivos>0)
                    itens.Add(Linha("arquivos","Arquivos nesta pasta","arquivos",a.BytesDiretos,b.BytesDiretos,a.LocalParcial,b.LocalParcial));
                var lista=itens.OrderByDescending(x=>ordem=="variacao"?Math.Abs(x.delta??0):(x.depois??0))
                    .ThenBy(x=>x.nome,StringComparer.OrdinalIgnoreCase).ThenBy(x=>x.id,StringComparer.Ordinal);
                return new {volume=volume,antes=antes,depois=depois,pasta=IdPasta(n),pai=n==RaizId?null:IdPasta(dir.Pai),
                    nome=n==RaizId?v.Raiz:dir.Nome,caminho=v.Raiz+dir.Relativo,inicioBytes=a.Bytes,fimBytes=b.Bytes,
                    parcialAntes=a.Parcial,parcialDepois=b.Parcial,total=itens.Count,offset=offset,
                    pesoTotalTamanho=itens.Sum(x=>x.depois??0),pesoTotalVariacao=itens.Sum(x=>(decimal)Math.Abs(x.delta??0)),
                    itens=lista.Skip(offset).Take(limite).ToArray()};
            }
        }
        public object Serie(string volume,string pasta){
            var v=Volume(volume,false);
            long n=NumeroPasta(pasta);
            using(var db=AbrirLeitura(volume)){
                var dir=Identificar(db,n);
                var pontos=new List<object>();
                foreach(var data in Datas(db)){
                    var m=Medir(db,n,data);
                    pontos.Add(new {data=data,bytes=m.Bytes,parcial=m.Parcial,presente=m.Presente});
                }
                return new {volume=volume,pasta=IdPasta(n),caminho=v.Raiz+dir.Relativo,pontos=pontos};
            }
        }
        public object Buscar(string volume,string data,string nome,int limite) {
            var v=Volume(volume,false);ValidarData(data);
            nome=(nome??"").Trim();
            if(nome.Length==0 || nome.Length>255 || limite<1 || limite>100)
                throw new ErroApi(400,"Informe um nome de pasta e limite entre 1 e 100.");
            using(var db=AbrirLeitura(volume)){
                ExigirData(db,data);
                var itens=new List<object>();
                using(var q=db.Sql("SELECT p.id,p.nome,m.total,m.erros_total FROM pastas p JOIN medidas m ON m.pasta=p.id "+
                    "AND m.de<=? AND (m.ate IS NULL OR m.ate>?) WHERE p.pai<>0 AND instr(lower(p.nome),lower(?))>0 "+
                    "ORDER BY (p.nome=? COLLATE NOCASE) DESC,m.total DESC,p.id LIMIT ?",data,data,nome,nome,limite+1)){
                    while(q.Proximo()){
                        if(itens.Count==limite)return new {itens=itens,mais=true};
                        var dir=Identificar(db,q.Numero(0));
                        itens.Add(new {id=IdPasta(dir.Id),nome=dir.Nome,caminho=v.Raiz+dir.Relativo,bytes=q.Numero(2),parcial=q.Numero(3)!=0});
                    }
                }
                return new {itens=itens,mais=false};
            }
        }
        public string Localizar(string volume,string pasta){
            var v=Volume(volume,true);
            long n=NumeroPasta(pasta);
            if(n==RaizId)throw new ErroApi(400,"Escolha uma pasta de projeto dentro do volume.");
            using(var db=AbrirLeitura(volume)){
                var dir=Identificar(db,n);
                // Recheck the catalog path using a directory handle bound to the
                // mounted volume. No caller-provided path is opened.
                try{using(AbrirPasta(v,dir.Relativo)){return v.Raiz+dir.Relativo;}}
                catch(System.ComponentModel.Win32Exception){throw new ErroApi(409,"Pasta indisponível no disco atual.");}
                catch(IOException){throw new ErroApi(409,"O caminho da pasta mudou ou foi redirecionado.");}
            }
        }
        public void Dispose(){
            lock(controle){
                if(fim)return;
                lock(sync){fim=true;if(atual!=null)atual.Cancelado=true;}
                sinal.Set();
                worker.Join();
                sinal.Dispose();
            }
        }
    }
}
