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
        [string]$FimInventario
    )
    if (-not ('Estrato.Captura.LeitorXml' -as [type])) {
        Initialize-EstratoLeitorXml
    }
    $arquivo = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Xml)
    $inicio = if ($PSBoundParameters.ContainsKey('RaizInicio')) { $RaizInicio.ToUniversalTime().ToFileTimeUtc() } else { 0L }
    $usuario = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $resultado = [Estrato.Captura.LeitorXml]::Analisar($arquivo, $RaizPid, $RaizNome, $inicio, [bool]$CapturaIntegral, $usuario.Name, $usuario.User.Value,$FimInventario,$PID)
        return [pscustomobject]@{
            integra = $resultado.integra; avisos = $resultado.avisos.ToArray()
            processos = $resultado.processos.ToArray(); modulos = $resultado.modulos.ToArray()
            itens = $resultado.itens.ToArray(); mapa = $resultado.mapa; congelados=$resultado.congelados
        }
    } finally { $usuario.Dispose() }
}

function Initialize-EstratoLeitorXml {
    $codigo = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

namespace Estrato.Captura {
    public sealed class Processo {
        public int indice, pid, indicePai, pidPai;
        public long inicioFileTime, fimFileTime;
        public string nome, imagem, usuario, bits, exitStatus, peakWorkingSet, peakPrivateBytes;
        internal bool selecionado, iniciou, encerrou;
        internal List<string> imagens = new List<string>();
    }

    public sealed class Item {
        public string alvo, kind, caminho, chave, nomeValor, acao, chaveEstado, anterior, destino, motivo;
        public bool conflito, metadados;
        public string[] processos, terceiros, operacoes;
        public long tamanhoDescarga=-1;
        public string observacao;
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
    }

    internal sealed class Entrada {
        public Item item;
        public bool proprio, outro;
        public bool terceiroForaDaDescarga;
        public long fimArquivo=-1;
        public readonly SortedSet<string> autores = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        public readonly SortedSet<string> outrosAutores = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        public readonly List<string> operacoes = new List<string>();
    }

    public sealed class LeitorXml {
        const long MaxBytes = 1024L * 1024 * 1024;
        const int MaxProcessos = 32768, MaxModulos = 150000, MaxObjetos = 200000, MaxEventos = 2500000;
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

        LeitorXml(int pid, string nome, long inicio, bool integral, string usuario, string sid) {
            this.raizPid=pid; this.nomeRaiz=Path.GetFileName(nome);
            this.inicioRaiz=inicio; this.integral=integral; this.usuario=usuario; this.sid=sid;
        }

        public static Resultado Analisar(string arquivo,int pid,string nome,long inicio,bool integral,string usuario,string sid,string fim,int coletor) {
            var analise=new LeitorXml(pid,nome,inicio,integral,usuario,sid);
            analise.fimInventario=fim;analise.coletor=coletor;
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
            if(p.selecionado && Mesmo(op,"Process Start")) {
                if(p.iniciou || p.encerrou || !Mesmo(status,"SUCCESS"))Invalidar("Evento de criação de processo inconsistente.");
                p.iniciou=true;return;
            }
            if(p.selecionado && Mesmo(op,"Process Exit")) {
                if(!p.iniciou || p.encerrou || !Mesmo(status,"SUCCESS"))Invalidar("Evento de saída de processo inconsistente.");
                p.encerrou=true;
                p.exitStatus=Parametro(detalhe,"Exit Status");
                p.peakWorkingSet=Parametro(detalhe,"Peak Working Set");
                p.peakPrivateBytes=Parametro(detalhe,"Peak Private Bytes");
                return;
            }
            if(doc["Result"]==null)throw new InvalidDataException("Exportação sem a coluna Result.");
            if(!Mesmo(status,"SUCCESS"))return;
            if(op=="CreateFileMapping" && Regex.IsMatch(detalhe,@"\b(PAGE_READWRITE|PAGE_EXECUTE_READWRITE)\b",RegexOptions.IgnoreCase)) {
                RegistrarArquivo(p,path,"indefinido","Seção de arquivo com permissão de escrita mapeada.",null,null);return;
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
                    } else if(Mesmo(desfecho,"Opened") || Regex.IsMatch(detalhe,@"\bDisposition:\s*Open(?:,|$)",RegexOptions.IgnoreCase))return;
                    else { action="indefinido";motivo="CreateFile sem desfecho inequívoco."; }
                } else if(op=="SetBasicInformationFile") {
                    RegistrarArquivo(p,path,"metadados","",null,null);return;
                } else if(op=="WriteFile" || op=="SetEndOfFileInformationFile" || op=="SetAllocationInformationFile") {
                    action="alterado";
                } else if(op.StartsWith("SetDispositionInformation",StringComparison.Ordinal)) {
                    if(Regex.IsMatch(detalhe,@"\bDelete:\s*(?:False|0)(?:,|$)",RegexOptions.IgnoreCase))return;
                    action="removido";
                    if(!Regex.IsMatch(detalhe,@"\bDelete:\s*(?:True|1)\b|\bFILE_DISPOSITION_DELETE\b|\bFlags:\s*Delete\b",RegexOptions.IgnoreCase))
                        motivo="Disposição de exclusão sem confirmação no detalhe.";
                } else if(op.StartsWith("SetRenameInformation",StringComparison.Ordinal)) {
                    var d=NomeDestino.Match(detalhe);
                    string destino=d.Success?d.Groups[1].Value:"";
                    RegistrarArquivo(p,path,"renomeado","Renomeação exige validar ambas as pontas.",path,destino);
                    if(destino.Length>0)RegistrarArquivo(p,destino,"renomeado","Renomeação exige validar ambas as pontas.",path,destino);
                    else Invalidar("Renomeação sem caminho de destino identificável.");
                    return;
                } else if(OperacaoIncerta.IsMatch(op)) {
                    action="indefinido";motivo="O rastreamento inclui metadados ou operação sem inversa suportada: "+op+".";
                } else return;
                bool flush=false;long eof=-1;
                bool sistema=p.pid==4 && Mesmo(p.nome,"System");
                bool vss=Mesmo(p.imagem,Path.Combine(Environment.SystemDirectory,"vssvc.exe"));
                if(inventarioFechado && !p.selecionado && (sistema||vss)) {
                    if(op=="WriteFile" && Regex.IsMatch(detalhe,@"(?:^|,\s*|:\s*)(?:Synchronous )?Paging I/O(?:,|$)",RegexOptions.IgnoreCase))flush=true;
                    if(sistema && op=="SetEndOfFileInformationFile") {
                        long n;
                        if(long.TryParse(Parametro(detalhe,"EndOfFile"),NumberStyles.AllowThousands,CultureInfo.InvariantCulture,out n) && n>=0){eof=n;flush=true;}
                    }
                }
                RegistrarArquivo(p,path,action,motivo,null,null,flush,eof);return;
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

        static string Parametro(string detalhe,string nome) {
            // Contadores podem conter separadores de milhar; o próximo campo termina o valor.
            var m=Regex.Match(detalhe,@"(?:^|,\s+)"+Regex.Escape(nome)+@":\s*(.*?)(?=,\s+[A-Za-z][^,:]*:|$)",RegexOptions.IgnoreCase);
            return m.Success?m.Groups[1].Value:null;
        }

        void RegistrarArquivo(Processo p,string bruto,string acao,string motivo,string anterior,string destino,bool flush=false,long eof=-1) {
            if(bruto.Length==0) {Invalidar("Mutação de arquivo sem caminho.");return;}
            string path=bruto;
            if(path.StartsWith(@"\??\",StringComparison.Ordinal))path=path.Substring(4);
            if(path.StartsWith(@"\\?\",StringComparison.Ordinal))path=path.Substring(4);
            if(!Regex.IsMatch(path,@"^[A-Za-z]:\\")) {
                // Pipe, mailslot, console e rede são objetos fora dos volumes locais reversíveis.
                if(path.StartsWith(@"\Device\NamedPipe\",StringComparison.OrdinalIgnoreCase) ||
                   path.StartsWith(@"\Device\Mailslot\",StringComparison.OrdinalIgnoreCase) ||
                   path.StartsWith(@"\\",StringComparison.Ordinal))return;
                if(path.StartsWith(@"\Device\HarddiskVolume",StringComparison.OrdinalIgnoreCase) ||
                    path.StartsWith("Volume{",StringComparison.OrdinalIgnoreCase) || (anterior!=null && destino==bruto))
                    Invalidar("Alias de volume ou destino relativo que não pôde ser correlacionado.");
                return;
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
            var item=new Item{kind="file",alvo="Arquivo",caminho=normal,chaveEstado=id,acao=acao,anterior=anterior,destino=destino};
            Acumular(id,p,item,motivo,flush,eof);
            if(!p.selecionado && (acao=="removido" || acao=="renomeado" || acao=="indefinido")) arvoresExternas.Add(id);
        }

        void RegistrarRegistro(Processo p,string bruto,string kind,string acao,string motivo,string indireta=null) {
            if(bruto.Length==0){destinoRegistroIncerto=true;return;}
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
                if(indireta!=null && !path.StartsWith(@"HKU\",StringComparison.OrdinalIgnoreCase))destinoRegistroIncerto=true;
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
                foreach(string vista in new[]{"32","64"})
                    registroIndireto.Add("K|"+hkey+vista+(area.Length==0?"":"\\"+area));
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

        void Acumular(string id,Processo p,Item item,string motivo,bool flush=false,long eof=-1) {
            Entrada entrada;
            if(!objetos.TryGetValue(id,out entrada)) {
                Exigir(objetos.Count<MaxObjetos,"Limite de caminhos modificados por sessão excedido.");
                entrada=new Entrada{item=item}; objetos.Add(id,entrada);
            }
            if(p.selecionado) {
                if(inventarioFechado)entrada.terceiroForaDaDescarga=true;
                if(!p.iniciou || p.encerrou)Invalidar("Mutação da árvore fora da vida de processo observada.");
                if(!entrada.proprio) { string anterior=entrada.item.motivo;entrada.item=item;entrada.item.motivo=anterior; }
                entrada.proprio=true;
                if(entrada.autores.Count<96)entrada.autores.Add(p.nome+" ("+p.pid+")");
                if(!entrada.operacoes.Contains(item.acao))entrada.operacoes.Add(item.acao);
            } else {
                entrada.outro=true;
                if(!flush || (eof>=0 && entrada.fimArquivo>=0 && eof!=entrada.fimArquivo))entrada.terceiroForaDaDescarga=true;
                if(eof>=0)entrada.fimArquivo=eof;
                if(entrada.outrosAutores.Count<16)entrada.outrosAutores.Add(p.nome+" ("+p.pid+")");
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
        bool RegistroAfetado(Item item) {
            if(item.alvo!="Registro")return false;
            if(destinoRegistroIncerto)return true;
            string current="K|"+item.chave;
            while(current.Length>2){
                if(registroIndireto.Contains(current))return true;
                int pos=current.LastIndexOf('\\');if(pos<2)break;
                current=current.Substring(0,pos);
            }
            return false;
        }
        void Finalizar() {
            if(!integral)Invalidar("O produtor não confirmou captura integral das três categorias, sem descarte ou filtro destrutivo.");
            foreach(var par in objetos) {
                Entrada e=par.Value;
                if(!e.proprio)continue;
                bool frozen=resultado.integra && inventarioFechado && e.outro && !e.terceiroForaDaDescarga &&
                    e.item.kind=="file" && e.operacoes.FirstOrDefault()=="criado" &&
                    e.operacoes.All(op=>op=="criado" || op=="alterado" || op=="metadados") &&
                    string.IsNullOrEmpty(e.item.motivo) && !AncestralExterno(e.item);
                if(RegistroAfetado(e.item))e.item.motivo="Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave.";
                if(e.outro || AncestralExterno(e.item))e.item.motivo="Outro processo modificou o objeto ou um ancestral durante a sessão.";
                if(string.IsNullOrEmpty(e.item.motivo) && e.item.acao=="metadados")
                    e.item.motivo="Somente metadados foram observados; a autoria de uma alteração de conteúdo não está comprovada.";
                if(!resultado.integra && string.IsNullOrEmpty(e.item.motivo))e.item.motivo="A sessão não apresentou cobertura integral.";
                e.item.conflito=!string.IsNullOrEmpty(e.item.motivo);
                e.item.processos=e.autores.ToArray();
                e.item.terceiros=e.outrosAutores.ToArray();
                e.item.operacoes=e.operacoes.ToArray();
                if(e.operacoes.Contains("removido") && e.operacoes.Contains("criado")) e.item.acao="múltiplas";
                resultado.itens.Add(e.item);
                if(frozen)resultado.congelados[par.Key]=e.item.NoFechamento(e.fimArquivo);
                if(e.item.chaveEstado!="")resultado.mapa[par.Key]=new Autoria{Owned=resultado.integra && !e.item.conflito,Foreign=e.outro || e.item.conflito};
            }
        }
    }
}
'@
    $codigo += [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Arvore.cs'))
    if ($PSVersionTable.PSEdition -ne 'Desktop') {
        Add-Type -TypeDefinition $codigo -Language CSharp -ErrorAction Stop
        return
    }
    $baseCompilacao = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    $pastaCompilacao = Join-Path $baseCompilacao ('estrato-evidencia-csc-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($pastaCompilacao) | Out-Null
    $tempAnterior = $env:TEMP
    $tmpAnterior = $env:TMP
    try {
        $env:TEMP = $pastaCompilacao
        $env:TMP = $pastaCompilacao
        Add-Type -TypeDefinition $codigo -Language CSharp -ReferencedAssemblies 'System.Xml.dll','System.Core.dll','System.dll' -ErrorAction Stop
    } finally {
        $env:TEMP = $tempAnterior
        $env:TMP = $tmpAnterior
        $real = [IO.Path]::GetFullPath($pastaCompilacao)
        if ([IO.Path]::GetDirectoryName($real) -eq $baseCompilacao -and
            [IO.Path]::GetFileName($real) -match '^estrato-evidencia-csc-[a-f0-9]{32}$') {
            foreach ($arquivoCompilador in [IO.Directory]::EnumerateFiles($real)) { [IO.File]::Delete($arquivoCompilador) }
            [IO.Directory]::Delete($real, $false)
        }
    }
}
