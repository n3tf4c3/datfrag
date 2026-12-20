namespace Estrato {
    using Microsoft.Win32;

    public sealed class BandejaDisco : IDisposable {
        public readonly DiscoHistorico Fotos;
        public readonly PicosDisco Picos;
        readonly string comandoInicio;
        const string ChaveInicio=@"Software\Microsoft\Windows\CurrentVersion\Run";

        public BandejaDisco(string projeto,string sessoes,string raizTeste) {
            string baseLocal=Path.Combine(raizTeste==null?projeto:Path.GetDirectoryName(sessoes),"dados-locais");
            string privativo=Path.Combine(baseLocal,WindowsIdentity.GetCurrent().User.Value);
            foreach(string dir in new[]{baseLocal,privativo}) {
                if(Directory.Exists(dir) && (File.GetAttributes(dir)&FileAttributes.ReparsePoint)!=0)
                    throw new IOException("A pasta de dados do DatFrag redireciona para outro local.");
                if(dir==privativo)Monitor.CriarDiretorioPrivado(dir);
                else Directory.CreateDirectory(dir);
            }
            string picos=Path.Combine(privativo,"picos");
            if(Directory.Exists(picos) && (File.GetAttributes(picos)&FileAttributes.ReparsePoint)!=0)
                throw new IOException("A pasta de picos redireciona para outro local.");
            Fotos=new DiscoHistorico(Path.Combine(privativo,"fotografias"),raizTeste);
            try {Picos=new PicosDisco(picos);} catch {Fotos.Dispose();throw;}
            string ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            comandoInicio="\""+ps+"\" -NoProfile -STA -WindowStyle Hidden -File \""+Path.Combine(projeto,"estrato.ps1")+"\"";
        }
        public bool IniciaComWindows() {
            using(var chave=Registry.CurrentUser.OpenSubKey(ChaveInicio))
                return chave!=null && String.Equals(chave.GetValue("DatFrag") as string,comandoInicio,StringComparison.OrdinalIgnoreCase);
        }
        public void ConfigurarInicio(bool ativo) {
            using(var chave=Registry.CurrentUser.CreateSubKey(ChaveInicio)){
                if(ativo)chave.SetValue("DatFrag",comandoInicio,RegistryValueKind.String);
                else chave.DeleteValue("DatFrag",false);
            }
        }
        public object Alterar(string rota,Dictionary<string,object> dados) {
            object valor;string volume;
            if(!dados.TryGetValue("volume",out valor) || String.IsNullOrWhiteSpace(volume=valor as string))
                throw new ErroApi(400,"Escolha um volume.");
            if(rota=="/api/discos/capturar" && dados.Count==1){Fotos.Capturar(volume);return new {ok=true};}
            if(rota=="/api/discos/interromper" && dados.Count==1){Fotos.Interromper(volume);return new {ok=true};}
            if(!dados.TryGetValue("ativo",out valor) || !(valor is bool))throw new ErroApi(400,"Informe se o acompanhamento deve ficar ativo.");
            bool ativo=(bool)valor;
            if(rota=="/api/discos/monitorar" && dados.Count==2){Fotos.Monitorar(volume,ativo);return new {ok=true};}
            if(rota=="/api/picos/monitorar" && dados.Count==3 && dados.TryGetValue("pasta",out valor)) {
                string id=valor as string;
                long n;
                if(!long.TryParse(id,NumberStyles.None,CultureInfo.InvariantCulture,out n) || n<1)
                    throw new ErroApi(400,"Escolha uma subpasta no mapa para acompanhar os picos.");
                if(!ativo)return Picos.Desativar(volume,id);
                string caminho=Fotos.Localizar(volume,id);
                return Picos.Ativar(volume,id,caminho);
            }
            throw new ErroApi(400,"Opções inválidas.");
        }
        public void Dispose(){try{Picos.Dispose();}finally{Fotos.Dispose();}}
    }
}
