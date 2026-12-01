#requires -Version 5.1
# Filtro do Process Monitor e proteção de disco: o filtro só exclui operações que o LeitorXml ignora,
# a configuração .pmc segue o formato esperado, a captura e a conversão carregam essa configuração,
# a configuração do usuário volta ao fim, e a captura e a conversão param antes de esgotar o disco.
$ErrorActionPreference = 'Stop'
$produto = Split-Path -Parent $PSScriptRoot
$baseTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$nomeDaArea = 'datfrag-teste-filtro-' + [guid]::NewGuid().ToString('N')
$area = [IO.Directory]::CreateDirectory((Join-Path $baseTemp $nomeDaArea)).FullName
$tempAnterior = $env:TEMP
$tmpAnterior = $env:TMP
$chaveTeste = 'Software\DatFrag-QA\ProcmonTeste-' + [guid]::NewGuid().ToString('N')
$auxiliares = [Collections.Generic.List[int]]::new()
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
try {
    $env:TEMP = $env:TMP = $area
    . (Join-Path $produto 'Sessao.ps1')
    Initialize-EstratoLeitorXml
    function Conferir([bool]$condicao,[string]$mensagem) { if (!$condicao) { throw $mensagem } }
    function Comando([string]$texto) {
        '-NoProfile -NonInteractive -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($texto))
    }
    function NovaSessao {
        [IO.Directory]::CreateDirectory((Join-Path $area ('estrato-sessao-' + [guid]::NewGuid().ToString('N')))).FullName
    }
    $ignoradas = [Estrato.Captura.LeitorXml]::OperacoesIgnoradas()
    Conferir ($ignoradas.Count -gt 0 -and @($ignoradas | Select-Object -Unique).Count -eq $ignoradas.Count -and !@($ignoradas | Where-Object { !$_ }).Count) 'A lista de operações ignoradas tem nome vazio ou repetido.'

    # 1. Contrato filtro × leitor. Um trace que passa por todos os ramos do LeitorXml (árvore, terceiros,
    # serviço MSI, paginação do PID 4, escrita integral do pacote, sonda do inventário) dá o mesmo
    # resultado com e sem eventos de cada operação excluída, em qualquer processo, resultado ou detalhe.
    $conta = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $sistema = [Environment]::SystemDirectory
    function Processo([int]$indice,[int]$id,[int]$indicePai,[int]$idPai,[string]$nome,[string]$imagem,[long]$inicio,[long]$fim) {
        "<process><ProcessIndex>$indice</ProcessIndex><ProcessId>$id</ProcessId><ParentProcessIndex>$indicePai</ParentProcessIndex><ParentProcessId>$idPai</ParentProcessId><ProcessName>$nome</ProcessName><ImagePath>$imagem</ImagePath><CreateTime>$inicio</CreateTime><FinishTime>$fim</FinishTime><Is64bit>1</Is64bit><Owner>$conta</Owner><modulelist><module><Path>C:\Prova\$nome.dll</Path></module></modulelist></process>"
    }
    function Evento([int]$indice,[int]$id,[string]$nome,[string]$op,[string]$path = '',[string]$detalhe = '',[string]$res = 'SUCCESS') {
        "<event><ProcessIndex>$indice</ProcessIndex><Time_of_Day>1</Time_of_Day><Process_Name>$nome</Process_Name><PID>$id</PID><Operation>$op</Operation><Path>$path</Path><Result>$res</Result><Detail>$detalhe</Detail></event>"
    }
    $tabela = (Processo 10 123 51 500 setup.exe 'C:\Prova\setup.exe' 1000 2000) +
        (Processo 11 124 10 123 child.exe 'C:\Prova\child.exe' 1005 1990) +
        (Processo 20 500 99 1 user.exe 'C:\Prova\user.exe' 10 9999) +
        (Processo 30 $PID 99 9 coletor.exe 'C:\Prova\coletor.exe' 10 10000) +
        (Processo 31 4 99 9 System 'System' 10 10000) +
        (Processo 40 700 1 4 services.exe (Join-Path $sistema 'services.exe') 5 0) +
        (Processo 41 900 40 700 msiexec.exe (Join-Path $sistema 'msiexec.exe') 6 0)
    $pacote = 'C:\Prova\programa.exe'
    $congelado = 'C:\Prova\congelado.exe'
    $fence = 'C:\Prova\fim.probe'
    $paginacao = 'Offset: 0, Length: 16, I/O Flags: Non-cached, Paging I/O, Synchronous Paging I/O'
    $inicioDaArvore = (Evento 20 500 user.exe WriteFile 'C:\Prova\concorrente') +
        (Evento 10 123 setup.exe 'Process Start') + (Evento 11 124 child.exe 'Process Start')
    $vidaDaArvore = (Evento 11 124 child.exe WriteFile 'C:\Prova\concorrente') +
        (Evento 11 124 child.exe CreateFile $pacote 'Disposition: Create, OpenResult: Created') +
        (Evento 11 124 child.exe WriteFile $pacote 'Offset: 0, Length: 16') +
        (Evento 11 124 child.exe CreateFile $congelado 'Disposition: Create, OpenResult: Created') +
        (Evento 10 123 setup.exe RegSetValue 'HKCU\Software\Prova\Valor' 'Type: REG_DWORD, Length: 4, Data: 2') +
        (Evento 10 123 setup.exe RegCreateKey 'HKCU\Software\Prova\Nova' 'Desired Access: All Access, Disposition: REG_CREATED_NEW_KEY') +
        (Evento 11 124 child.exe SetRenameInformationFile 'C:\Prova\velho.txt' 'ReplaceIfExists: False, FileName: C:\Prova\novo.txt') +
        (Evento 11 124 child.exe SetDispositionInformationFile 'C:\Prova\apagado.txt' 'Delete: True') +
        (Evento 41 900 msiexec.exe CreateFile 'C:\Prova\Programa\app.dll' 'Disposition: Create, OpenResult: Created') +
        (Evento 41 900 msiexec.exe WriteFile 'C:\Prova\Programa\app.dll' 'Offset: 0, Length: 16') +
        (Evento 20 500 user.exe RegDeleteKey 'HKLM\Software\Prova') +
        (Evento 10 123 setup.exe RegSetValue 'HKLM\Software\Prova\Compartilhado') +
        (Evento 20 500 user.exe CreateFileMapping 'C:\Prova\mapeado.dat' 'SyncType: SyncTypeCreateSection, PageProtection: PAGE_READWRITE') +
        (Evento 11 124 child.exe FileSystemControl 'C:\Prova\esparso.dat' 'Control: FSCTL_SET_SPARSE')
    $saidas = (Evento 11 124 child.exe 'Process Exit' '' 'Exit Status: 0') + (Evento 10 123 setup.exe 'Process Exit' '' 'Exit Status: 0')
    $descarga = (Evento 31 4 System WriteFile $pacote $paginacao) +
        (Evento 31 4 System SetEndOfFileInformationFile $pacote 'EndOfFile: 16') +
        (Evento 31 4 System CreateFileMapping $pacote 'SyncType: SyncTypeOther')
    $sonda = Evento 30 $PID coletor.exe WriteFile $fence
    $aposSonda = Evento 31 4 System WriteFile $congelado $paginacao
    $xmlContrato = Join-Path $area 'contrato.xml'
    function Ler([string]$eventos) {
        [IO.File]::WriteAllText($xmlContrato, "<procmon><processlist>$tabela</processlist><eventlist>$eventos</eventlist></procmon>")
        Get-EstratoEvidencia -Xml $xmlContrato -RaizPid 123 -RaizNome setup.exe -CapturaIntegral -FimInventario $fence
    }
    function Canonico($r) {
        $linhas = [Collections.Generic.List[string]]::new()
        $linhas.Add('integra=' + $r.integra)
        foreach ($a in $r.avisos) { $linhas.Add('aviso=' + $a) }
        foreach ($p in $r.processos) { $linhas.Add('processo=' + (@($p.pid,$p.nome,$p.inicioFileTime,$p.fimFileTime,$p.exitStatus,$p.peakWorkingSet,$p.peakPrivateBytes) -join '|')) }
        foreach ($m in $r.modulos) { $linhas.Add('modulo=' + $m) }
        foreach ($i in $r.itens) {
            $linhas.Add('item=' + (@($i.alvo,$i.kind,$i.caminho,$i.chave,$i.nomeValor,$i.acao,$i.chaveEstado,$i.anterior,$i.destino,$i.motivo,$i.conflito,$i.metadados,
                (@($i.processos) -join ','),(@($i.terceiros) -join ','),(@($i.operacoes) -join ','),$i.tamanhoDescarga,$i.amostraAntesDaPaginacao,$i.observacao,$i.ioSistema,$i.servicoMsi) -join '|'))
        }
        foreach ($k in $r.mapa.Keys) { $linhas.Add('mapa=' + $k + '|' + $r.mapa[$k].Owned + '|' + $r.mapa[$k].Foreign) }
        foreach ($k in $r.congelados.Keys) { $linhas.Add('congelado=' + $k + '|' + $r.congelados[$k].tamanhoDescarga) }
        foreach ($k in $r.candidatosPacote.Keys) { $c = $r.candidatosPacote[$k]; $linhas.Add('pacote=' + $k + '|' + $c.tamanhoDescarga + '|' + $c.amostraAntesDaPaginacao) }
        foreach ($p in $r.servicoMsi) { $linhas.Add('servicoMsi=' + $p.pid) }
        $linhas.Add('foraDaArvore=' + $r.mutacoesMsiForaDaArvore)
        $ordenadas = [string[]]$linhas.ToArray()
        [Array]::Sort($ordenadas, [StringComparer]::Ordinal)
        $ordenadas -join "`n"
    }
    function Trace([string]$durante = '',[string]$depois = '',[string]$fim = '') {
        $inicioDaArvore + $durante + $vidaDaArvore + $saidas + $depois + $descarga + $sonda + $aposSonda + $fim
    }
    $base = Ler (Trace)
    $esperado = Canonico $base
    # O trace de base precisa exercitar os ramos que o filtro poderia afetar.
    Conferir $base.integra ('O trace de base não ficou íntegro: ' + ($base.avisos -join ' '))
    Conferir ($base.candidatosPacote.ContainsKey('F|' + $pacote) -and $base.candidatosPacote['F|' + $pacote].tamanhoDescarga -eq 16) 'O trace de base não produziu a escrita integral do pacote.'
    Conferir ($base.congelados.ContainsKey('F|' + $congelado)) 'O trace de base não produziu a descarga posterior à sonda.'
    Conferir (@($base.itens | Where-Object servicoMsi).Count -eq 1) 'O trace de base não produziu o item do serviço MSI.'
    Conferir ($base.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and $base.mapa['R|HKLM64\Software\Prova|Compartilhado'].Foreign) 'O trace de base não produziu autoria e conflito no Registro.'
    $detalhePerigoso = 'Desired Access: Generic Write, Disposition: OverwriteIf, Options: Delete On Close, OpenResult: Created, ' +
        'PageProtection: PAGE_READWRITE, Control: FSCTL_SET_SPARSE, Disposition: REG_CREATED_NEW_KEY, Delete: True, ' +
        'FileName: C:\Prova\destino.txt, Offset: 16, Length: 16, I/O Flags: Non-cached, Paging I/O, EndOfFile: 99, Type: REG_SZ'
    function Injecao([string]$op) {
        $durante = ''
        foreach ($res in 'SUCCESS','FILE LOCKED WITH WRITERS','NAME NOT FOUND','ACCESS DENIED') {
            foreach ($alvo in $pacote,'HKLM\Software\Prova\Compartilhado','HKCU\Software\Prova\Valor') {
                $durante += (Evento 11 124 child.exe $op $alvo $detalhePerigoso $res) + (Evento 20 500 user.exe $op $alvo $detalhePerigoso $res)
            }
        }
        $durante += (Evento 41 900 msiexec.exe $op 'C:\Prova\Programa\outro.dll' $detalhePerigoso) + (Evento 31 4 System $op $pacote $paginacao)
        $depois = (Evento 11 124 child.exe $op $pacote $detalhePerigoso) + (Evento 30 $PID coletor.exe $op $fence $detalhePerigoso) +
            (Evento 31 4 System $op $congelado $paginacao) + (Evento 20 500 user.exe $op $pacote $detalhePerigoso)
        $fim = (Evento 31 4 System $op $pacote $paginacao) + (Evento 20 500 user.exe $op $congelado $detalhePerigoso)
        Trace $durante $depois $fim
    }
    foreach ($op in $ignoradas) {
        Conferir ((Canonico (Ler (Injecao $op))) -eq $esperado) ("A operação excluída pelo filtro mudou a evidência: " + $op)
    }
    # Controle: a mesma injeção muda a evidência quando a operação importa ao leitor.
    foreach ($op in 'WriteFile','CreateFile','CreateFileMapping','SetBasicInformationFile','SetRenameInformationFile',
        'SetDispositionInformationFile','SetEndOfFileInformationFile','RegSetValue','RegCreateKey','RegDeleteKey',
        'RegDeleteValue','RegRenameKey','RegLoadKey','FileSystemControl','Process Start','Process Exit') {
        Conferir ((Canonico (Ler (Injecao $op))) -ne $esperado) ("A injeção não detectou uma operação usada pelo leitor: " + $op)
    }

    # 2. Formato do .pmc: registros concatenados (u32 tamanho, u32 0x10, u32 0x10 + nome, u32 dados, nome UTF-16LE com NUL, dados).
    function U32([long]$valor) { , [BitConverter]::GetBytes([uint32]$valor) }
    function RegistroEsperado([string]$nome,[byte[]]$dados) {
        $fluxo = [IO.MemoryStream]::new()
        $escritor = [IO.BinaryWriter]::new($fluxo)
        $bytesNome = [Text.Encoding]::Unicode.GetBytes($nome)
        $escritor.Write([uint32](16 + $bytesNome.Length + 2 + $dados.Length))
        $escritor.Write([uint32]16)
        $escritor.Write([uint32](16 + $bytesNome.Length + 2))
        $escritor.Write([uint32]$dados.Length)
        $escritor.Write($bytesNome); $escritor.Write([uint16]0); $escritor.Write($dados)
        $escritor.Flush(); return ,$fluxo.ToArray()
    }
    $regras = [Collections.Generic.List[byte]]::new()
    $regras.Add(1); $regras.AddRange((U32 2))
    foreach ($op in 'ReadFile','Thread Exit') {
        $valor = [Text.Encoding]::Unicode.GetBytes($op + [char]0)
        # Coluna Operation (40055), relação "is" (0), ação Exclude (0), tamanho em bytes com o NUL, valor, inteiro e reservado.
        $regras.AddRange((U32 40055)); $regras.AddRange((U32 0)); $regras.Add(0); $regras.AddRange((U32 $valor.Length))
        $regras.AddRange($valor); $regras.AddRange((U32 0)); $regras.AddRange((U32 0))
    }
    $esperadoPmc = [Collections.Generic.List[byte]]::new()
    $larguras = [Collections.Generic.List[byte]]::new(); foreach ($l in 90,120,60,150,350,110,350) { $larguras.AddRange([BitConverter]::GetBytes([uint16]$l)) }
    $mapa = [Collections.Generic.List[byte]]::new(); foreach ($c in 40078,40053,40054,40055,40071,40056,40057) { $mapa.AddRange((U32 $c)) }
    $esperadoPmc.AddRange((RegistroEsperado 'Columns' $larguras.ToArray()))
    $esperadoPmc.AddRange((RegistroEsperado 'ColumnCount' (U32 7)))
    $esperadoPmc.AddRange((RegistroEsperado 'ColumnMap' $mapa.ToArray()))
    $esperadoPmc.AddRange((RegistroEsperado 'AdvancedMode' (U32 0)))
    $esperadoPmc.AddRange((RegistroEsperado 'Profiling' (U32 0)))
    $esperadoPmc.AddRange((RegistroEsperado 'DestructiveFilter' (U32 1)))
    $esperadoPmc.AddRange((RegistroEsperado 'FilterRules' $regras.ToArray()))
    $pmcPequeno = New-EstratoProcmonConfig -Path (Join-Path $area 'pequeno.pmc') -Excluir 'ReadFile','Thread Exit'
    $gerado = [IO.File]::ReadAllBytes($pmcPequeno)
    Conferir ([Convert]::ToBase64String($gerado) -eq [Convert]::ToBase64String($esperadoPmc.ToArray())) 'O .pmc gerado diverge do formato esperado byte a byte.'
    # A configuração padrão exclui exatamente as operações do leitor e não traz Sequence.
    $padrao = [IO.File]::ReadAllBytes((New-EstratoProcmonConfig -Path (Join-Path $area 'padrao.pmc')))
    $nomes = [Collections.Generic.List[string]]::new()
    $posicao = 0; $lidas = $null; $colunas = $null; $destrutivo = $null
    while ($posicao -lt $padrao.Length) {
        $total = [BitConverter]::ToUInt32($padrao, $posicao); $comNome = [BitConverter]::ToUInt32($padrao, $posicao + 8); $tamanho = [BitConverter]::ToUInt32($padrao, $posicao + 12)
        Conferir ([BitConverter]::ToUInt32($padrao, $posicao + 4) -eq 16 -and $total -eq $comNome + $tamanho) 'Registro do .pmc com cabeçalho inconsistente.'
        $nome = [Text.Encoding]::Unicode.GetString($padrao, $posicao + 16, $comNome - 18)
        $nomes.Add($nome); $dados = $posicao + $comNome
        if ($nome -eq 'ColumnMap') { $colunas = @(for ($k = 0; $k -lt $tamanho; $k += 4) { [BitConverter]::ToUInt32($padrao, $dados + $k) }) }
        if ($nome -eq 'DestructiveFilter') { $destrutivo = [BitConverter]::ToUInt32($padrao, $dados) }
        if ($nome -eq 'FilterRules') {
            Conferir ($padrao[$dados] -eq 1) 'Versão inesperada das regras.'
            $quantas = [BitConverter]::ToUInt32($padrao, $dados + 1); $k = $dados + 5
            $lidas = @(for ($r = 0; $r -lt $quantas; $r++) {
                $tam = [BitConverter]::ToUInt32($padrao, $k + 9)
                Conferir ([BitConverter]::ToUInt32($padrao, $k) -eq 40055 -and [BitConverter]::ToUInt32($padrao, $k + 4) -eq 0 -and $padrao[$k + 8] -eq 0) 'Regra que não é "Operation is ... Exclude".'
                [Text.Encoding]::Unicode.GetString($padrao, $k + 13, $tam - 2)
                $k += 13 + $tam + 8
            })
            Conferir ($k -eq $dados + $tamanho) 'Tamanho das regras inconsistente.'
        }
        $posicao += $total
    }
    Conferir ($posicao -eq $padrao.Length -and ($nomes -join ',') -eq 'Columns,ColumnCount,ColumnMap,AdvancedMode,Profiling,DestructiveFilter,FilterRules') ('Registros inesperados no .pmc: ' + ($nomes -join ','))
    Conferir (($lidas -join '|') -eq ($ignoradas -join '|')) 'As regras do .pmc divergem das operações que o leitor ignora.'
    Conferir ($colunas -notcontains 40058 -and $colunas -contains 40055 -and $colunas -contains 40056 -and $colunas -contains 40057 -and $colunas -contains 40071) 'As colunas do .pmc não atendem ao leitor (Operation, Result, Detail, Path, sem Sequence).'
    Conferir ($destrutivo -eq 1) 'A captura não descarta os eventos filtrados.'

    # 3. Argumentos da captura e da conversão.
    $argCaptura = Get-EstratoProcmonArguments -Etapa Captura -Config 'C:\S\estrato.pmc' -Pml 'C:\S\eventos.pml' -AceitarLicenca
    Conferir ($argCaptura -eq '/AcceptEula /Quiet /Minimized /LoadConfig "C:\S\estrato.pmc" /BackingFile "C:\S\eventos.pml"') ('Argumentos de captura inesperados: ' + $argCaptura)
    $argConversao = Get-EstratoProcmonArguments -Etapa Conversao -Config 'C:\S\estrato.pmc' -Pml 'C:\S\eventos.pml' -Xml 'C:\S\eventos.xml'
    Conferir ($argConversao -eq '/Quiet /LoadConfig "C:\S\estrato.pmc" /OpenLog "C:\S\eventos.pml" /SaveApplyFilter /SaveAs "C:\S\eventos.xml"') ('Argumentos de conversão inesperados: ' + $argConversao)

    # 4. A configuração anterior do Process Monitor volta; a aceitação da licença fica.
    $hkcu = [Microsoft.Win32.Registry]::CurrentUser
    $k = $hkcu.CreateSubKey($chaveTeste)
    try { $k.SetValue('HistoryDepth', 199, 'DWord'); $k.SetValue('FilterRules', [byte[]](1, 2, 3), 'Binary') } finally { $k.Dispose() }
    $anterior = Save-EstratoProcmonSettings $chaveTeste
    $k = $hkcu.OpenSubKey($chaveTeste, $true)
    try { $k.SetValue('HistoryDepth', 5, 'DWord'); $k.DeleteValue('FilterRules'); $k.SetValue('DestructiveFilter', 1, 'DWord'); $k.SetValue('EulaAccepted', 1, 'DWord') } finally { $k.Dispose() }
    Restore-EstratoProcmonSettings $anterior
    $k = $hkcu.OpenSubKey($chaveTeste)
    try {
        Conferir ($k.GetValue('HistoryDepth') -eq 199 -and (@($k.GetValue('FilterRules')) -join ',') -eq '1,2,3') 'Os valores anteriores do Process Monitor não voltaram.'
        Conferir ($null -eq $k.GetValue('DestructiveFilter') -and $k.GetValue('EulaAccepted') -eq 1) 'Valor criado pela sessão ficou, ou a aceitação da licença saiu.'
    } finally { $k.Dispose() }
    $hkcu.DeleteSubKeyTree($chaveTeste)
    $anterior = Save-EstratoProcmonSettings $chaveTeste
    $k = $hkcu.CreateSubKey($chaveTeste)
    try { $k.SetValue('FilterRules', [byte[]](9), 'Binary'); $k.SetValue('EulaAccepted', 1, 'DWord') } finally { $k.Dispose() }
    Restore-EstratoProcmonSettings $anterior
    $k = $hkcu.OpenSubKey($chaveTeste)
    try { Conferir (($k.GetValueNames() -join ',') -eq 'EulaAccepted') 'Uma configuração criada numa conta sem Process Monitor ficou para o usuário.' } finally { $k.Dispose() }
    $hkcu.DeleteSubKeyTree($chaveTeste)

    # 5. Decisão da proteção de disco.
    $limites = [pscustomobject]@{ AvisoBytes = [long]100; TetoBytes = [long]200; PisoLivreBytes = [long]50 }
    Conferir ((Get-EstratoTraceGuard 99 1000 $limites).Acao -eq 'Continuar') 'Trace abaixo do aviso não continuou.'
    Conferir ((Get-EstratoTraceGuard 100 1000 $limites).Acao -eq 'Avisar') 'Trace no limiar não avisou.'
    Conferir ((Get-EstratoTraceGuard 200 1000 $limites).Acao -eq 'Parar') 'Trace no teto não parou.'
    $piso = Get-EstratoTraceGuard 0 49 $limites
    Conferir ($piso.Acao -eq 'Parar' -and $piso.Motivo -match 'abaixo do mínimo') 'Disco abaixo do piso não parou a captura.'

    # 6. Espera da árvore com medição: um aviso por sessão; parada assim que o limite é atingido.
    function ArvoreFalsa([int]$fim) {
        $a = [pscustomobject]@{ Chamadas = 0; Fim = $fim }
        $a | Add-Member ScriptMethod AguardarPor { param($ms) $this.Chamadas++; return ($this.Chamadas -ge $this.Fim) }
        $a
    }
    $script:avisos = [Collections.Generic.List[string]]::new()
    $script:medidas = [Collections.Generic.Queue[object]]::new()
    $medir = { $script:medidas.Dequeue() }
    $avisar = { param($texto) $script:avisos.Add($texto) }
    foreach ($t in 50,150,160,170) { $script:medidas.Enqueue([pscustomobject]@{ TraceBytes = [long]$t; LivreBytes = [long]1000 }) }
    $arvore = ArvoreFalsa 5
    $r = Wait-EstratoTree -Tree $arvore -Medir $medir -Limites $limites -Avisar $avisar -IntervaloMs 1
    Conferir ($null -eq $r -and $script:avisos.Count -eq 1 -and $arvore.Chamadas -eq 5) 'O aviso não saiu uma única vez numa árvore que terminou abaixo do teto.'
    $script:avisos.Clear(); $script:medidas.Clear()
    foreach ($t in 50,150,250,260) { $script:medidas.Enqueue([pscustomobject]@{ TraceBytes = [long]$t; LivreBytes = [long]1000 }) }
    $arvore = ArvoreFalsa 99
    $r = Wait-EstratoTree -Tree $arvore -Medir $medir -Limites $limites -Avisar $avisar -IntervaloMs 1
    Conferir ($r.Acao -eq 'Parar' -and $arvore.Chamadas -eq 3 -and $script:avisos.Count -eq 1) 'A espera não parou no teto do trace.'
    $script:medidas.Clear(); $script:medidas.Enqueue([pscustomobject]@{ TraceBytes = [long]0; LivreBytes = [long]10 })
    $r = Wait-EstratoTree -Tree (ArvoreFalsa 99) -Medir $medir -Limites $limites -IntervaloMs 1
    Conferir ($r.Acao -eq 'Parar' -and $r.Motivo -match 'disco') 'A espera não parou com o disco abaixo do piso.'

    # 7. A árvore real devolve o controle durante a espera e guarda a saída da raiz.
    $tree = [Estrato.Captura.Arvore]::Iniciar($powershell, (Comando 'Start-Sleep -Seconds 3; exit 7'), $area)
    try {
        Conferir (!$tree.AguardarPor(300)) 'A espera não devolveu o controle com a raiz em execução.'
        $ate = [DateTime]::UtcNow.AddSeconds(60)
        while (!$tree.AguardarPor(1000)) { if ([DateTime]::UtcNow -ge $ate) { throw 'A árvore não terminou.' } }
        $tree.Aguardar()
        Conferir ($tree.Saida -eq 7 -and $tree.Amostras -gt 0) ('Saída ou amostras da árvore incorretas: ' + $tree.Saida + ' / ' + $tree.Amostras)
    } finally { $tree.Dispose() }

    # 8. A conversão para quando o XML passa do limite de leitura (sessão incompleta) ou o disco chega ao piso (falha).
    $realArgumentos = ${function:Get-EstratoProcmonArguments}
    function Escritor([string]$xml,[string]$marca) {
        "`$f=[IO.File]::Open('$xml','Create','Write','ReadWrite');[IO.File]::WriteAllText('$marca',[string]`$PID);" +
        "`$b=New-Object byte[] 65536;while(`$true){`$f.Write(`$b,0,`$b.Length);`$f.Flush();Start-Sleep -Milliseconds 100}"
    }
    $sessao = NovaSessao
    $xmlGrande = Join-Path $sessao 'eventos.xml'
    $marca = Join-Path $area ('conversor-' + [guid]::NewGuid().ToString('N'))
    # O conversor falso é um PowerShell que só faz o XML crescer.
    ${function:Get-EstratoProcmonArguments} = [scriptblock]::Create('param($Etapa,$Config,$Pml,$Xml) Comando (Escritor $Xml ''' + $marca + ''')')
    $semPiso = [pscustomobject]@{ AvisoBytes = [long]0; TetoBytes = [long]4GB; PisoLivreBytes = [long]0 }
    $r = Convert-EstratoProcmonTrace -Exe $powershell -Directory $sessao -Config 'x' -Pml 'x' -Xml $xmlGrande -Limites $semPiso -MaxXmlBytes 300KB
    Conferir ([IO.File]::Exists($marca)) 'O conversor falso não iniciou.'
    $auxiliares.Add([int][IO.File]::ReadAllText($marca))
    Conferir (!$r.Concluida -and $r.Aviso -match 'passou de' -and ([IO.FileInfo]::new($xmlGrande)).Length -gt 300KB) ('A conversão não parou no limite do XML: ' + $r.Aviso)
    Conferir (!(Get-Process -Id ([int][IO.File]::ReadAllText($marca)) -ErrorAction SilentlyContinue)) 'O conversor continuou em execução depois do limite do XML.'
    Remove-EstratoPrivateTemp $sessao -EsperaSegundos 5
    $sessao = NovaSessao
    $marca = Join-Path $area ('conversor-' + [guid]::NewGuid().ToString('N'))
    ${function:Get-EstratoProcmonArguments} = [scriptblock]::Create('param($Etapa,$Config,$Pml,$Xml) Comando (Escritor $Xml ''' + $marca + ''')')
    $semEspaco = [pscustomobject]@{ AvisoBytes = [long]1GB; TetoBytes = [long]4GB; PisoLivreBytes = [long]1 -shl 62 }
    $erro = $null
    try { $null = Convert-EstratoProcmonTrace -Exe $powershell -Directory $sessao -Config 'x' -Pml 'x' -Xml (Join-Path $sessao 'eventos.xml') -Limites $semEspaco -MaxXmlBytes 1GB } catch { $erro = $_.Exception.Message }
    if ([IO.File]::Exists($marca)) { $auxiliares.Add([int][IO.File]::ReadAllText($marca)) }
    Conferir ($erro -match 'abaixo do mínimo' -and $erro -match 'conversão foi encerrada') ('A conversão não parou com o disco abaixo do piso: ' + $erro)
    Conferir (!(Get-Process -Id ([int][IO.File]::ReadAllText($marca)) -ErrorAction SilentlyContinue)) 'O conversor continuou em execução com o disco abaixo do piso.'
    Remove-EstratoPrivateTemp $sessao -EsperaSegundos 5
    ${function:Get-EstratoProcmonArguments} = $realArgumentos

    # 9. A sessão carrega a configuração na captura e na conversão, guarda a do usuário antes e a devolve no fim.
    function Assert-EstratoAdministrator {}
    function Get-EstratoProcmon([string]$Caminho) { return $Caminho }
    function Get-EstratoBackupDirectory([string]$Requested) { return $area }
    function New-EstratoPrivateTemp { NovaSessao }
    $script:ordem = [Collections.Generic.List[string]]::new()
    $script:capturaArgs = $null; $script:pmcNaCaptura = $null; $script:devolvida = $null
    function Save-EstratoProcmonSettings { $script:ordem.Add('guardar'); [pscustomobject]@{ Marca = 'anterior' } }
    function Restore-EstratoProcmonSettings($Anterior) { $script:ordem.Add('devolver'); $script:devolvida = $Anterior }
    # Test-VolumesSemLetra.ps1 cobre o mapa; aqui só a fotografia antes da captura.
    function Get-EstratoVolumes { $script:ordem.Add('volumes'); $null }
    function Start-EstratoProcmonCapture([string]$Exe,[string]$ArgsLine) {
        $script:ordem.Add('capturar'); $script:capturaArgs = $ArgsLine
        if ($ArgsLine -match '/LoadConfig "([^"]+)"' -and [IO.File]::Exists($Matches[1])) { $script:pmcNaCaptura = [IO.File]::ReadAllBytes($Matches[1]) }
        $falso = [pscustomobject]@{ HasExited = $false }
        $falso | Add-Member ScriptMethod Dispose { }
        $falso
    }
    function Invoke-EstratoProcmon([string]$Exe,[string]$ArgsLine,[int]$TimeoutSec,[scriptblock]$Vigia) {
        if ($ArgsLine -eq '/WaitForIdle') { throw 'Fim do roteiro de teste.' }
    }
    $setup = Join-Path $area 'instalador-teste.exe'
    [IO.File]::WriteAllBytes($setup, [byte[]](0x4D, 0x5A))
    $erro = $null
    try { $null = New-EstratoInstallation -Installer $setup -Procmon (Join-Path $area 'Procmon64.exe') -FileRoots @($area) -AcceptProcmonLicense -LimitesTrace $semPiso -WarningAction SilentlyContinue }
    catch { $erro = $_.Exception.Message }
    Conferir ($erro -eq 'Fim do roteiro de teste.') ('A sessão falhou antes da captura: ' + $erro)
    Conferir ($script:capturaArgs -match '^/AcceptEula /Quiet /Minimized /LoadConfig "[^"]+\\estrato\.pmc" /BackingFile "[^"]+\\eventos\.pml"$' -and $script:capturaArgs -notmatch '/NoFilter') ('A captura não carregou a configuração do DatFrag: ' + $script:capturaArgs)
    Conferir ($script:pmcNaCaptura -and [Convert]::ToBase64String($script:pmcNaCaptura) -eq [Convert]::ToBase64String($padrao)) 'A captura não usou o .pmc padrão do DatFrag.'
    Conferir (($script:ordem -join ',') -eq 'guardar,volumes,capturar,devolver' -and $script:devolvida.Marca -eq 'anterior') ('A configuração do usuário não foi guardada antes e devolvida no fim, ou os volumes não foram lidos antes da captura: ' + ($script:ordem -join ','))
    # Sem espaço para o registro, a sessão nem inicia o Process Monitor.
    $script:ordem.Clear(); $erro = $null
    try { $null = New-EstratoInstallation -Installer $setup -Procmon (Join-Path $area 'Procmon64.exe') -FileRoots @($area) -LimitesTrace $semEspaco -WarningAction SilentlyContinue }
    catch { $erro = $_.Exception.Message }
    Conferir ($erro -match 'precisa de pelo menos' -and $script:ordem.Count -eq 0) ('A sessão começou sem espaço em disco: ' + $erro)
    # A conversão reaplica o filtro.
    $script:conversaoArgs = $null
    function Invoke-EstratoProcmon([string]$Exe,[string]$ArgsLine,[int]$TimeoutSec,[scriptblock]$Vigia) { $script:conversaoArgs = $ArgsLine }
    $sessao = NovaSessao
    $r = Convert-EstratoProcmonTrace -Exe 'Procmon64.exe' -Directory $sessao -Config (Join-Path $sessao 'estrato.pmc') -Pml (Join-Path $sessao 'eventos.pml') -Xml (Join-Path $sessao 'eventos.xml') -Limites (Get-EstratoTraceLimits)
    Conferir ($r.Concluida -and $script:conversaoArgs -eq (Get-EstratoProcmonArguments -Etapa Conversao -Config (Join-Path $sessao 'estrato.pmc') -Pml (Join-Path $sessao 'eventos.pml') -Xml (Join-Path $sessao 'eventos.xml'))) ('A conversão não reaplicou o filtro: ' + $script:conversaoArgs)
    'PASS: filtro só com operações ignoradas pelo leitor, formato do .pmc, captura e conversão filtradas, configuração do usuário devolvida e proteção de disco na captura e na conversão.'
} finally {
    foreach ($id in $auxiliares) { Get-Process -Id $id -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
    $env:TEMP = $tempAnterior
    $env:TMP = $tmpAnterior
    $hkcu = [Microsoft.Win32.Registry]::CurrentUser
    $qa = $hkcu.OpenSubKey('Software\DatFrag-QA', $true)
    if ($qa) {
        try { $qa.DeleteSubKeyTree((Split-Path -Leaf $chaveTeste), $false) } finally { $qa.Dispose() }
        $qa = $hkcu.OpenSubKey('Software\DatFrag-QA')
        $vazia = $qa -and !$qa.SubKeyCount -and !$qa.ValueCount
        if ($qa) { $qa.Dispose() }
        if ($vazia) { $hkcu.DeleteSubKey('Software\DatFrag-QA', $false) }
    }
    $real = [IO.Path]::GetFullPath($area)
    if ([IO.Path]::GetDirectoryName($real) -ne $baseTemp -or [IO.Path]::GetFileName($real) -ne $nomeDaArea) { throw 'Área de teste fora da raiz esperada.' }
    # O teste só cria arquivos e diretórios comuns nesta área. Um processo auxiliar pode demorar a soltá-la,
    # e a falha na limpeza não pode esconder a falha do teste.
    $apagada = $false
    for ($tentativa = 0; $tentativa -lt 30 -and !$apagada; $tentativa++) {
        try { Remove-Item -LiteralPath $real -Recurse -Force -ErrorAction Stop; $apagada = $true } catch { Start-Sleep -Milliseconds 500 }
    }
    if (!$apagada) { Write-Warning ('Não foi possível apagar a área de teste ' + $real + '.') }
}
