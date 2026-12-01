#requires -Version 5.1
# Leitura do XML nativo do Procmon. O índice de processo identifica uma instância mesmo se o PID for reutilizado.
function Get-EstratoEvidencia {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Xml,
        [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$RaizPid,
        [Parameter(Mandatory)][string]$RaizNome,
        [datetime]$RaizInicio,
        [switch]$CapturaIntegral,
        [string]$FimInventario,
        [Collections.IDictionary]$SondasAtalhos,
        # Volumes estáveis durante a sessão (Get-EstratoVolumes). Sem o mapa, todo caminho de dispositivo invalida a sessão.
        [Collections.IDictionary]$Volumes
    )
    if (-not ('Estrato.Captura.LeitorXml' -as [type])) {
        Initialize-EstratoLeitorXml
    }
    $arquivo = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Xml)
    $inicio = if ($PSBoundParameters.ContainsKey('RaizInicio')) { $RaizInicio.ToUniversalTime().ToFileTimeUtc() } else { 0L }
    $usuario = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $resultado = [Estrato.Captura.LeitorXml]::Analisar($arquivo, $RaizPid, $RaizNome, $inicio, [bool]$CapturaIntegral, $usuario.Name, $usuario.User.Value,$FimInventario,$PID,$SondasAtalhos,$Volumes)
        return [pscustomobject]@{
            integra = $resultado.integra; avisos = $resultado.avisos.ToArray()
            processos = $resultado.processos.ToArray(); modulos = $resultado.modulos.ToArray()
            itens = $resultado.itens.ToArray(); mapa = $resultado.mapa; congelados=$resultado.congelados
            candidatosPacote=$resultado.candidatosPacote
            servicoMsi = $resultado.servicoMsi.ToArray(); mutacoesMsiForaDaArvore = $resultado.mutacoesMsiForaDaArvore
        }
    } finally { $usuario.Dispose() }
}

# Volumes locais e as pastas em que estão montados. Uma falha devolve $null: a sessão segue com a regra
# antiga, em que todo caminho de dispositivo invalida a leitura.
function Get-EstratoVolumes {
    if (-not ('Estrato.Captura.LeitorXml' -as [type])) { Initialize-EstratoLeitorXml }
    try { return , [Estrato.Captura.LeitorXml]::VolumesDoSistema() }
    catch { Write-Verbose ('Os volumes não puderam ser enumerados: ' + $_.Exception.GetBaseException().Message); return $null }
}

