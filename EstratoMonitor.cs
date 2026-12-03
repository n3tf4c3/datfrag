using System;
using System.IO;
using System.Text;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Web.Script.Serialization;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Globalization;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Estrato {
    public class Sessao {
        public string id, nome, inicio, fim;
        public bool ativa;
        public long contagem, perdidos;
        public List<string> cobertura = new List<string>();
        public List<string> avisos = new List<string>();
        public Dictionary<string,long> resumo = new Dictionary<string,long> {
            {"criado",0},{"alterado",0},{"removido",0},{"renomeado",0}
        };
    }
    public class Evento {
        public string hora, acao, caminho, anterior;
    }
    public static class Formato {
        public static string Json(object valor) { return new JavaScriptSerializer().Serialize(valor); }
        public static T Ler<T>(string json) { return new JavaScriptSerializer().Deserialize<T>(json); }
        public static string Agora() { return DateTimeOffset.Now.ToString("o", CultureInfo.InvariantCulture); }
        public static readonly Encoding Utf8 = new UTF8Encoding(false);
    }
    public class ErroApi : Exception {
        public int Codigo;
        public ErroApi(int codigo,string mensagem) : base(mensagem) { Codigo=codigo; }
    }

    public sealed class Monitor : IDisposable {
        // A fila tem tamanho fixo, o log é sequencial e a leitura dos relatórios é paginada.
        const long LimiteEventos = 500000;
        readonly object trava = new object();
        readonly string baseSessoes, prefixoBase, raizTeste;
        readonly Dictionary<string,Sessao> sessoes = new Dictionary<string,Sessao>(StringComparer.Ordinal);
        public readonly List<string> avisosLeitura = new List<string>();
        readonly List<FileSystemWatcher> observadores = new List<FileSystemWatcher>();
        BlockingCollection<Evento> fila;
        Thread gravador;
        Sessao atual;
        public Monitor(string armazenamento,string raiz) {
            baseSessoes=Path.GetFullPath(armazenamento).TrimEnd(Path.DirectorySeparatorChar);
            prefixoBase=baseSessoes+Path.DirectorySeparatorChar;
            raizTeste=raiz;
            if (!Directory.Exists(baseSessoes)) return;
            foreach(string dir in Directory.GetDirectories(baseSessoes)) {
                string id=Path.GetFileName(dir);
                Guid guid;
                if (!Guid.TryParseExact(id,"N",out guid)) continue;
                try {
                    Sessao s=Formato.Ler<Sessao>(File.ReadAllText(Manifesto(id),Formato.Utf8));
                    if(s==null || s.id!=id || s.resumo==null || s.avisos==null || s.cobertura==null) throw new InvalidDataException();
                    if(s.ativa) {
                        s.ativa=false;
                        s.avisos.Add("O monitor foi interrompido antes do encerramento. O horário final e a cobertura do último intervalo são desconhecidos.");
                        s.contagem=0;
                        foreach(string chave in s.resumo.Keys.ToArray()) s.resumo[chave]=0;
                        if(File.Exists(Log(id))) foreach(string linha in File.ReadLines(Log(id),Formato.Utf8)) {
                            try { var ev=Formato.Ler<Evento>(linha); if(ev!=null && s.resumo.ContainsKey(ev.acao)){s.resumo[ev.acao]++;s.contagem++;} }
                            catch { /* Uma linha parcial pode restar após interrupção brusca. */ }
                        }
                        Persistir(s);
                    }
                    sessoes.Add(id,s);
                } catch { avisosLeitura.Add("Não foi possível recuperar o relatório "+id+"."); }
            }
        }
        string Manifesto(string id) { return Path.Combine(baseSessoes,id,"sessao.json"); }
        string Log(string id) { return Path.Combine(baseSessoes,id,"eventos.ndjson"); }
        void Persistir(Sessao s) {
            lock(s) {
                string destino=Manifesto(s.id), temporario=destino+".tmp";
                File.WriteAllText(temporario,Formato.Json(s),Formato.Utf8);
                if(File.Exists(destino)) File.Replace(temporario,destino,null); else File.Move(temporario,destino);
            }
        }
        static void Avisar(Sessao s,string aviso) {
            lock(s) {if(!s.avisos.Contains(aviso) && s.avisos.Count<64) s.avisos.Add(aviso);}
        }
        static Sessao Copiar(Sessao s) {
            if(s==null) return null;
            lock(s) {return Formato.Ler<Sessao>(Formato.Json(s));}
        }
        public object Estado(string token) {
            lock(trava) {
                return new {versao=1,ativa=atual!=null,sessao=Copiar(atual),
                    sessoes=sessoes.Values.OrderByDescending(s=>s.inicio).Select(Copiar).ToArray(),token=token,avisos=avisosLeitura};
            }
        }
        public bool Ativa { get {lock(trava) return atual!=null;} }
        public bool ModoTeste { get { return !String.IsNullOrEmpty(raizTeste); } }
        internal static void CriarDiretorioPrivado(string caminho) {
            var acesso=new DirectorySecurity();
            acesso.SetAccessRuleProtection(true,false);
            using(var identidade=WindowsIdentity.GetCurrent()) {
                foreach(var titular in new[]{identidade.User,
                    new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),
                    new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid,null)}) {
                    acesso.AddAccessRule(new FileSystemAccessRule(titular,FileSystemRights.FullControl,
                        InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,
                        PropagationFlags.None,AccessControlType.Allow));
                }
            }
            Directory.CreateDirectory(caminho,acesso);
        }
        IEnumerable<string> Raizes(Sessao s) {
            if(!String.IsNullOrEmpty(raizTeste)) return new[]{raizTeste};
            var raizes=new List<string>();
            foreach(var disco in DriveInfo.GetDrives()) {
                try {
                    if(disco.DriveType!=DriveType.Fixed) continue;
                    if(!disco.IsReady) { Avisar(s,"Volume indisponível: "+disco.Name); continue; }
                    raizes.Add(disco.RootDirectory.FullName);
                } catch { Avisar(s,"Não foi possível inspecionar o volume "+disco.Name); }
            }
            return raizes;
        }
        bool Proprio(string caminho) {
            return caminho!=null && (caminho.Equals(baseSessoes,StringComparison.OrdinalIgnoreCase) ||
                caminho.StartsWith(prefixoBase,StringComparison.OrdinalIgnoreCase));
        }
        void Registrar(BlockingCollection<Evento> destino,Sessao s,string acao,string caminho,string anterior) {
            // Uma movimentação através da fronteira interna é apenas entrada ou saída do escopo observado.
            if(Proprio(caminho)) {
                if(anterior==null || Proprio(anterior)) return;
                caminho=anterior; anterior=null; acao="removido";
            } else if(Proprio(anterior)) { anterior=null; acao="criado"; }
            var ev=new Evento{hora=Formato.Agora(),acao=acao,caminho=caminho,anterior=anterior};
            try {
                if(!destino.TryAdd(ev)) {
                    lock(s) {s.perdidos++;}
                    Avisar(s,"A fila atingiu o limite durante um período de atividade intensa. Há eventos não registrados.");
                }
            } catch(InvalidOperationException) { /* A sessão terminou enquanto uma notificação aguardava. */ }
        }
        void Gravar(BlockingCollection<Evento> origem,Sessao s,StreamWriter escritor) {
            using(escritor) {
                try {
                    var pulso=Stopwatch.StartNew();
                    bool pendente=false;
                    while(!origem.IsCompleted) {
                        Evento ev;
                        if(origem.TryTake(out ev,250)) {
                            if(s.contagem >= LimiteEventos) {
                                lock(s) {s.perdidos++;}
                                Avisar(s,"Limite de 500.000 eventos por sessão atingido. Os eventos posteriores foram descartados.");
                            } else {
                                escritor.WriteLine(Formato.Json(ev));
                                lock(s) {s.contagem++;s.resumo[ev.acao]++;}
                            }
                            pendente=true;
                        }
                        if(pendente && pulso.ElapsedMilliseconds>=400) {
                            escritor.Flush();
                            pulso.Restart();pendente=false;
                        }
                    }
                    escritor.Flush();
                } catch(Exception ex) {
                    Avisar(s,"Gravação interrompida: "+ex.Message);
                    foreach(var descartado in origem.GetConsumingEnumerable()) {lock(s){s.perdidos++;}}
                }
            }
        }
        public void Iniciar(string nome) {
            lock(trava) {
                if(atual!=null) throw new ErroApi(409,"Já existe uma sessão em andamento.");
                if(String.IsNullOrWhiteSpace(nome)) nome="Instalação de "+DateTime.Now.ToString("dd/MM HH:mm");
                nome=nome.Trim(); if(nome.Length>100) throw new ErroApi(400,"Use até 100 caracteres para o nome.");
                var s=new Sessao{id=Guid.NewGuid().ToString("N"),nome=nome,inicio=Formato.Agora(),ativa=true};
                var destino=new BlockingCollection<Evento>(8192);
                var ativos=new List<FileSystemWatcher>();
                bool gravacaoIniciada=false;
                StreamWriter arquivo=null;
                try {
                    var roots=Raizes(s).ToArray();
                    if(roots.Length==0) throw new ErroApi(409,"Nenhum disco local fixo está acessível.");
                    if(!Directory.Exists(baseSessoes))CriarDiretorioPrivado(baseSessoes);
                    CriarDiretorioPrivado(Path.Combine(baseSessoes,s.id));
                    arquivo=new StreamWriter(new FileStream(Log(s.id),FileMode.CreateNew,FileAccess.Write,FileShare.ReadWrite),Formato.Utf8);
                    foreach(var r in roots) {
                        FileSystemWatcher w=null;
                        try {
                            w=new FileSystemWatcher(r);
                            w.Filter="*";w.IncludeSubdirectories=true;w.InternalBufferSize=65536;
                            w.NotifyFilter=NotifyFilters.FileName|NotifyFilters.DirectoryName|NotifyFilters.LastWrite|NotifyFilters.Size;
                            w.Created+=(o,e)=>Registrar(destino,s,"criado",e.FullPath,null);
                            w.Changed+=(o,e)=>Registrar(destino,s,"alterado",e.FullPath,null);
                            w.Deleted+=(o,e)=>Registrar(destino,s,"removido",e.FullPath,null);
                            w.Renamed+=(o,e)=>Registrar(destino,s,"renomeado",e.FullPath,e.OldFullPath);
                            string raiz=r;
                            w.Error+=(o,e)=>{lock(s){s.perdidos++;} Avisar(s,"Falha de monitoramento em "+raiz+". A quantidade de eventos perdidos é desconhecida: "+e.GetException().Message);};
                            w.EnableRaisingEvents=true;
                            ativos.Add(w);s.cobertura.Add(r);
                        } catch(Exception ex) {if(w!=null)w.Dispose();Avisar(s,"Sem cobertura em "+r+": "+ex.Message);}
                    }
                    if(ativos.Count==0) throw new ErroApi(409,"Não foi possível monitorar as raízes selecionadas.");
                    Sessao estavel=s;
                    var saida=arquivo;
                    gravador=new Thread(()=>Gravar(destino,estavel,saida)){IsBackground=true,Name="DatFrag: eventos"};
                    Persistir(s);
                    gravador.Start();gravacaoIniciada=true;
                    observadores.AddRange(ativos);atual=s;fila=destino;sessoes[s.id]=s;
                } catch {
                    foreach(var w in ativos) w.Dispose();
                    destino.CompleteAdding();
                    if(!gravacaoIniciada && arquivo!=null) arquivo.Dispose();
                    s.ativa=false;s.fim=Formato.Agora();Avisar(s,"A sessão não conseguiu iniciar a coleta.");
                    if(Directory.Exists(Path.Combine(baseSessoes,s.id))) {
                        try {Persistir(s);sessoes[s.id]=s;} catch { }
                    }
                    throw;
                }
            }
        }
        public void Encerrar() {
            lock(trava) {
                if(atual==null) throw new ErroApi(409,"Nenhuma sessão está em andamento.");
                foreach(var w in observadores) w.Dispose();
                observadores.Clear();fila.CompleteAdding();gravador.Join();
                var encerrada=atual;
                encerrada.ativa=false;encerrada.fim=Formato.Agora();atual=null;
                Persistir(encerrada);
            }
        }
        public object Relatorio(string id,int offset,int limite) {
            Sessao s;
            lock(trava) { if(id==null || !sessoes.TryGetValue(id,out s)) throw new ErroApi(404,"Sessão não encontrada."); }
            var linhas=new List<Evento>();
            int pos=0;
            var meta=Copiar(s);
            using(var arquivo=new FileStream(Log(id),FileMode.Open,FileAccess.Read,FileShare.ReadWrite))
            using(var leitor=new StreamReader(arquivo,Formato.Utf8)) {
                string linha;
                while(linhas.Count<limite && (linha=leitor.ReadLine())!=null) {
                    if(pos<offset){pos++;continue;}
                    try { var ev=Formato.Ler<Evento>(linha);if(ev!=null && ev.hora!=null)linhas.Add(ev); }
                    catch { /* Linha parcial ainda em gravação: aguardar a próxima leitura. */ break; }
                    pos++;
                }
            }
            int? proximo=(pos<meta.contagem && linhas.Count>0)?(int?)pos:null;
            return new {sessao=meta,eventos=linhas,total=meta.contagem,offset=offset,proximo=proximo};
        }
        public void Dispose() { if(Ativa) Encerrar(); }
    }

    public sealed class Servidor : IDisposable {
        readonly string pasta,token;
        readonly Monitor monitor;
        readonly BandejaDisco disco;
        readonly TcpListener listener;
        readonly Thread escuta;
        readonly SemaphoreSlim vagas = new SemaphoreSlim(12);
        volatile bool encerrando;
        public readonly int Porta;
        static readonly Dictionary<string,string> tipos = new Dictionary<string,string>(StringComparer.Ordinal) {
            {"docs/branding/logo.svg","image/svg+xml"},{"index.html","text/html; charset=utf-8"},{"estilo.css","text/css; charset=utf-8"},
            {"interface.js","text/javascript; charset=utf-8"},{"dados.js","text/javascript; charset=utf-8"},
            {"graficos.js","text/javascript; charset=utf-8"},{"instalacoes.js","text/javascript; charset=utf-8"},
            {"instalacoes.css","text/css; charset=utf-8"},{"reversao-demo.js","text/javascript; charset=utf-8"},
            {"qa-7zip.html","text/html; charset=utf-8"},{"qa-7zip.json","application/json; charset=utf-8"}
        };
        public Servidor(string arquivos,Monitor monitor,BandejaDisco disco,int porta) {
            this.monitor=monitor;this.disco=disco;pasta=arquivos;
            var bytes=new byte[32];
            using(var gerador=RandomNumberGenerator.Create())gerador.GetBytes(bytes);
            token=BitConverter.ToString(bytes).Replace("-","").ToLowerInvariant();
            listener=new TcpListener(IPAddress.Loopback,porta);
            try { listener.Start(32); }
            catch(SocketException e) {
                if(e.SocketErrorCode!=SocketError.AddressAlreadyInUse || porta==0) throw;
                listener.Stop();listener=new TcpListener(IPAddress.Loopback,0);listener.Start(32);
            }
            Porta=((IPEndPoint)listener.LocalEndpoint).Port;
            escuta=new Thread(Escutar){IsBackground=true,Name="DatFrag: painel local"};escuta.Start();
        }
        public string Endereco { get {return "http://127.0.0.1:"+Porta+"/";} }
        public string EnderecoPainel {get {return Endereco+"#chave="+token;}}
        internal void EntregarCredencialDeTeste(string raizTeste) {
            File.WriteAllText(Path.Combine(Path.GetDirectoryName(raizTeste),"endereco.teste"),Endereco,Formato.Utf8);
            File.WriteAllText(Path.Combine(Path.GetDirectoryName(raizTeste),"chave.teste"),token,Formato.Utf8);
        }
        void Escutar() {
            while(!encerrando) {
                TcpClient cliente=null;
                try {
                    cliente=listener.AcceptTcpClient();
                    if(!vagas.Wait(0)) {cliente.Close(); continue;}
                    var conectado=cliente;
                    ThreadPool.QueueUserWorkItem(_=>{try{Atender(conectado);}finally{vagas.Release();}});
                } catch(SocketException) {if(cliente!=null)cliente.Close();if(encerrando)return;}
                  catch(ObjectDisposedException) {return;}
            }
        }
        static string Linha(Stream entrada,ref int restantes) {
            var sb=new StringBuilder();
            while(restantes-->0) {
                int v=entrada.ReadByte();
                if(v<0) throw new IOException();
                if(v==10) return sb.ToString().TrimEnd('\r');
                sb.Append((char)v);
            }
            throw new ErroApi(431,"Cabeçalhos muito extensos.");
        }
        static string Cab(Dictionary<string,string> cab,string nome) {
            string valor;return cab.TryGetValue(nome,out valor)?valor:null;
        }
        static string Query(Uri u,string nome) {
            foreach(string parte in u.Query.TrimStart('?').Split('&')) {
                var par=parte.Split(new[]{'='},2);
                if(par.Length==2 && par[0]==nome) return Uri.UnescapeDataString(par[1].Replace("+"," "));
            }
            return null;
        }
        static int Inteiro(string s,int padrao,int max) {
            if(s==null)return padrao;
            int n;
            if(!int.TryParse(s,out n) || n<0 || n>max)throw new ErroApi(400,"Valor de paginação inválido.");
            return n;
        }
        void Atender(TcpClient cliente) {
            using(cliente) {
                cliente.ReceiveTimeout=4000;cliente.SendTimeout=10000;cliente.NoDelay=true;
                try {
                    using(var stream=cliente.GetStream()) {
                        try { Processar(stream); }
                        catch(ErroApi erro) {ResponderJson(stream,erro.Codigo,new {erro=erro.Message});}
                        catch(ArgumentException erro) {ResponderJson(stream,400,new {erro=erro.Message});}
                        catch(KeyNotFoundException erro) {ResponderJson(stream,404,new {erro=erro.Message});}
                        catch(DirectoryNotFoundException erro) {ResponderJson(stream,404,new {erro=erro.Message});}
                        catch(InvalidOperationException erro) {ResponderJson(stream,409,new {erro=erro.Message});}
                        catch(UnauthorizedAccessException erro) {ResponderJson(stream,403,new {erro=erro.Message});}
                        catch(IOException erro) {ResponderJson(stream,500,new {erro="Não foi possível acessar os dados: "+erro.Message});}
                        catch(Exception erro) {ResponderJson(stream,500,new {erro="Falha no painel local: "+erro.Message});}
                    }
                } catch(IOException) {} catch(ObjectDisposedException) {} catch(SocketException) {}
            }
        }
        void Processar(NetworkStream stream) {
            int restantes=16384;
            string[] primeira=Linha(stream,ref restantes).Split(' ');
            if(primeira.Length!=3 || !primeira[1].StartsWith("/") || primeira[1].StartsWith("//"))
                throw new ErroApi(400,"Requisição inválida.");
            var cab=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            string linha;
            while((linha=Linha(stream,ref restantes)).Length>0) {
                int separador=linha.IndexOf(':');
                if(separador<1 || cab.ContainsKey(linha.Substring(0,separador))) throw new ErroApi(400,"Cabeçalho inválido.");
                cab.Add(linha.Substring(0,separador),linha.Substring(separador+1).Trim());
            }
            string host=Cab(cab,"Host");
            if(host!="127.0.0.1:"+Porta && host!="localhost:"+Porta) throw new ErroApi(403,"Origem local necessária.");
            string origem=Cab(cab,"Origin");
            if(origem!=null && origem!="http://"+host) throw new ErroApi(403,"Origem recusada.");
            var url=new Uri("http://"+host+primeira[1]);
            string rota=url.AbsolutePath,metodo=primeira[0];
            if(rota.StartsWith("/api/",StringComparison.Ordinal) && Cab(cab,"X-Estrato-Token")!=token) {
                // Consumir corpos curtos antes do 401 evita um reset TCP no fechamento
                // da conexão com um POST ainda pendente no socket.
                int pendentes;
                if(metodo=="POST" && Cab(cab,"Transfer-Encoding")==null &&
                   Int32.TryParse(Cab(cab,"Content-Length"),out pendentes) && pendentes>0 && pendentes<=4096) {
                    var descarte=new byte[pendentes];
                    for(int i=0;i<descarte.Length;) {
                        int n=stream.Read(descarte,i,descarte.Length-i);if(n<=0)break;i+=n;
                    }
                }
                throw new ErroApi(401,"Abra o painel pelo ícone do DatFrag na bandeja.");
            }
            if(metodo=="GET") {
                object resposta;
                string volume=Query(url,"volume"),pastaId=Query(url,"pasta")??"raiz";
                switch(rota) {
                    case "/api/discos": resposta=disco.Fotos.Estado();break;
                    case "/api/discos/comparar":
                        resposta=disco.Fotos.Comparar(volume,Query(url,"antes"),Query(url,"depois"),pastaId,
                            Inteiro(Query(url,"offset"),0,Int32.MaxValue),Inteiro(Query(url,"limite"),100,500),Query(url,"ordem")??"tamanho");break;
                    case "/api/discos/serie": resposta=disco.Fotos.Serie(volume,pastaId);break;
                    case "/api/discos/buscar":
                        resposta=disco.Fotos.Buscar(volume,Query(url,"data"),Query(url,"nome"),Inteiro(Query(url,"limite"),50,100));break;
                    case "/api/picos": resposta=disco.Picos.Listar();break;
                    case "/api/picos/estado": resposta=disco.Picos.Estado(volume,pastaId);break;
                    case "/api/picos/dia": resposta=disco.Picos.Dia(volume,pastaId,Query(url,"data"));break;
                    default: resposta=null;break;
                }
                if(resposta!=null){ResponderJson(stream,200,resposta);return;}
                if(rota=="/api/status"){ResponderJson(stream,200,monitor.Estado(token));return;}
                if(rota=="/api/relatorio") {
                    int limite=Inteiro(Query(url,"limite"),200,1000);
                    if(limite==0)throw new ErroApi(400,"O limite deve ser positivo.");
                    ResponderJson(stream,200,monitor.Relatorio(Query(url,"id"),Inteiro(Query(url,"offset"),0,Int32.MaxValue),limite));return;
                }
                string arquivo=rota=="/"?"index.html":rota.Substring(1), tipo;
                if(!tipos.TryGetValue(arquivo,out tipo) || !File.Exists(Path.Combine(pasta,arquivo)))throw new ErroApi(404,"Recurso não encontrado.");
                Responder(stream,200,tipo,File.ReadAllBytes(Path.Combine(pasta,arquivo)));return;
            }
            if(metodo!="POST") throw new ErroApi(405,"Método não permitido.");
            bool ajusteDisco=rota=="/api/discos/monitorar" || rota=="/api/discos/capturar" || rota=="/api/discos/interromper" || rota=="/api/picos/monitorar";
            if(!ajusteDisco && rota!="/api/iniciar" && rota!="/api/encerrar" && rota!="/api/assistente") throw new ErroApi(404,"Recurso não encontrado.");
            if((Cab(cab,"Content-Type")??"").Split(';')[0].Trim()!="application/json") throw new ErroApi(415,"Envie JSON.");
            int tamanho;
            if(Cab(cab,"Transfer-Encoding")!=null || !Int32.TryParse(Cab(cab,"Content-Length"),out tamanho) || tamanho<0 || tamanho>4096)
                throw new ErroApi(400,"Corpo inválido.");
            var corpo=new byte[tamanho];
            for(int lidos=0;lidos<corpo.Length;) {
                int n=stream.Read(corpo,lidos,corpo.Length-lidos);if(n==0)throw new ErroApi(400,"Corpo incompleto.");lidos+=n;
            }
            Dictionary<string,object> dados;
            try { dados=Formato.Ler<Dictionary<string,object>>(Formato.Utf8.GetString(corpo)); }
            catch {throw new ErroApi(400,"JSON inválido.");}
            if(dados==null)throw new ErroApi(400,"Envie um objeto JSON.");
            if(ajusteDisco){ResponderJson(stream,200,disco.Alterar(rota,dados));return;}
            if(rota=="/api/assistente") {
                if(dados.Count!=0)throw new ErroApi(400,"Este comando apenas abre o assistente local.");
                if(monitor.ModoTeste)throw new ErroApi(409,"A interface nativa está desativada neste teste do servidor.");
                Hospedeiro.AbrirAssistente(pasta);
                ResponderJson(stream,200,new {ok=true});return;
            }
            if(rota=="/api/iniciar") {
                object nome;dados.TryGetValue("nome",out nome);
                if(nome!=null && !(nome is string))throw new ErroApi(400,"O nome deve ser texto.");
                monitor.Iniciar((string)nome);
            } else monitor.Encerrar();
            ResponderJson(stream,200,monitor.Estado(token));
        }
        static void ResponderJson(Stream saida,int codigo,object objeto) {
            Responder(saida,codigo,"application/json; charset=utf-8",Formato.Utf8.GetBytes(Formato.Json(objeto)));
        }
        static void Responder(Stream saida,int codigo,string tipo,byte[] conteudo) {
            var cab=Encoding.ASCII.GetBytes("HTTP/1.1 "+codigo+(codigo==200?" OK":" Error")+"\r\nContent-Type: "+tipo+
                "\r\nContent-Length: "+conteudo.Length+"\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"+
                "X-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n");
            saida.Write(cab,0,cab.Length);saida.Write(conteudo,0,conteudo.Length);
        }
        public void Dispose() {encerrando=true;listener.Stop();escuta.Join(3000);}
    }

    public static class Hospedeiro {
        internal static void AbrirAssistente(string pasta) {
            string roteiro=Path.Combine(pasta,"instalador","Assistente.ps1");
            if(!File.Exists(roteiro))throw new FileNotFoundException("Assistente de instalação ausente.");
            string ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            Process.Start(new ProcessStartInfo(ps,"-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File \""+roteiro+"\"") {
                UseShellExecute=false, CreateNoWindow=true, WorkingDirectory=pasta
            });
        }
        public static void Rodar(string pasta,string armazenamento,string raizTeste,int porta,bool semBandeja,bool abrirPainel) {
            bool dona;
            string usuario=WindowsIdentity.GetCurrent().User.Value;
            string nome=@"Local\DatFrag.Disco."+usuario;
            using(var sinal=new EventWaitHandle(false,EventResetMode.AutoReset,semBandeja?null:nome+".Painel"))
            using(var instancia=new Mutex(true,semBandeja?null:nome,out dona)) {
                if(!semBandeja && !dona){if(abrirPainel)sinal.Set();return;}
                using(var monitor=new Monitor(armazenamento,raizTeste))
                using(var disco=new BandejaDisco(pasta,armazenamento,raizTeste))
                using(var servidor=new Servidor(pasta,monitor,disco,porta)) {
                    Console.WriteLine("ESTRATO "+servidor.Endereco);
                    if(semBandeja) {
                        servidor.EntregarCredencialDeTeste(raizTeste);
                        // O teste encerra o servidor criando esse marcador em sua própria área descartável.
                        string marcador=Path.Combine(Path.GetDirectoryName(raizTeste),"encerrar.teste");
                        var prazo=Stopwatch.StartNew();
                        while(!File.Exists(marcador) && prazo.Elapsed.TotalMinutes<20)Thread.Sleep(150);
                        return;
                    }
                    Application.EnableVisualStyles();
                    using(var icone=new NotifyIcon())
                    using(var marca=new Icon(Path.Combine(pasta,"docs","branding","datfrag.ico"),SystemInformation.SmallIconSize))
                    using(var menu=new ContextMenuStrip()) {
                        Action abrir=()=>Process.Start(new ProcessStartInfo(servidor.EnderecoPainel){UseShellExecute=true});
                        Action atualizar=()=>{icone.Text=monitor.Ativa?"DatFrag · observação de arquivos ativa":"DatFrag · fotografias de disco";};
                        Action<Action> executar=acao=>{
                            try {acao();atualizar();}
                            catch(Exception e) {MessageBox.Show(e.Message,"DatFrag",MessageBoxButtons.OK,MessageBoxIcon.Warning);}
                        };
                        menu.Items.Add("Discos e fotografias diárias…",null,(o,e)=>executar(abrir));
                        menu.Items.Add("Instalar ou desfazer um programa…",null,(o,e)=>executar(()=>AbrirAssistente(pasta)));
                        menu.Items.Add(new ToolStripSeparator());
                        var iniciar=menu.Items.Add("Iniciar observação de instalação",null,(o,e)=>executar(()=>monitor.Iniciar(null)));
                        var encerrar=menu.Items.Add("Encerrar observação",null,(o,e)=>executar(monitor.Encerrar));
                        menu.Items.Add(new ToolStripSeparator());
                        var login=new ToolStripMenuItem("Iniciar com o Windows");
                        menu.Items.Add(login);
                        login.Click+=(o,e)=>executar(()=>disco.ConfigurarInicio(!disco.IniciaComWindows()));
                        menu.Items.Add("Sair do DatFrag",null,(o,e)=>Application.ExitThread());
                        menu.Opening+=(o,e)=>{iniciar.Enabled=!monitor.Ativa;encerrar.Enabled=monitor.Ativa;login.Checked=disco.IniciaComWindows();atualizar();};
                        using(var relogio=new System.Windows.Forms.Timer{Interval=750}) {
                            relogio.Tick+=(o,e)=>{if(sinal.WaitOne(0))executar(abrir);atualizar();};relogio.Start();
                            icone.Icon=marca;icone.ContextMenuStrip=menu;atualizar();
                            icone.DoubleClick+=(o,e)=>executar(abrir);icone.Visible=true;
                            if(abrirPainel)sinal.Set();
                            try {Application.Run();}
                            finally {icone.Visible=false;}
                        }
                    }
                }
            }
        }
    }
}
