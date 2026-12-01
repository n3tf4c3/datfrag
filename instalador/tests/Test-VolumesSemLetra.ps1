#requires -Version 5.1
# Volumes sem letra. O Process Monitor só troca o dispositivo pela letra; volumes montados numa pasta,
# a partição EFI e a de recuperação chegam como \Device\HarddiskVolumeN. Com o mapa de volumes da sessão,
# o leitor traduz o volume montado numa pasta, ignora o que outros processos gravam em volume sem letra
# nem pasta e continua invalidando a sessão quando a árvore grava ali, no próprio volume ou num
# dispositivo fora do mapa. Sem o mapa, vale a regra anterior: todo caminho de dispositivo invalida.
$ErrorActionPreference = 'Stop'
$produto = Split-Path -Parent $PSScriptRoot
$baseTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$nomeDaArea = 'datfrag-teste-volumes-' + [guid]::NewGuid().ToString('N')
$area = [IO.Directory]::CreateDirectory((Join-Path $baseTemp $nomeDaArea)).FullName
try {
    . (Join-Path $produto 'Sessao.ps1')
    Initialize-EstratoLeitorXml
    function Conferir([bool]$condicao,[string]$mensagem) { if (!$condicao) { throw $mensagem } }
    $conta = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    function Processo([int]$indice,[int]$id,[int]$indicePai,[int]$idPai,[string]$nome,[string]$imagem,[long]$inicio,[long]$fim) {
        "<process><ProcessIndex>$indice</ProcessIndex><ProcessId>$id</ProcessId><ParentProcessIndex>$indicePai</ParentProcessIndex><ParentProcessId>$idPai</ParentProcessId><ProcessName>$nome</ProcessName><ImagePath>$imagem</ImagePath><CreateTime>$inicio</CreateTime><FinishTime>$fim</FinishTime><Is64bit>1</Is64bit><Owner>$conta</Owner></process>"
    }
    function Evento([int]$indice,[int]$id,[string]$nome,[string]$op,[string]$path = '',[string]$detalhe = '',[string]$res = 'SUCCESS') {
        "<event><ProcessIndex>$indice</ProcessIndex><Time_of_Day>1</Time_of_Day><Process_Name>$nome</Process_Name><PID>$id</PID><Operation>$op</Operation><Path>$path</Path><Result>$res</Result><Detail>$detalhe</Detail></event>"
    }
    $tabela = (Processo 10 123 51 500 setup.exe 'C:\Programas\setup.exe' 1000 2000) +
        (Processo 11 124 10 123 child.exe 'C:\Programas\child.exe' 1005 1990) +
        (Processo 20 500 99 1 user.exe 'C:\Programas\user.exe' 10 9999) +
        (Processo 30 $PID 99 9 coletor.exe 'C:\Programas\coletor.exe' 10 10000) +
        (Processo 31 4 99 9 System 'System' 10 10000) +
        (Processo 50 3360 99 9 TiWorker.exe 'C:\Windows\WinSxS\TiWorker.exe' 10 10000) +
        (Processo 51 4584 99 9 svchost.exe 'C:\Windows\System32\svchost.exe' 10 10000)

    # O trace de referência fica todo em C:\Prova\, a pasta onde o volume 5 está montado no mapa.
    # A sonda do coletor fica fora dela, com letra, como na sessão real.
    $pacote = 'C:\Prova\programa.exe'
    $fence = 'C:\Fora\fim.probe'
    $paginacao = 'Offset: 0, Length: 16, I/O Flags: Non-cached, Paging I/O, Synchronous Paging I/O'
    $guidPasta = 'Volume{55555555-5555-5555-5555-555555555555}'
    $guidEfi = 'Volume{11111111-1111-1111-1111-111111111111}'
    $volumes = @{
        '\Device\HarddiskVolume1' = @(); $guidEfi = @()
        '\Device\HarddiskVolume3' = @('C:\'); 'Volume{33333333-3333-3333-3333-333333333333}' = @('C:\')
        '\Device\HarddiskVolume5' = @('C:\Prova\'); $guidPasta = @('C:\Prova\')
    }
    $inicio = (Evento 20 500 user.exe WriteFile 'C:\Prova\concorrente') +
        (Evento 10 123 setup.exe 'Process Start') + (Evento 11 124 child.exe 'Process Start')
    $vida = (Evento 11 124 child.exe WriteFile 'C:\Prova\concorrente') +
        (Evento 11 124 child.exe CreateFile $pacote 'Disposition: Create, OpenResult: Created') +
        (Evento 11 124 child.exe WriteFile $pacote 'Offset: 0, Length: 16') +
        (Evento 11 124 child.exe CreateFile 'C:\Prova\outro.txt' 'Disposition: Create, OpenResult: Created') +
        (Evento 11 124 child.exe SetRenameInformationFile 'C:\Prova\velho.txt' 'ReplaceIfExists: False, FileName: C:\Prova\novo.txt') +
        (Evento 11 124 child.exe SetDispositionInformationFile 'C:\Prova\apagado.txt' 'Delete: True') +
        (Evento 10 123 setup.exe RegSetValue 'HKCU\Software\Prova\Valor' 'Type: REG_DWORD, Length: 4, Data: 2')
    $saidas = (Evento 11 124 child.exe 'Process Exit' '' 'Exit Status: 0') + (Evento 10 123 setup.exe 'Process Exit' '' 'Exit Status: 0')
    $depois = Evento 20 500 user.exe WriteFile 'C:\Prova\outro.txt'
    $descarga = (Evento 31 4 System WriteFile $pacote $paginacao) +
        (Evento 31 4 System SetEndOfFileInformationFile $pacote 'EndOfFile: 16') +
        (Evento 31 4 System CreateFileMapping $pacote 'SyncType: SyncTypeOther')
    $sonda = Evento 30 $PID coletor.exe WriteFile $fence
    function Trace([string]$durante = '',[string]$aposSaida = '') { $inicio + $durante + $vida + $saidas + $depois + $aposSaida + $descarga + $sonda }
    # Outro processo abre o pacote para escrita depois da árvore: a escrita integral perde a autoridade.
    $abertura = Evento 20 500 user.exe CreateFile $pacote 'Desired Access: Generic Write, Disposition: Open, OpenResult: Opened'
    $xml = Join-Path $area 'volumes.xml'
    function Ler([string]$eventos,[Collections.IDictionary]$mapa) {
        [IO.File]::WriteAllText($xml, "<procmon><processlist>$tabela</processlist><eventlist>$eventos</eventlist></procmon>")
        if ($mapa) { Get-EstratoEvidencia -Xml $xml -RaizPid 123 -RaizNome setup.exe -CapturaIntegral -FimInventario $fence -Volumes $mapa }
        else { Get-EstratoEvidencia -Xml $xml -RaizPid 123 -RaizNome setup.exe -CapturaIntegral -FimInventario $fence }
    }
    function Canonico($r) {
        $linhas = [Collections.Generic.List[string]]::new()
        $linhas.Add('integra=' + $r.integra)
        foreach ($a in $r.avisos) { $linhas.Add('aviso=' + $a) }
        foreach ($i in $r.itens) {
            $linhas.Add('item=' + (@($i.alvo,$i.kind,$i.caminho,$i.chave,$i.nomeValor,$i.acao,$i.chaveEstado,$i.anterior,$i.destino,$i.motivo,$i.conflito,$i.metadados,
                (@($i.processos) -join ','),(@($i.terceiros) -join ','),(@($i.operacoes) -join ','),$i.tamanhoDescarga,$i.amostraAntesDaPaginacao,$i.observacao,$i.ioSistema) -join '|'))
        }
        foreach ($k in $r.mapa.Keys) { $linhas.Add('mapa=' + $k + '|' + $r.mapa[$k].Owned + '|' + $r.mapa[$k].Foreign) }
        foreach ($k in $r.congelados.Keys) { $linhas.Add('congelado=' + $k) }
        foreach ($k in $r.candidatosPacote.Keys) { $c = $r.candidatosPacote[$k]; $linhas.Add('pacote=' + $k + '|' + $c.tamanhoDescarga + '|' + $c.amostraAntesDaPaginacao) }
        $ordenadas = [string[]]$linhas.ToArray()
        [Array]::Sort($ordenadas, [StringComparer]::Ordinal)
        $ordenadas -join "`n"
    }
    function Dispositivo([string]$eventos,[string]$volume) {
        $eventos.Replace('<Path>C:\Prova\', '<Path>' + $volume + '\').Replace('FileName: C:\Prova\', 'FileName: ' + $volume + '\')
    }
    function Aviso($r,[string]$trecho) { @($r.avisos | Where-Object { $_ -like ('*' + $trecho + '*') }).Count -gt 0 }

    # 1. Referência: o trace exercita autoria, conflito de terceiro, renomeação, exclusão e a escrita integral do pacote.
    $base = Ler (Trace) $volumes
    $esperado = Canonico $base
    Conferir $base.integra ('O trace de referência não ficou íntegro: ' + ($base.avisos -join ' '))
    Conferir ($base.mapa['F|C:\Prova\outro.txt'].Foreign -and $base.mapa['F|C:\Prova\concorrente'].Foreign) 'O trace de referência não produziu os conflitos de terceiro.'
    Conferir ($base.candidatosPacote.ContainsKey('F|' + $pacote)) 'O trace de referência não produziu a escrita integral do pacote.'
    $comAbertura = Ler (Trace '' $abertura) $volumes
    Conferir (!$comAbertura.candidatosPacote.ContainsKey('F|' + $pacote)) 'A abertura do pacote por outro processo não tirou a autoridade da escrita integral.'

    # 2. Volume montado numa pasta, sem letra: o caminho de dispositivo vira o caminho DOS, com o mesmo resultado,
    # pelo nome do dispositivo e pelo Volume{guid}, inclusive na abertura do pacote por terceiro.
    foreach ($volume in '\Device\HarddiskVolume5', ('\\?\' + $guidPasta), ('\??\' + $guidPasta)) {
        Conferir ((Canonico (Ler (Dispositivo (Trace) $volume) $volumes)) -eq $esperado) ('O caminho de dispositivo do volume montado numa pasta mudou a evidência: ' + $volume)
        Conferir ((Canonico (Ler (Dispositivo (Trace '' $abertura) $volume) $volumes)) -eq (Canonico $comAbertura)) ('A abertura do pacote por caminho de dispositivo não foi correlacionada: ' + $volume)
    }
    # Sem o mapa, ou com o volume fora dele, vale a regra anterior.
    $semMapa = Ler (Dispositivo (Trace) '\Device\HarddiskVolume5') $null
    Conferir (!$semMapa.integra -and (Aviso $semMapa 'Alias de volume')) 'Sem o mapa de volumes, o caminho de dispositivo deixou de invalidar a sessão.'
    $semVolume5 = @{ '\Device\HarddiskVolume1' = @(); '\Device\HarddiskVolume3' = @('C:\') }
    Conferir (!(Ler (Dispositivo (Trace) '\Device\HarddiskVolume5') $semVolume5).integra) 'Um volume fora do mapa foi aceito.'
    # Entrada malformada no mapa não vale.
    foreach ($ruim in @('Prova\'), @('C:\Prova'), @('\\servidor\Prova\'), 'C:\Prova\..\Outro\') {
        $r = Ler (Dispositivo (Trace) '\Device\HarddiskVolume5') @{ '\Device\HarddiskVolume5' = $ruim }
        Conferir (!$r.integra -and (Aviso $r 'Alias de volume')) ('Uma pasta de montagem malformada foi aceita: ' + ($ruim -join ';'))
    }

    # 3. Manutenção do Windows na partição EFI (sem letra nem pasta): outros processos gravam ali sem efeito na sessão.
    $efiDispositivo = (Evento 50 3360 TiWorker.exe WriteFile '\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD' 'Offset: 0, Length: 4096') +
        (Evento 31 4 System WriteFile '\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD.LOG' $paginacao) +
        (Evento 31 4 System WriteFile '\Device\HarddiskVolume1' 'Offset: 8192, Length: 4096') +
        (Evento 51 4584 svchost.exe WriteFile '\Device\HarddiskVolume1' 'Offset: 0, Length: 512') +
        (Evento 50 3360 TiWorker.exe CreateFile '\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD.tmp' 'Disposition: Create, OpenResult: Created') +
        (Evento 50 3360 TiWorker.exe SetRenameInformationFile '\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD.tmp' 'ReplaceIfExists: True, FileName: \Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD')
    $efi = $efiDispositivo + (Evento 50 3360 TiWorker.exe WriteFile ('\\?\' + $guidEfi + '\EFI\Microsoft\Recovery\BCD'))
    Conferir ((Canonico (Ler (Trace $efi) $volumes)) -eq $esperado) 'A gravação de outros processos na partição EFI mudou a evidência.'
    Conferir ((Canonico (Ler (Trace '' $efi) $volumes)) -eq $esperado) 'A gravação de outros processos na partição EFI depois da árvore mudou a evidência.'
    Conferir (!(Ler (Trace $efiDispositivo) $null).integra) 'Sem o mapa de volumes, a gravação na partição EFI deixou de invalidar a sessão.'
    # O volume com letra, inteiro, é tratado como C: hoje: outro processo não muda a sessão.
    $volumeC = Evento 51 4584 svchost.exe WriteFile '\Device\HarddiskVolume3' 'Offset: 0, Length: 512'
    Conferir ((Canonico (Ler (Trace $volumeC) $volumes)) -eq $esperado) 'A gravação de outro processo no volume C: inteiro mudou a evidência.'

    # 4. A árvore gravando num volume sem letra nem pasta, ou no próprio volume, continua invalidando.
    foreach ($caso in @(
        @{ e = (Evento 11 124 child.exe WriteFile '\Device\HarddiskVolume1\EFI\Prova\x.bin'); m = 'volume sem letra' },
        @{ e = (Evento 11 124 child.exe CreateFile ('\??\' + $guidEfi + '\Prova\y.bin') 'Disposition: Create, OpenResult: Created'); m = 'volume sem letra' },
        @{ e = (Evento 11 124 child.exe SetRenameInformationFile 'C:\Prova\movido.txt' 'ReplaceIfExists: False, FileName: \Device\HarddiskVolume1\movido.txt'); m = 'volume sem letra' },
        @{ e = (Evento 11 124 child.exe WriteFile '\Device\HarddiskVolume3' 'Offset: 0, Length: 512'); m = 'diretamente num volume' },
        @{ e = (Evento 11 124 child.exe WriteFile '\Device\HarddiskVolume5' 'Offset: 0, Length: 512'); m = 'diretamente num volume' }
    )) {
        $r = Ler ($inicio + $vida + $caso.e + $saidas + $depois + $descarga + $sonda) $volumes
        Conferir (!$r.integra -and (Aviso $r $caso.m)) ('A gravação da árvore fora dos volumes acompanhados não invalidou a sessão: ' + $caso.e)
    }

    # 5. Dispositivos fora do mapa continuam invalidando, inclusive os de nome parecido com um volume do mapa.
    foreach ($desconhecido in '\Device\HarddiskVolume10\EFI\x', '\Device\HarddiskVolume1x\EFI\x', '\Device\HarddiskVolumeShadowCopy2\Prova\x',
        'Volume{99999999-9999-9999-9999-999999999999}\x') {
        $r = Ler (Trace (Evento 50 3360 TiWorker.exe WriteFile $desconhecido)) $volumes
        Conferir (!$r.integra -and (Aviso $r 'Alias de volume')) ('Um dispositivo fora do mapa foi aceito: ' + $desconhecido)
    }

    # 6. Só os volumes com as mesmas pastas no início e no fim da sessão entram no mapa.
    $antes = @{ A = @('C:\'); B = @(); D = @('E:\'); F = @('C:\Montagem\', 'G:\') ; R = @('relativo\') }
    $depoisDaSessao = @{ A = @('C:\'); B = @('F:\'); E = @(); F = @('G:\', 'c:\montagem\'); R = @('relativo\') }
    $estaveis = [Estrato.Captura.LeitorXml]::VolumesEstaveis($antes, $depoisDaSessao)
    Conferir ((@($estaveis.Keys | Sort-Object) -join ',') -eq 'A,F') ('O mapa estável aceitou volume alterado, ausente ou malformado: ' + (@($estaveis.Keys) -join ','))
    Conferir ((@($estaveis['A']) -join ';') -eq 'C:\' -and (@($estaveis['F']) -join ';') -eq 'G:\;C:\Montagem\') ('O mapa estável mudou as pastas: ' + (@($estaveis['F']) -join ';'))
    Conferir ([Estrato.Captura.LeitorXml]::VolumesEstaveis($null, $depoisDaSessao).Count -eq 0 -and [Estrato.Captura.LeitorXml]::VolumesEstaveis($antes, $null).Count -eq 0) 'Sem uma das fotografias, o mapa estável não ficou vazio.'

    # 7. A enumeração do Windows devolve o volume do sistema pelo dispositivo e pelo Volume{guid}, com a letra.
    $sistema = Get-EstratoVolumes
    $raizSistema = $env:SystemDrive + '\'
    $comLetra = @($sistema.Keys | Where-Object { @($sistema[$_]) -contains $raizSistema })
    Conferir (@($comLetra | Where-Object { $_ -like '\Device\*' }).Count -ge 1 -and @($comLetra | Where-Object { $_ -like 'Volume{*}' }).Count -ge 1) ('O volume do sistema não apareceu no mapa: ' + ($comLetra -join ','))
    $estavelDoSistema = [Estrato.Captura.LeitorXml]::VolumesEstaveis($sistema, (Get-EstratoVolumes))
    Conferir ($estavelDoSistema.Count -eq $sistema.Count) 'Duas leituras seguidas dos volumes do Windows divergiram.'
    # Sem mapa passado pela sessão, o leitor não consulta o Windows: o dispositivo do próprio C: continua invalidando.
    $dispositivoSistema = @($comLetra | Where-Object { $_ -like '\Device\*' })[0]
    $r = Ler (Trace (Evento 20 500 user.exe WriteFile ($dispositivoSistema + '\Prova\externo.txt'))) $null
    Conferir (!$r.integra -and (Aviso $r 'Alias de volume')) ('Sem o mapa da sessão, o leitor usou os volumes do Windows: ' + $dispositivoSistema)
    Conferir (Ler (Trace (Evento 20 500 user.exe WriteFile ($dispositivoSistema + '\Prova\externo.txt'))) $sistema).integra 'Com o mapa do Windows, o dispositivo do C: não foi traduzido.'
    'PASS: volumes montados em pasta traduzidos, volumes sem letra ignorados para terceiros e bloqueados para a árvore, dispositivos fora do mapa e mapa instável continuam invalidando.'
} finally {
    $real = [IO.Path]::GetFullPath($area)
    if ([IO.Path]::GetDirectoryName($real) -ne $baseTemp -or [IO.Path]::GetFileName($real) -ne $nomeDaArea) { throw 'Área de teste fora da raiz esperada.' }
    Remove-Item -LiteralPath $real -Recurse -Force -ErrorAction SilentlyContinue
}