function Initialize-EstratoLeitorXml {
    $codigo = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

namespace Estrato.Captura {
    public sealed class Processo {
        public int indice, pid, indicePai, pidPai;
        public long inicioFileTime, fimFileTime;
        public string nome, imagem, usuario, bits, exitStatus, peakWorkingSet, peakPrivateBytes;
        internal bool selecionado, iniciou, encerrou, servicoMsi;
        internal List<string> imagens = new List<string>();
    }

    public sealed class Item {
        public string alvo, kind, caminho, chave, nomeValor, acao, chaveEstado, anterior, destino, motivo;
        public bool conflito, metadados;
        public string[] processos, terceiros, operacoes;
        public long tamanhoDescarga=-1;
        public bool amostraAntesDaPaginacao;
        public string observacao;
        public string ioSistema;
        // Gravado pelo serviço do Windows Installer enquanto a árvore estava ativa. Nunca elegível.
        public bool servicoMsi;
        internal Item NoFechamento(long length) {
            var copy=(Item)MemberwiseClone();
            copy.conflito=false;copy.motivo=null;copy.terceiros=new string[0];copy.tamanhoDescarga=length;
            return copy;
        }
    }

    public sealed class Autoria {
        public bool Owned, Foreign;
    }

    public sealed class Resultado {
        public bool integra = true;
        public readonly List<string> avisos = new List<string>();
        public readonly List<Processo> processos = new List<Processo>();
        public readonly List<string> modulos = new List<string>();
        public readonly List<Item> itens = new List<Item>();
        public readonly System.Collections.Hashtable mapa = new System.Collections.Hashtable(StringComparer.OrdinalIgnoreCase);
        public readonly System.Collections.Hashtable congelados = new System.Collections.Hashtable(StringComparer.OrdinalIgnoreCase);
        // Candidatos sem autoridade até o confronto com um pacote de conteúdo conhecido.
        public readonly System.Collections.Hashtable candidatosPacote = new System.Collections.Hashtable(StringComparer.OrdinalIgnoreCase);
        // Serviço msiexec.exe filho de services.exe e seus descendentes (servidores de ações personalizadas).
        public readonly List<Processo> servicoMsi = new List<Processo>();
        public int mutacoesMsiForaDaArvore;
    }

    internal sealed class Entrada {
        public Item item;
        public EscritaDoPacote escrita;
        public bool proprio, outro;
        public bool terceiroForaDaDescarga;
        public long fimArquivo=-1;
        // Contagens por operação do PID 4, antes e depois da sonda do inventário.
        public SortedDictionary<string,int[]> ioSistema;
        public readonly SortedSet<string> autores = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        public readonly SortedSet<string> outrosAutores = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        public readonly List<string> operacoes = new List<string>();
        public bool msi;
        public string acaoMsi;
        public readonly SortedSet<string> autoresMsi = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        public readonly List<string> operacoesMsi = new List<string>();
    }

    internal sealed class EscritaDoPacote {
        public long bytes, fimInformado=-1, maiorOffset=-1, maiorFim;
        public bool bloqueada, paginacao;
        long bytesSondados=-1;
        bool sondaVista;
        public bool AmostraAntesDaPaginacao {
            get {return bytesSondados>0 && bytesSondados==bytes;}
        }
        public void SelarAtalho() {
            bytesSondados=!sondaVista && !bloqueada && !paginacao && fimInformado<0 ? bytes : -1;
            sondaVista=true;
        }
        static long NumeroIO(string detalhe,string nome) {
            return LeitorXml.InteiroDoDetalhe(LeitorXml.Parametro(detalhe,nome));
        }
        public void Registrar(bool proprio,string op,string detalhe,bool paging,bool aposSonda) {
            if(bloqueada)return;
            if(proprio && !aposSonda && op=="SetBasicInformationFile")return;
            if(op=="WriteFile" && (proprio && !aposSonda && !LeitorXml.Paginacao(detalhe) || !proprio && paging)) {
                long inicio=NumeroIO(detalhe,"Offset"), tamanho=NumeroIO(detalhe,"Length");
                if(inicio>=0 && tamanho>0 && inicio<=Int64.MaxValue-tamanho) {
                    if(proprio && inicio==bytes) {bytes+=tamanho;return;}
                    if(!proprio) {
                        maiorOffset=Math.Max(maiorOffset,inicio);maiorFim=Math.Max(maiorFim,inicio+tamanho);
                        paginacao=true;return;
                    }
                }
            } else if(op=="SetEndOfFileInformationFile" && !proprio) {
                long valor=NumeroIO(detalhe,"EndOfFile");
                if(valor>=0 && (fimInformado<0 || fimInformado==valor)){fimInformado=valor;return;}
            }
            bloqueada=true;
        }
        public bool Completa {
            get {return !bloqueada && paginacao && bytes>0 && maiorOffset<bytes &&
                bytes<=Int64.MaxValue-4095 && maiorFim<=((bytes+4095)/4096)*4096 &&
                (fimInformado<0 || fimInformado==bytes);}
        }
    }

    public sealed class LeitorXml {
        // Também limita a conferência das sondas em Sessao.ps1 (Test-EstratoProbes).
        public const long MaxBytes = 1024L * 1024 * 1024;
        const int MaxProcessos = 32768, MaxModulos = 150000, MaxObjetos = 200000, MaxEventos = 2500000;
        // Operações que nenhum ramo de LerEvento usa, em qualquer processo e com qualquer resultado.
        // O filtro do Process Monitor (New-EstratoProcmonConfig, Sessao.ps1) exclui exatamente estes nomes,
        // nunca prefixos: uma operação desconhecida continua chegando ao leitor.
        // Test-FiltroProcmon.ps1 confere cada nome contra este leitor. Os nomes vêm do histograma de traces
        // reais (qa/trace-filtrado.md): leituras do Registro e de arquivos, fechamentos e a liberação que
        // acompanha CreateFileMapping. Tentativas que falham não entram: são cerca de 3% do que sobra.
        static readonly string[] Ignoradas = {
            "ReadFile","CloseFile","IRP_MJ_CLOSE","FASTIO_RELEASE_FOR_SECTION_SYNCHRONIZATION",
            "QueryOpen","QueryDirectory","NotifyChangeDirectory","QueryCaseSensitiveInformation",
            "QueryBasicInformationFile","QueryStandardInformationFile","QueryFileInternalInformationFile",
            "QueryEaInformationFile","QueryNameInformationFile","QueryPositionInformationFile","QueryAllInformationFile",
            "QueryStreamInformationFile","QueryCompressionInformationFile","QueryNetworkOpenInformationFile",
            "QueryAttributeTagFile","QueryIdInformation","QueryNormalizedNameInformationFile","QueryRemoteProtocolInformation",
            "QueryInformationVolume","QueryLabelInformationVolume","QuerySizeInformationVolume","QueryDeviceInformationVolume",
            "QueryAttributeInformationVolume","QueryControlInformationVolume","QueryFullSizeInformationVolume",
            "QueryObjectIdInformationVolume","QuerySecurityFile","QueryEAFile",
            "LockFile","UnlockFileSingle","UnlockFileAll","UnlockFileByKey","FlushBuffersFile",
            "DeviceIoControl","InternalDeviceIoControl",
            "RegOpenKey","RegCloseKey","RegQueryKey","RegQueryValue","RegEnumKey","RegEnumValue",
            "RegQueryKeySecurity","RegQueryMultipleValueKey","RegFlushKey",
            "Thread Create","Thread Exit",
            "TCP Send","TCP Receive","TCP Connect","TCP Disconnect","TCP Reconnect","TCP Accept","TCP Retransmit",
            "UDP Send","UDP Receive"
        };
        public static string[] OperacoesIgnoradas() { return (string[])Ignoradas.Clone(); }
        static readonly StringComparer Igual = StringComparer.OrdinalIgnoreCase;
        static readonly Regex Abertura = new Regex(@"(?:^|,\s*)OpenResult:\s*(Created|Opened|Overwritten|Superseded)(?:,|$)",RegexOptions.IgnoreCase);
        static readonly Regex NomeDestino = new Regex(@"(?:^|,\s*)FileName:\s*(.+)$",RegexOptions.IgnoreCase);
        static readonly Regex CaminhoCurto = new Regex(@"(?:^|\\)[^\\]{1,6}~[0-9]+(?:\.|\\|$)",RegexOptions.IgnoreCase);
        static readonly Regex OperacaoIncerta = new Regex(@"^(?:Reg(?:Set|Delete|Rename|Load|Unload|Restore|Replace)|Set.*(?:File|Information)|CreateFileMapping|FileSystemControl|SetSecurityFile)",RegexOptions.IgnoreCase);
        static readonly HashSet<string> Campos = new HashSet<string>(new[]{"ProcessIndex","ProcessId","ParentProcessIndex","ParentProcessId","CreateTime","FinishTime","ProcessName","ImagePath","Owner","Is64bit","Operation","Result","Path","Detail","PID","Process_Name","Sequence","Sequence_Number","Time_of_Day","Date___Time","Date_and_Time"});
        readonly Resultado resultado = new Resultado();
        readonly Dictionary<int,Processo> processos = new Dictionary<int,Processo>();
        readonly Dictionary<string,Entrada> objetos = new Dictionary<string,Entrada>(Igual);
        readonly HashSet<string> arvoresExternas = new HashSet<string>(Igual);
        readonly HashSet<string> registroIndireto = new HashSet<string>(Igual);
        bool destinoRegistroIncerto;
        // A primeira operação que tirou a cobertura de cada ramo, para o motivo exibido no histórico.
        readonly Dictionary<string,string> origemIndireta = new Dictionary<string,string>(Igual);
        string origemRegistroIncerto;
        readonly string usuario, sid, nomeRaiz;
        readonly int raizPid;
        readonly long inicioRaiz;
        int nModulos, nEventos;
        long ultimaSequencia;
        bool temSequencia, leuProcessos, leuEventos;
        readonly bool integral;
        string fimInventario;
        int coletor;
        bool inventarioFechado;
        // Processos da árvore vivos no ponto atual do rastreamento (Process Start menos Process Exit).
        int arvoreAtiva;
        System.Collections.IDictionary sondasAtalhos;
        // Nome do volume (\Device\HarddiskVolumeN ou Volume{guid}) -> pasta DOS que o representa, "" se não tem letra nem pasta.
        Dictionary<string,string> montagens=new Dictionary<string,string>(Igual);

        LeitorXml(int pid, string nome, long inicio, bool integral, string usuario, string sid) {
            this.raizPid=pid; this.nomeRaiz=Path.GetFileName(nome);
            this.inicioRaiz=inicio; this.integral=integral; this.usuario=usuario; this.sid=sid;
        }

        public static Resultado Analisar(string arquivo,int pid,string nome,long inicio,bool integral,string usuario,string sid,string fim,int coletor,
            System.Collections.IDictionary sondasAtalhos,System.Collections.IDictionary volumes) {
            var analise=new LeitorXml(pid,nome,inicio,integral,usuario,sid);
            analise.fimInventario=fim;analise.coletor=coletor;
            analise.sondasAtalhos=sondasAtalhos;
            analise.montagens=Montagens(volumes);
            try { analise.Ler(arquivo); }
            catch (Exception e) {
                // A análise parcial só serve para diagnóstico. A autorização é derivada ao final.
                analise.Invalidar("Leitura incompleta do XML: "+e.Message);
            }
            analise.Finalizar();
            return analise.resultado;
        }

        void Invalidar(string aviso) {
            resultado.integra=false;
            if(resultado.avisos.Count<40 && !resultado.avisos.Contains(aviso)) resultado.avisos.Add(aviso);
        }
        static void Exigir(bool ok,string mensagem) { if(!ok)throw new InvalidDataException(mensagem); }
        static long Numero(string valor,string campo) {
            long n;
            Exigir(long.TryParse(valor,NumberStyles.None,CultureInfo.InvariantCulture,out n), "Campo numérico inválido: "+campo);
            return n;
        }
        static string Campo(XmlElement doc,string nome) {
            var n=doc[nome]; return n==null ? "" : n.InnerText;
        }
        static bool Mesmo(string a,string b) { return Igual.Equals(a,b); }

        // Projeta somente os campos necessários. Um nó único de XML também pode ser maior que a memória livre.
        static XmlElement Registro(XmlReader leitor) {
            using(var sub=leitor.ReadSubtree()) {
                var documento=new XmlDocument(); documento.XmlResolver=null;
                var raiz=documento.CreateElement(leitor.Name);documento.AppendChild(raiz);
                var lidos=new HashSet<string>();
                var pedaco=new char[1024];
                XmlElement alvo=null,lista=null;
                int nivel=-1,caracteres=0,modulos=0;
                bool emModulos=false;
                while(sub.Read()) {
                    if(sub.Depth>32)throw new InvalidDataException("Aninhamento XML excedido.");
                    if(sub.NodeType==XmlNodeType.Element) {
                        if(alvo!=null && sub.Depth>nivel)throw new InvalidDataException("Campo escalar contém elementos.");
                        if(sub.Depth==1) {
                            emModulos=sub.Name=="modulelist" && raiz.Name=="process";
                            if(Campos.Contains(sub.Name)) {
                                Exigir(lidos.Add(sub.Name),"Campo de registro duplicado: "+sub.Name);
                                alvo=documento.CreateElement(sub.Name);raiz.AppendChild(alvo);nivel=sub.Depth;
                            }
                        } else if(emModulos && sub.Depth==3 && sub.Name=="Path") {
                            Exigir(++modulos<=8192,"Limite de módulos por processo excedido.");
                            if(lista==null){lista=documento.CreateElement("modulelist");raiz.AppendChild(lista);}
                            var m=documento.CreateElement("module");lista.AppendChild(m);
                            alvo=documento.CreateElement("Path");m.AppendChild(alvo);nivel=sub.Depth;
                        }
                        if(sub.IsEmptyElement && sub.Depth==nivel){alvo=null;nivel=-1;}
                    } else if(alvo!=null && (sub.NodeType==XmlNodeType.Text || sub.NodeType==XmlNodeType.CDATA ||
                            sub.NodeType==XmlNodeType.SignificantWhitespace)) {
                        var sb=new StringBuilder();
                        int n;
                        while((n=sub.ReadValueChunk(pedaco,0,pedaco.Length))>0) {
                            caracteres+=n;
                            Exigir(caracteres<=2*1024*1024 && sb.Length+n<=131072,"Campo ou registro XML excede o limite.");
                            sb.Append(pedaco,0,n);
                        }
                        alvo.AppendChild(documento.CreateTextNode(sb.ToString()));
                    } else if(sub.NodeType==XmlNodeType.EndElement && sub.Depth==nivel){alvo=null;nivel=-1;}
                }
                return raiz;
            }
        }

        void Ler(string arquivo) {
            using(var stream=new FileStream(arquivo,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                Exigir(stream.Length>0 && stream.Length<=MaxBytes,"XML vazio ou acima do limite de 1 GiB.");
                var cfg=new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit, XmlResolver=null,
                    IgnoreWhitespace=true, IgnoreComments=true, MaxCharactersInDocument=MaxBytes, MaxCharactersFromEntities=256 };
                using(var leitor=XmlReader.Create(stream,cfg)) {
                    leitor.MoveToContent();
                    Exigir(leitor.Name=="procmon" && !leitor.IsEmptyElement,"Raiz XML do Procmon ausente.");
                    while(leitor.Read()) {
                        if(leitor.NodeType!=XmlNodeType.Element)continue;
                        if(leitor.Depth==1 && leitor.Name=="processlist") {
                            Exigir(!leuProcessos && !leuEventos,"Lista de processos duplicada ou fora de ordem.");
                            leuProcessos=true;
                        } else if(leitor.Depth==1 && leitor.Name=="eventlist") {
                            Exigir(leuProcessos && !leuEventos,"Lista de eventos duplicada ou fora de ordem.");
                            leuEventos=true; SelecionarArvore();
                        } else if(leitor.Depth==2 && leitor.Name=="process" && leuProcessos && !leuEventos) {
                            LerProcesso(Registro(leitor));
                        } else if(leitor.Depth==2 && leitor.Name=="event" && leuEventos) {
                            Exigir(++nEventos<=MaxEventos,"Limite de eventos excedido.");
                            LerEvento(Registro(leitor));
                        } else { throw new InvalidDataException("Elemento inesperado no XML nativo: "+leitor.Name); }
                    }
                }
            }
            Exigir(leuProcessos && leuEventos && nEventos>0,"Exportação sem tabela de processos e eventos completa.");
            foreach(var p in resultado.processos) {
                if(!p.iniciou || (!p.encerrou && p.fimFileTime<=0))
                    Invalidar("Início ou saída fora da captura: "+p.nome+" ("+p.pid+").");
            }
        }
        void LerProcesso(XmlElement doc) {
            var p=new Processo();
            p.indice=checked((int)Numero(Campo(doc,"ProcessIndex"),"ProcessIndex"));
            p.pid=checked((int)Numero(Campo(doc,"ProcessId"),"ProcessId"));
            p.nome=Campo(doc,"ProcessName"); p.imagem=Campo(doc,"ImagePath"); p.usuario=Campo(doc,"Owner");
            p.bits=Campo(doc,"Is64bit"); p.indicePai=-1; p.pidPai=-1;
            int valor;
            if(int.TryParse(Campo(doc,"ParentProcessIndex"),out valor)) p.indicePai=valor;
            if(int.TryParse(Campo(doc,"ParentProcessId"),out valor)) p.pidPai=valor;
            long.TryParse(Campo(doc,"CreateTime"),out p.inicioFileTime);
            long.TryParse(Campo(doc,"FinishTime"),out p.fimFileTime);
            Exigir(!processos.ContainsKey(p.indice),"ProcessIndex duplicado.");
            Exigir(processos.Count<MaxProcessos,"Limite de processos excedido.");
            processos.Add(p.indice,p);
            foreach(XmlNode no in doc.SelectNodes("modulelist/module/Path")) {
                Exigir(++nModulos<=MaxModulos,"Limite de módulos excedido.");
                if(no.InnerText.Length<=32768) p.imagens.Add(no.InnerText);
            }
        }
        void SelecionarArvore() {
            var raizes=processos.Values.Where(p=>p.pid==raizPid && Mesmo(p.nome,nomeRaiz) &&
                (inicioRaiz==0 || Math.Abs((decimal)p.inicioFileTime-inicioRaiz)<=TimeSpan.TicksPerMillisecond*50)).ToList();
            Exigir(raizes.Count==1,"Identidade do processo inicial ausente ou ambígua (PID, nome e criação).");
            var raiz=raizes[0];
            Exigir(raiz.inicioFileTime>0,"Processo inicial sem hora de criação.");
            var filhos=processos.Values.ToLookup(p=>p.indicePai);
            var fila=new Queue<Processo>(); fila.Enqueue(raiz); raiz.selecionado=true;
            while(fila.Count>0) {
                var pai=fila.Dequeue();
                resultado.processos.Add(pai);
                foreach(var filho in filhos[pai.indice]) {
                    if(filho==pai || filho.selecionado || filho.pidPai!=pai.pid ||
                        filho.inicioFileTime<pai.inicioFileTime || (pai.fimFileTime>0 && filho.inicioFileTime>pai.fimFileTime)) {
                        Invalidar("Linhagem com instância ou horário inconsistente.");continue;
                    }
                    filho.selecionado=true;fila.Enqueue(filho);
                }
            }
            var pids=new HashSet<int>(resultado.processos.Select(p=>p.pid));
            foreach(var p in processos.Values) {
                if(p.selecionado) {
                    Exigir(p.fimFileTime==0 || p.fimFileTime>=p.inicioFileTime,"Período de vida do processo inválido.");
                } else if(pids.Contains(p.pidPai) && !processos.ContainsKey(p.indicePai) &&
                        resultado.processos.Any(pai=>pai.pid==p.pidPai && p.inicioFileTime>=pai.inicioFileTime &&
                            (pai.fimFileTime==0 || p.inicioFileTime<=pai.fimFileTime))) {
                    Invalidar("Possível filho sem identidade de processo pai.");
                }
            }
            resultado.modulos.AddRange(resultado.processos.SelectMany(p=>p.imagens).Distinct(Igual));
            SelecionarServicoMsi(filhos);
        }
        // The Windows Installer service runs the execute sequence for every client.
        // Identity: System32\msiexec.exe started by System32\services.exe, plus its
        // custom action servers and the processes they start. Never part of the tree.
        void SelecionarServicoMsi(ILookup<int,Processo> filhos) {
            string msiexec=Path.Combine(Environment.SystemDirectory,"msiexec.exe");
            string services=Path.Combine(Environment.SystemDirectory,"services.exe");
            var fila=new Queue<Processo>();
            foreach(var p in processos.Values) {
                Processo pai;
                if(p.selecionado || !Mesmo(p.nome,"msiexec.exe") || !Mesmo(p.imagem,msiexec))continue;
                if(!processos.TryGetValue(p.indicePai,out pai) || pai.pid!=p.pidPai ||
                   !Mesmo(pai.nome,"services.exe") || !Mesmo(pai.imagem,services))continue;
                p.servicoMsi=true;fila.Enqueue(p);
            }
            while(fila.Count>0) {
                var pai=fila.Dequeue();
                resultado.servicoMsi.Add(pai);
                foreach(var filho in filhos[pai.indice]) {
                    if(filho==pai || filho.selecionado || filho.servicoMsi || filho.pidPai!=pai.pid ||
                       filho.inicioFileTime<pai.inicioFileTime || (pai.fimFileTime>0 && filho.inicioFileTime>pai.fimFileTime))continue;
                    filho.servicoMsi=true;fila.Enqueue(filho);
                }
            }
        }
        void LerEvento(XmlElement doc) {
            string op=Campo(doc,"Operation"), path=Campo(doc,"Path"), status=Campo(doc,"Result"), detalhe=Campo(doc,"Detail");
            Exigir(op.Length>0,"Evento sem coluna Operation.");
            string sequencia=Campo(doc,"Sequence");
            if(sequencia.Length==0)sequencia=Campo(doc,"Sequence_Number");
            if(nEventos==1)temSequencia=sequencia.Length>0;
            Exigir(temSequencia==(sequencia.Length>0),"Colunas Sequence inconsistentes.");
            if(temSequencia) {
                long n=Numero(sequencia,"Sequence");
                if(nEventos>1 && n!=ultimaSequencia+1)Invalidar("A coluna Sequence contém lacuna ou inversão.");
                ultimaSequencia=n;
            }
            if(op.IndexOf("dropped",StringComparison.OrdinalIgnoreCase)>=0 || op.IndexOf("events lost",StringComparison.OrdinalIgnoreCase)>=0 ||
               status.IndexOf("buffer overflow",StringComparison.OrdinalIgnoreCase)>=0 && op.IndexOf("profil",StringComparison.OrdinalIgnoreCase)>=0) {
                Invalidar("O rastreamento declarou perda de eventos.");return;
            }
            Processo p;
            int indice=checked((int)Numero(Campo(doc,"ProcessIndex"),"ProcessIndex do evento"));
            Exigir(processos.TryGetValue(indice,out p),"Evento associado a instância inexistente.");
            Exigir(Campo(doc,"PID")==p.pid.ToString(CultureInfo.InvariantCulture) && Mesmo(Campo(doc,"Process_Name"),p.nome),
                "Nome/PID de evento divergente da lista de processos.");
            if(!string.IsNullOrEmpty(fimInventario) && p.pid==coletor && !p.selecionado &&
                Mesmo(path,fimInventario) && op=="WriteFile" && Mesmo(status,"SUCCESS"))inventarioFechado=true;
            if(sondasAtalhos!=null && p.pid==coletor && !p.selecionado && !inventarioFechado &&
                op=="WriteFile" && Mesmo(status,"SUCCESS") && sondasAtalhos.Contains(path)) {
                Entrada atalho;
                if(objetos.TryGetValue("F|"+(string)sondasAtalhos[path],out atalho) && atalho.escrita!=null)
                    atalho.escrita.SelarAtalho();
            }
            if(p.selecionado && Mesmo(op,"Process Start")) {
                if(p.iniciou || p.encerrou || !Mesmo(status,"SUCCESS"))Invalidar("Evento de criação de processo inconsistente.");
                p.iniciou=true;arvoreAtiva++;return;
            }
            if(p.selecionado && Mesmo(op,"Process Exit")) {
                if(!p.iniciou || p.encerrou || !Mesmo(status,"SUCCESS"))Invalidar("Evento de saída de processo inconsistente.");
                if(p.iniciou && !p.encerrou)arvoreAtiva--;
                p.encerrou=true;
                p.exitStatus=Parametro(detalhe,"Exit Status");
                p.peakWorkingSet=Parametro(detalhe,"Peak Working Set");
                p.peakPrivateBytes=Parametro(detalhe,"Peak Private Bytes");
                return;
            }
            if(doc["Result"]==null)throw new InvalidDataException("Exportação sem a coluna Result.");
            Entrada aberta=null;
            if(!p.selecionado && (op=="CreateFileMapping" || op=="CreateFile")) {
                string nome=ComoDos(path);
                nome=nome.StartsWith(@"\??\",StringComparison.Ordinal) || nome.StartsWith(@"\\?\",StringComparison.Ordinal)?nome.Substring(4):nome;
                objetos.TryGetValue("F|"+nome,out aberta);
            }
            bool secao=op=="CreateFileMapping" && (Mesmo(status,"SUCCESS") ||
                Mesmo(status,"FILE LOCKED WITH WRITERS") || Mesmo(status,"FILE LOCKED WITH ONLY READERS"));
            if(secao && Regex.IsMatch(detalhe,@"\b(PAGE_READWRITE|PAGE_EXECUTE_READWRITE)\b",RegexOptions.IgnoreCase)) {
                RegistrarArquivo(p,path,"indefinido","Seção de arquivo com permissão de escrita mapeada.",null,null);return;
            }
            if(secao && aberta!=null && aberta.escrita!=null) {
                // Uma seção compartilhada gravável pode sujar páginas sem outro WriteFile.
                string protecao=Parametro(detalhe,"PageProtection");
                // SyncTypeOther apenas sincroniza a seção existente; o Windows exige proteção zero.
                bool sincronizacao=Mesmo(Parametro(detalhe,"SyncType"),"SyncTypeOther") &&
                    (protecao==null || Mesmo(protecao,"0"));
                if(!sincronizacao && !Mesmo(protecao,"PAGE_READONLY") && !Mesmo(protecao,"PAGE_EXECUTE_READ"))
                    aberta.escrita.bloqueada=true;
            }
            if(!Mesmo(status,"SUCCESS"))return;
            if(p.selecionado && op=="RegSetValue" && ValorDeExecucaoBam(p,path)) {
                // O nome deste valor é o caminho NT completo da imagem. O Windows também
                // o atualiza na saída, depois do Process Exit. Nunca oferecer uma inversa.
                var registro=new Item{alvo="Registro",kind="value",caminho=path,acao="alterado",chaveEstado=""};
                Acumular("bam|"+path,p,registro,"Registro de execução do Windows (BAM), preservado.",
                    registroDeSaidaBam:p.iniciou && p.encerrou && p.fimFileTime>0);
                return;
            }
            if(op=="CreateFile" || op=="WriteFile" || op.StartsWith("Set",StringComparison.Ordinal)) {
                var action="";
                string motivo="";
                if(op=="CreateFile") {
                    var r=Abertura.Match(detalhe);
                    string desfecho=r.Success?r.Groups[1].Value:"";
                    if(Mesmo(desfecho,"Created"))action="criado";
                    else if(Mesmo(desfecho,"Overwritten") || Mesmo(desfecho,"Superseded"))action="alterado";
                    else if(detalhe.IndexOf("Delete On Close",StringComparison.OrdinalIgnoreCase)>=0) {
                        action="removido";motivo="A exclusão só se efetiva no fechamento do último identificador.";
                    } else if(Mesmo(desfecho,"Opened") || Regex.IsMatch(detalhe,@"\bDisposition:\s*Open(?:,|$)",RegexOptions.IgnoreCase)){
                        if(aberta!=null && aberta.escrita!=null) {
                            string acesso=Parametro(detalhe,"Desired Access");
                            if(String.IsNullOrEmpty(acesso) || !acesso.Split(',').All(f=>AcessoDeLeitura.Contains(f.Trim())))
                                aberta.escrita.bloqueada=true;
                        }
                        return;
                    }
                    else { action="indefinido";motivo="CreateFile sem desfecho inequívoco."; }
                } else if(op=="SetBasicInformationFile") {
                    RegistrarArquivo(p,path,"metadados","",null,null,io:op);return;
                } else if(op=="WriteFile" || op=="SetEndOfFileInformationFile" || op=="SetAllocationInformationFile") {
                    action="alterado";
                } else if(op.StartsWith("SetDispositionInformation",StringComparison.Ordinal)) {
                    if(Regex.IsMatch(detalhe,@"\bDelete:\s*(?:False|0)(?:,|$)",RegexOptions.IgnoreCase))return;
                    action="removido";
                    if(!Regex.IsMatch(detalhe,@"\bDelete:\s*(?:True|1)\b|\bFILE_DISPOSITION_DELETE\b|\bFlags:\s*Delete\b",RegexOptions.IgnoreCase))
                        motivo="Disposição de exclusão sem confirmação no detalhe.";
                } else if(op.StartsWith("SetRenameInformation",StringComparison.Ordinal)) {
                    var d=NomeDestino.Match(detalhe);
                    string destino=d.Success?ComoDos(d.Groups[1].Value):"";
                    string origem=ComoDos(path);
                    RegistrarArquivo(p,origem,"renomeado","Renomeação exige validar ambas as pontas.",origem,destino);
                    if(destino.Length>0)RegistrarArquivo(p,destino,"renomeado","Renomeação exige validar ambas as pontas.",origem,destino);
                    else Invalidar("Renomeação sem caminho de destino identificável.");
                    return;
                } else if(OperacaoIncerta.IsMatch(op)) {
                    action="indefinido";motivo="O rastreamento inclui metadados ou operação sem inversa suportada: "+op+".";
                } else return;
                bool flush=false;long eof=-1;
                bool sistema=p.pid==4 && Mesmo(p.nome,"System");
                bool vss=Mesmo(p.imagem,Path.Combine(Environment.SystemDirectory,"vssvc.exe"));
                bool paging=false;
                if(!p.selecionado && (sistema||vss) && op=="WriteFile") {
                    paging=Paginacao(detalhe);
                }
                if(inventarioFechado && !p.selecionado && (sistema||vss)) {
                    flush=paging;
                    if(sistema && op=="SetEndOfFileInformationFile") {
                        long n=InteiroDoDetalhe(Parametro(detalhe,"EndOfFile"));
                        if(n>=0){eof=n;flush=true;}
                    }
                }
                string operacao=null;
                if(sistema){
                    if(op=="WriteFile")operacao=paging?"WriteFile com Paging I/O":"WriteFile sem indicação de Paging I/O";
                    else if(op=="SetEndOfFileInformationFile" || op=="SetAllocationInformationFile" || op=="CreateFile")operacao=op;
                }
                RegistrarArquivo(p,path,action,motivo,null,null,flush,eof,operacao,io:op,detalhe:detalhe,paging:sistema && paging);return;
            }
            if(op.StartsWith("Reg",StringComparison.Ordinal)) {
                // KeySetHandleTagsInformation marca o handle aberto, não substitui chave/valor persistente.
                // O próprio .NET emite esta operação ao enumerar as fotografias pela vista de registro.
                if(op=="RegSetInfoKey" && Regex.IsMatch(detalhe,@"^KeySetInformationClass:\s*KeySetHandleTagsInformation(?:,|$)",RegexOptions.IgnoreCase))return;
                string kind,acao,motivo="";
                if(op=="RegSetValue") {kind="value";acao="alterado";}
                else if(op=="RegDeleteValue"){kind="value";acao="removido";}
                else if(op=="RegDeleteKey"){kind="key";acao="removido";}
                else if(op=="RegCreateKey") {
                    kind="key";acao="criado";
                    if(detalhe.IndexOf("REG_OPENED_EXISTING_KEY",StringComparison.OrdinalIgnoreCase)>=0)return;
                    if(detalhe.IndexOf("REG_CREATED_NEW_KEY",StringComparison.OrdinalIgnoreCase)<0)
                        motivo="RegCreateKey sem comprovação de criação.";
                } else if(OperacaoIncerta.IsMatch(op)) {
                    kind="key";acao="indefinido";motivo="Operação de Registro sem inversa comprovada: "+op+".";
                    if(op=="RegRenameKey" || op=="RegReplaceKey" || op=="RegRestoreKey" || op=="RegLoadKey" || op=="RegUnloadKey") {
                        RegistrarRegistro(p,path,kind,acao,motivo,op);return;
                    }
                } else return;
                RegistrarRegistro(p,path,kind,acao,motivo);return;
            }
            // Só FSCTLs que podem modificar um arquivo entram na barreira de concorrência.
            if(op=="FileSystemControl" && Regex.IsMatch(detalhe,@"FSCTL_(SET_|WRITE_|DUPLICATE_|OFFLOAD_WRITE|MOVE_FILE|DELETE_|MARK_HANDLE)",RegexOptions.IgnoreCase))
                RegistrarArquivo(p,path,"indefinido","Controle de sistema de arquivos fora do modelo de dados.",null,null);
        }

        [DllImport("kernel32.dll",CharSet=CharSet.Unicode)]
        static extern uint QueryDosDevice(string drive,StringBuilder target,int capacity);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern IntPtr FindFirstVolume(StringBuilder volume,int capacity);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool FindNextVolume(IntPtr busca,StringBuilder volume,int capacity);
        [DllImport("kernel32.dll")]
        static extern bool FindVolumeClose(IntPtr busca);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool GetVolumePathNamesForVolumeName(string volume,char[] nomes,int capacidade,out int necessario);

        // Cada volume local com o nome de dispositivo e o Volume{guid}, e as pastas DOS em que está montado
        // (vazio para EFI e recuperação). O Process Monitor só traduz letras; o resto chega como dispositivo.
        public static Dictionary<string,string[]> VolumesDoSistema() {
            var mapa=new Dictionary<string,string[]>(StringComparer.OrdinalIgnoreCase);
            var nome=new StringBuilder(1024);
            IntPtr busca=FindFirstVolume(nome,nome.Capacity);
            if(busca==new IntPtr(-1))throw new System.ComponentModel.Win32Exception();
            try {
                do {
                    string volume=nome.ToString();
                    var guid=Regex.Match(volume,@"^\\\\\?\\(Volume\{[0-9A-Fa-f-]+\})\\$");
                    if(!guid.Success)continue;
                    var dispositivo=new StringBuilder(1024);
                    if(QueryDosDevice(guid.Groups[1].Value,dispositivo,dispositivo.Capacity)==0)continue;
                    var pastas=new char[1024];int necessario;
                    if(!GetVolumePathNamesForVolumeName(volume,pastas,pastas.Length,out necessario)) {
                        if(necessario<=pastas.Length)continue;
                        pastas=new char[necessario];
                        if(!GetVolumePathNamesForVolumeName(volume,pastas,pastas.Length,out necessario))continue;
                    }
                    var lista=new string(pastas,0,Math.Max(0,Math.Min(necessario,pastas.Length))).Split(new[]{'\0'},StringSplitOptions.RemoveEmptyEntries);
                    var ordem=lista.OrderBy(m=>m.Length==3?0:1).ThenBy(m=>m,StringComparer.OrdinalIgnoreCase).ToArray();
                    mapa[dispositivo.ToString()]=ordem;
                    mapa[guid.Groups[1].Value]=ordem;
                } while(FindNextVolume(busca,nome,nome.Capacity));
            } finally { FindVolumeClose(busca); }
            return mapa;
        }

        // Só os volumes com as mesmas pastas no início e no fim da sessão. Um volume montado, desmontado
        // ou remontado no meio fica de fora e volta à regra antiga: o caminho de dispositivo invalida.
        public static Dictionary<string,string[]> VolumesEstaveis(System.Collections.IDictionary inicio,System.Collections.IDictionary fim) {
            var estaveis=new Dictionary<string,string[]>(StringComparer.OrdinalIgnoreCase);
            if(inicio==null || fim==null)return estaveis;
            foreach(System.Collections.DictionaryEntry e in inicio) {
                string nome=e.Key as string;
                if(nome==null || !fim.Contains(nome))continue;
                var a=Pastas(e.Value);var b=Pastas(fim[nome]);
                if(a!=null && b!=null && a.SequenceEqual(b,StringComparer.OrdinalIgnoreCase))estaveis[nome]=a;
            }
            return estaveis;
        }

        static string[] Pastas(object valor) {
            if(valor==null)return new string[0];
            var lista=new List<string>();
            var itens=valor is string ? new object[]{valor} : valor as System.Collections.IEnumerable;
            if(itens==null)return null;
            foreach(var v in itens) {
                string m=v as string;
                // Letra ou pasta absoluta terminada em barra, como GetVolumePathNamesForVolumeName devolve.
                if(m==null || !Regex.IsMatch(m,@"^[A-Za-z]:\\(?:(?!\.\.?\\)[^\\]+\\)*$"))return null;
                lista.Add(m);
            }
            return lista.OrderBy(m=>m.Length==3?0:1).ThenBy(m=>m,StringComparer.OrdinalIgnoreCase).ToArray();
        }

        static Dictionary<string,string> Montagens(System.Collections.IDictionary volumes) {
            var r=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            if(volumes==null)return r;
            foreach(System.Collections.DictionaryEntry e in volumes) {
                string nome=e.Key as string;
                if(nome==null || !Regex.IsMatch(nome,@"^(?:\\Device\\[^\\]+|Volume\{[0-9A-Fa-f-]+\})$",RegexOptions.IgnoreCase))continue;
                var pastas=Pastas(e.Value);
                // Entrada malformada fica de fora: o caminho continua tratado como dispositivo desconhecido.
                if(pastas==null)continue;
                // Letra primeiro. Para volumes com letra o Process Monitor já entrega o caminho DOS;
                // a pasta de montagem só decide nos volumes sem letra, e sempre a mesma em toda a sessão.
                r[nome]=pastas.Length>0?pastas[0]:"";
            }
            return r;
        }

        // Caminho DOS de um caminho de dispositivo num volume montado; os demais voltam como vieram.
        string ComoDos(string path) {
            string nome=path.StartsWith(@"\??\",StringComparison.Ordinal) || path.StartsWith(@"\\?\",StringComparison.Ordinal)?path.Substring(4):path;
            string montagem,resto;
            if(!Regex.IsMatch(nome,@"^[A-Za-z]:\\") && LocalizarVolume(nome,out montagem,out resto) && montagem.Length>0 && resto!=null)
                return montagem+resto;
            return path;
        }

        // Volume do mapa a que o caminho pertence. resto é null quando o caminho é o próprio volume.
        bool LocalizarVolume(string path,out string montagem,out string resto) {
            montagem=null;resto=null;
            int barra=path.IndexOf('\\',path.StartsWith(@"\Device\",StringComparison.OrdinalIgnoreCase)?8:0);
            string nome=barra<0?path:path.Substring(0,barra);
            if(!montagens.TryGetValue(nome,out montagem))return false;
            if(barra>=0)resto=path.Substring(barra+1);
            return true;
        }

        bool ValorDeExecucaoBam(Processo p,string path) {
            string prefixo=@"HKLM\System\CurrentControlSet\Services\bam\State\UserSettings\"+sid+@"\";
            if(!path.StartsWith(prefixo,StringComparison.OrdinalIgnoreCase) || String.IsNullOrEmpty(p.imagem) ||
               !(Mesmo(p.usuario,usuario) || Mesmo(p.usuario,sid)))return false;
            string imagem=p.imagem;
            if(Regex.IsMatch(imagem,@"^[A-Za-z]:\\")) {
                var volume=new StringBuilder(1024);
                if(QueryDosDevice(imagem.Substring(0,2),volume,volume.Capacity)==0)return false;
                imagem=volume.ToString()+imagem.Substring(2);
            }
            if(!Regex.IsMatch(imagem,@"^\\Device\\HarddiskVolume[0-9]+\\",RegexOptions.IgnoreCase))return false;
            string nome=path.Substring(prefixo.Length);
            return Mesmo(nome,imagem) || Mesmo(nome,imagem.Substring(1));
        }

        static readonly HashSet<string> AcessoDeLeitura=new HashSet<string>(new[]{"Generic Read","Read Data/List Directory",
            "Read Data","Read Attributes","Read EA","Read Control","Synchronize","Execute/Traverse","Execute"},StringComparer.OrdinalIgnoreCase);
        internal static bool Paginacao(string detalhe) {
            string flags=Parametro(detalhe,"I/O Flags");
            return flags!=null && flags.Split(',').Any(f=>Mesmo(f.Trim(),"Paging I/O") || Mesmo(f.Trim(),"Synchronous Paging I/O"));
        }
        // O Process Monitor escreve os inteiros do detalhe com o separador de milhar do idioma do Windows:
        // 127,444 em inglês, 127.444 em português, 127 444 em francês, 1,27,444 em inglês da Índia.
        // Nenhum desses campos tem casas decimais. Um só separador, grupos de dois ou três dígitos e o último de três.
        static readonly Regex InteiroAgrupado = new Regex(@"^(?:[0-9]+|[0-9]{1,3}(?<s>[,.'   ])(?:[0-9]{2,3}\k<s>)*[0-9]{3})$",RegexOptions.CultureInvariant);
        internal static long InteiroDoDetalhe(string valor) {
            if(valor==null || !InteiroAgrupado.IsMatch(valor))return -1;
            long n;
            return Int64.TryParse(Regex.Replace(valor,"[^0-9]",""),NumberStyles.None,CultureInfo.InvariantCulture,out n) ? n : -1;
        }
        internal static string Parametro(string detalhe,string nome) {
            // Contadores podem conter separadores de milhar; o próximo campo termina o valor.
            var m=Regex.Match(detalhe,@"(?:^|,\s+)"+Regex.Escape(nome)+@":\s*(.*?)(?=,\s+[A-Za-z][^,:]*:|$)",RegexOptions.IgnoreCase);
            return m.Success?m.Groups[1].Value:null;
        }

        void RegistrarArquivo(Processo p,string bruto,string acao,string motivo,string anterior,string destino,bool flush=false,long eof=-1,string operacao=null,
            string io=null,string detalhe="",bool paging=false) {
            if(bruto.Length==0) {Invalidar("Mutação de arquivo sem caminho.");return;}
            string path=bruto;
            if(path.StartsWith(@"\??\",StringComparison.Ordinal))path=path.Substring(4);
            if(path.StartsWith(@"\\?\",StringComparison.Ordinal))path=path.Substring(4);
            if(!Regex.IsMatch(path,@"^[A-Za-z]:\\")) {
                // Pipe, mailslot, console e rede são objetos fora dos volumes locais reversíveis.
                if(path.StartsWith(@"\Device\NamedPipe\",StringComparison.OrdinalIgnoreCase) ||
                   path.StartsWith(@"\Device\Mailslot\",StringComparison.OrdinalIgnoreCase) ||
                   path.StartsWith(@"\\",StringComparison.Ordinal))return;
                string montagem,resto;
                if(LocalizarVolume(path,out montagem,out resto)) {
                    if(montagem.Length>0 && resto!=null) path=montagem+resto;
                    else {
                        // Partição EFI, de recuperação ou o próprio volume: nenhum arquivo da árvore tem caminho DOS ali.
                        // Um objeto da árvore só chegaria a esse volume por um caminho de dispositivo, que invalida aqui.
                        // A atividade de outros processos (manutenção do Windows, inicialização) não toca a árvore.
                        if(p.selecionado)Invalidar(resto==null?"O instalador gravou diretamente num volume, fora do que o DatFrag desfaz.":
                            "O instalador gravou num volume sem letra nem pasta de montagem, que o DatFrag não acompanha.");
                        return;
                    }
                } else {
                    if(path.StartsWith(@"\Device\HarddiskVolume",StringComparison.OrdinalIgnoreCase) ||
                        path.StartsWith("Volume{",StringComparison.OrdinalIgnoreCase) || (anterior!=null && destino==bruto))
                        Invalidar("Alias de volume ou destino relativo que não pôde ser correlacionado.");
                    return;
                }
            }
            if(path.IndexOf(':',2)>=0) {
                path=path.Substring(0,path.IndexOf(':',2));
                motivo="O arquivo possui atividade sobre fluxo alternativo.";
            }
            if(path.Contains(@"\..\") || path.Contains(@"\.\") || CaminhoCurto.IsMatch(path) ||
               Regex.IsMatch(path,@"[ .](\\|$)")) {
                Invalidar("Caminho ambíguo ou alias 8.3 em mutação de arquivo.");return;
            }
            string normal=Path.GetFullPath(path);
            string id="F|"+normal;
            Entrada previa;
            objetos.TryGetValue(id,out previa);
            var item=new Item{kind="file",alvo="Arquivo",caminho=normal,chaveEstado=id,acao=acao,anterior=anterior,destino=destino};
            Acumular(id,p,item,motivo,flush,eof);
            if(previa==null && p.selecionado && !inventarioFechado && io=="CreateFile" && acao=="criado")
                objetos[id].escrita=new EscritaDoPacote();
            else if(previa!=null && previa.escrita!=null) {
                if(!p.selecionado && !(p.pid==4 && Mesmo(p.nome,"System")))previa.escrita.bloqueada=true;
                previa.escrita.Registrar(p.selecionado,io,detalhe,paging,inventarioFechado);
            }
            if(!p.selecionado && p.pid==4 && Mesmo(p.nome,"System")) {
                var entrada=objetos[id];
                if(entrada.ioSistema==null)entrada.ioSistema=new SortedDictionary<string,int[]>(StringComparer.Ordinal);
                string nome=operacao??acao;
                int[] contagens;
                if(!entrada.ioSistema.TryGetValue(nome,out contagens))entrada.ioSistema[nome]=contagens=new int[2];
                contagens[inventarioFechado?1:0]++;
            }
            if(!p.selecionado && (acao=="removido" || acao=="renomeado" || acao=="indefinido")) arvoresExternas.Add(id);
        }

        void RegistrarRegistro(Processo p,string bruto,string kind,string acao,string motivo,string indireta=null) {
            if(bruto.Length==0){MarcarIncerto(p,(indireta??"gravação de Registro")+" sem caminho no rastreamento");return;}
            string path=bruto;
            path=Regex.Replace(path,@"^\\REGISTRY\\MACHINE\\|^HKEY_LOCAL_MACHINE\\",@"HKLM\",RegexOptions.IgnoreCase);
            path=Regex.Replace(path,@"^\\REGISTRY\\USER\\|^HKEY_USERS\\",@"HKU\",RegexOptions.IgnoreCase);
            path=Regex.Replace(path,@"^HKEY_CURRENT_USER\\",@"HKCU\",RegexOptions.IgnoreCase);
            path=Regex.Replace(path,@"^HKEY_CLASSES_ROOT\\",@"HKCR\",RegexOptions.IgnoreCase);
            if(Mesmo(sid,"S-1-5-18") && path.StartsWith(@"HKU\.DEFAULT\",StringComparison.OrdinalIgnoreCase))
                path=@"HKU\S-1-5-18\"+path.Substring(@"HKU\.DEFAULT\".Length);
            bool sidExplicito=path.StartsWith(@"HKU\"+sid+@"\",StringComparison.OrdinalIgnoreCase);
            if(sidExplicito)path=@"HKCU\"+path.Substring(5+sid.Length);
            if(path.StartsWith(@"HKU\"+sid+@"_Classes\",StringComparison.OrdinalIgnoreCase))
                path=@"HKCU\Software\Classes\"+path.Substring(13+sid.Length);
            if(path.StartsWith(@"HKCR\",StringComparison.OrdinalIgnoreCase)) {
                // HKCR é uma visão mesclada. Ambos os candidatos recebem o impedimento.
                foreach(var h in new[]{"HKCU","HKLM"})
                    RegistrarRegistro(p,h+@"\Software\Classes\"+path.Substring(5),kind,acao,"A visão mesclada HKCR não identifica a origem física.",indireta);
                return;
            }
            if(!(path.StartsWith(@"HKCU\",StringComparison.OrdinalIgnoreCase) || path.StartsWith(@"HKLM\",StringComparison.OrdinalIgnoreCase))) {
                // RegLoadAppKey mounts under the private application-hive namespace.
                // A mount there cannot replace a key in the MACHINE or USER hives.
                bool hiveDeAplicativo=(indireta=="RegLoadKey" || indireta=="RegUnloadKey") &&
                    (Mesmo(path,@"\REGISTRY\A") || path.StartsWith(@"\REGISTRY\A\",StringComparison.OrdinalIgnoreCase));
                if(indireta!=null && !hiveDeAplicativo && !path.StartsWith(@"HKU\",StringComparison.OrdinalIgnoreCase))
                    MarcarIncerto(p,indireta+" "+bruto);
                if(p.selecionado) {
                    var fora=new Item{kind=kind,alvo="Registro",caminho=bruto,acao=acao,chaveEstado=""};
                    Acumular("fora|"+kind+"|"+bruto,p,fora,"Hive sem correspondência comprovada nos escopos de restauração.");
                }
                return;
            }
            string hkey=path.Substring(0,4).ToUpperInvariant();
            if(hkey=="HKCU" && !sidExplicito && !Mesmo(p.usuario,usuario) && !Mesmo(p.usuario,sid))
                motivo="HKCU de uma identidade diferente ou não identificada no rastreamento.";
            string chave=path.Substring(5),nome="";
            if(indireta!=null) {
                // A load/restore at a known mount changes that branch. A key rename
                // changes names under its parent. Procmon still records file I/O independently.
                string area=chave;
                if(indireta=="RegRenameKey"){
                    int sep=area.LastIndexOf('\\');area=sep<0?"":area.Substring(0,sep);
                }
                area=Regex.Replace(area,@"^Software\\Wow6432Node(?=\\|$)","Software",RegexOptions.IgnoreCase);
                foreach(string vista in new[]{"32","64"}) {
                    string ramo="K|"+hkey+vista+(area.Length==0?"":"\\"+area);
                    registroIndireto.Add(ramo);
                    if(!origemIndireta.ContainsKey(ramo))origemIndireta[ramo]=p.nome+" ("+p.pid+") "+indireta+" "+bruto;
                }
            }
            if(kind=="value") {
                int separador=chave.LastIndexOf('\\');
                if(separador<=0){Invalidar("Valor de Registro sem chave inequívoca.");return;}
                nome=chave.Substring(separador+1);chave=chave.Substring(0,separador);
                if(Mesmo(nome,"(Default)") || Mesmo(nome,"(Padrão)")) {
                    motivo="Nome padrão exibido pelo Procmon é ambíguo com um nome literal.";
                    MarcarRegistro(p,hkey,chave,"",path,kind,acao,motivo);
                }
            }
            MarcarRegistro(p,hkey,chave,nome,path,kind,acao,motivo);
        }

        void MarcarRegistro(Processo p,string hive,string chave,string nome,string path,string kind,string acao,string motivo) {
            bool x64=Environment.Is64BitOperatingSystem;
            bool classes=Regex.IsMatch(chave,@"^Software\\Classes(?:\\|$)",RegexOptions.IgnoreCase);
            bool wow=Regex.IsMatch(chave,@"^Software\\Wow6432Node(?:\\|$)",RegexOptions.IgnoreCase);
            string logica=wow?Regex.Replace(chave,@"^Software\\Wow6432Node","Software",RegexOptions.IgnoreCase):chave;
            bool redirecionada=hive=="HKLM" && Regex.IsMatch(chave,@"^Software(?:\\|$)",RegexOptions.IgnoreCase);
            bool ambigua=x64 && (classes || (redirecionada && !wow && p.bits!="1") ||
                logica.IndexOf("Wow6432Node",StringComparison.OrdinalIgnoreCase)>=0 || logica.IndexOf("WowAA32Node",StringComparison.OrdinalIgnoreCase)>=0);
            if(ambigua)motivo="Visão WOW64 ou Classes não comprovada pelo rastreamento.";
            string principal=x64&&!wow?"64":"32";
            string[] views=ambigua ? new[]{"64","32"} : new[]{principal};
            foreach(string view in views) {
                string key=hive+view+@"\"+logica;
                string id=kind=="key"?"K|"+key:"R|"+key+"|"+nome;
                var item=new Item{kind=kind,alvo="Registro",caminho=path,chave=key,nomeValor=nome,chaveEstado=id,acao=acao};
                Acumular(id,p,item,motivo);
                if(kind=="key" && !p.selecionado && acao!="criado")arvoresExternas.Add("K|"+key);
            }
            // As duas views apontam ao mesmo objeto fora das áreas redirecionadas.
            if(x64 && !ambigua && !redirecionada && !classes && !wow) {
                string key=hive+"32"+@"\"+logica;
                string id=kind=="key"?"K|"+key:"R|"+key+"|"+nome;
                var espelho=new Item{kind=kind,alvo="Registro",caminho=path,chave=key,nomeValor=nome,chaveEstado=id,acao=acao};
                Acumular(id,p,espelho,motivo);
                if(kind=="key" && !p.selecionado && acao!="criado")arvoresExternas.Add("K|"+key);
            }
        }

        void Acumular(string id,Processo p,Item item,string motivo,bool flush=false,long eof=-1,bool registroDeSaidaBam=false) {
            Entrada entrada;
            if(!objetos.TryGetValue(id,out entrada)) {
                Exigir(objetos.Count<MaxObjetos,"Limite de caminhos modificados por sessão excedido.");
                entrada=new Entrada{item=item}; objetos.Add(id,entrada);
            }
            if(p.selecionado) {
                if(inventarioFechado)entrada.terceiroForaDaDescarga=true;
                if((!p.iniciou || p.encerrou) && !registroDeSaidaBam)Invalidar("Mutação da árvore fora da vida de processo observada.");
                if(!entrada.proprio) { string anterior=entrada.item.motivo;entrada.item=item;entrada.item.motivo=anterior; }
                entrada.proprio=true;
                if(entrada.autores.Count<96)entrada.autores.Add(p.nome+" ("+p.pid+")");
                if(!entrada.operacoes.Contains(item.acao))entrada.operacoes.Add(item.acao);
            } else {
                entrada.outro=true;
                if(!flush || (eof>=0 && entrada.fimArquivo>=0 && eof!=entrada.fimArquivo))entrada.terceiroForaDaDescarga=true;
                if(eof>=0)entrada.fimArquivo=eof;
                if(entrada.outrosAutores.Count<16)entrada.outrosAutores.Add(p.nome+" ("+p.pid+")");
                if(p.servicoMsi) {
                    // Only while a tree process is alive. The listing is informative and never authorizes undo.
                    if(arvoreAtiva>0) {
                        entrada.msi=true;
                        if(entrada.acaoMsi==null)entrada.acaoMsi=item.acao;
                        if(entrada.autoresMsi.Count<16)entrada.autoresMsi.Add(p.nome+" ("+p.pid+")");
                        if(!entrada.operacoesMsi.Contains(item.acao))entrada.operacoesMsi.Add(item.acao);
                    } else resultado.mutacoesMsiForaDaArvore++;
                }
            }
            if(item.acao=="metadados")entrada.item.metadados=true;
            if(entrada.item.acao=="metadados" && item.acao!="metadados" && p.selecionado)entrada.item.acao=item.acao;
            if(!string.IsNullOrEmpty(motivo))entrada.item.motivo=motivo;
        }
        bool AncestralExterno(Item item) {
            string id=item.chaveEstado;
            if(item.kind=="value")id="K|"+item.chave;
            while(id.Length>2) {
                if(arvoresExternas.Contains(id))return true;
                int pos=id.LastIndexOf('\\');
                if(pos<2)break;
                id=id.Substring(0,pos);
            }
            return false;
        }
        void MarcarIncerto(Processo p,string descricao) {
            destinoRegistroIncerto=true;
            if(origemRegistroIncerto==null)origemRegistroIncerto=p.nome+" ("+p.pid+") "+descricao;
        }
        // Devolve a operação que tirou a cobertura da chave, ou null se nenhuma a afetou.
        string RegistroAfetado(Item item) {
            if(item.alvo!="Registro")return null;
            if(destinoRegistroIncerto)return origemRegistroIncerto??"";
            string current="K|"+item.chave;
            while(current.Length>2){
                if(registroIndireto.Contains(current)){string origem;return origemIndireta.TryGetValue(current,out origem)?origem:"";}
                int pos=current.LastIndexOf('\\');if(pos<2)break;
                current=current.Substring(0,pos);
            }
            return null;
        }
        void Finalizar() {
            if(!integral)Invalidar("O produtor não confirmou a captura integral das operações que a evidência usa, só com o filtro do DatFrag.");
            foreach(var par in objetos) {
                Entrada e=par.Value;
                if(!e.proprio) {
                    if(e.msi && e.item.chaveEstado!="")ItemDoServicoMsi(par.Key,e);
                    continue;
                }
                bool frozen=resultado.integra && inventarioFechado && e.outro && !e.terceiroForaDaDescarga &&
                    e.item.kind=="file" && e.operacoes.FirstOrDefault()=="criado" &&
                    e.operacoes.All(op=>op=="criado" || op=="alterado" || op=="metadados") &&
                    string.IsNullOrEmpty(e.item.motivo) && !AncestralExterno(e.item);
                bool pacote=resultado.integra && inventarioFechado && e.escrita!=null && e.escrita.Completa &&
                    String.IsNullOrEmpty(e.item.motivo) && !AncestralExterno(e.item);
                string afetado=RegistroAfetado(e.item);
                if(afetado!=null)e.item.motivo="Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave"+
                    (afetado.Length>0?": "+afetado+".":".");
                if(e.outro || AncestralExterno(e.item))e.item.motivo="Outro processo modificou o objeto ou um ancestral durante a sessão.";
                if(string.IsNullOrEmpty(e.item.motivo) && e.item.acao=="metadados")
                    e.item.motivo="Somente metadados foram observados; a autoria de uma alteração de conteúdo não está comprovada.";
                if(!resultado.integra && string.IsNullOrEmpty(e.item.motivo))e.item.motivo="A sessão não apresentou cobertura integral.";
                e.item.conflito=!string.IsNullOrEmpty(e.item.motivo);
                e.item.processos=e.autores.ToArray();
                e.item.terceiros=e.outrosAutores.ToArray();
                e.item.operacoes=e.operacoes.ToArray();
                if(e.ioSistema!=null) {
                    var linhas=new List<string>();
                    foreach(var op in e.ioSistema) {
                        if(op.Value[0]>0)linhas.Add(op.Key+" × "+op.Value[0]+(inventarioFechado?" antes da sonda":" (sonda não observada)"));
                        if(op.Value[1]>0)linhas.Add(op.Key+" × "+op.Value[1]+" após a sonda");
                    }
                    e.item.ioSistema=String.Join("; ",linhas);
                }
                if(e.operacoes.Contains("removido") && e.operacoes.Contains("criado")) e.item.acao="múltiplas";
                resultado.itens.Add(e.item);
                if(frozen)resultado.congelados[par.Key]=e.item.NoFechamento(e.fimArquivo);
                if(pacote) {
                    var candidato=e.item.NoFechamento(e.escrita.bytes);
                    candidato.amostraAntesDaPaginacao=e.escrita.AmostraAntesDaPaginacao;
                    resultado.candidatosPacote[par.Key]=candidato;
                }
                if(e.item.chaveEstado!="")resultado.mapa[par.Key]=new Autoria{Owned=resultado.integra && !e.item.conflito,Foreign=e.outro || e.item.conflito};
            }
        }
        // An object only the Windows Installer service changed while the tree was alive.
        // It is listed for review with its own reason and an explicit foreign authorship.
        void ItemDoServicoMsi(string chave,Entrada e) {
            var item=e.item;
            item.servicoMsi=true;
            item.acao=e.operacoesMsi.Contains("removido") && e.operacoesMsi.Contains("criado") ? "múltiplas" : e.acaoMsi;
            // Keep a coverage detail recorded by the parser (WOW64 view, alternate stream).
            if(!string.IsNullOrEmpty(item.motivo))item.observacao=item.motivo;
            item.motivo="Gravado pelo serviço Windows Installer, fora da árvore acompanhada.";
            item.conflito=true;
            item.processos=e.autoresMsi.ToArray();
            item.terceiros=e.outrosAutores.Where(a=>!e.autoresMsi.Contains(a)).ToArray();
            item.operacoes=e.operacoesMsi.ToArray();
            resultado.itens.Add(item);
            resultado.mapa[chave]=new Autoria{Owned=false,Foreign=true};
        }
    }
}
'@
    $codigo += [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Arvore.cs'))
    if ($PSVersionTable.PSEdition -ne 'Desktop') {
        Add-Type -TypeDefinition $codigo -Language CSharp -ErrorAction Stop
        return
    }
    $pastaCompilacao = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('estrato-evidencia-csc-' + [guid]::NewGuid().ToString('N'))))
    $compilador = [CodeDom.Compiler.CompilerParameters]::new()
    $compilador.GenerateInMemory = $true
    $compilador.TempFiles = [CodeDom.Compiler.TempFileCollection]::new($pastaCompilacao.FullName,$false)
    try {
        $compilador.ReferencedAssemblies.AddRange([string[]]@('System.Xml.dll','System.Core.dll','System.dll'))
        Add-Type -TypeDefinition $codigo -CompilerParameters $compilador -ErrorAction Stop
    } finally {
        $compilador.TempFiles.Delete()
        if(!$pastaCompilacao.GetFileSystemInfos().Count){
            $pastaCompilacao.Delete($false)
        }else{
            Write-Warning ('Arquivos remanescentes da compilação em '+$pastaCompilacao.FullName)
        }
    }
}
