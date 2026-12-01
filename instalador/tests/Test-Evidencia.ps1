#requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Evidencia.ps1')
# Test-EstratoProbes. Sessao.ps1 também carrega Evidencia.ps1.
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Sessao.ps1')
$baseTemp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$pasta=[IO.Directory]::CreateDirectory((Join-Path $baseTemp ('estrato-evidencia-qa-'+[guid]::NewGuid().ToString('N'))))
$arquivoTeste=Join-Path $pasta.FullName 'prova-sintetica.xml'
$xmlSondas=Join-Path $pasta.FullName 'sondas.xml'
$xmlGrande=Join-Path $pasta.FullName 'trace-grande.xml'
$xmlExcedente=Join-Path $pasta.FullName 'trace-excedente.xml'
try {
    $conta = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    function Processo([int]$indice,[int]$id,[int]$indicePai,[int]$idPai,[string]$nome,[long]$inicio = 1000,[long]$fim=2000) {
        return "<process><ProcessIndex>$indice</ProcessIndex><ProcessId>$id</ProcessId><ParentProcessIndex>$indicePai</ParentProcessIndex><ParentProcessId>$idPai</ParentProcessId><ProcessName>$nome</ProcessName><CreateTime>$inicio</CreateTime><FinishTime>$fim</FinishTime><Is64bit>1</Is64bit><Owner>$conta</Owner></process>"
    }
    function Evento([int]$indice,[int]$id,[string]$nome,[string]$op,[string]$path='', [string]$detalhe='', [string]$res='SUCCESS') {
        return "<event><ProcessIndex>$indice</ProcessIndex><PID>$id</PID><Process_Name>$nome</Process_Name><Operation>$op</Operation><Path>$path</Path><Detail>$detalhe</Detail><Result>$res</Result></event>"
    }
    function Ler([string]$tabela,[string]$eventos,[bool]$captura=$true) {
        [IO.File]::WriteAllText($arquivoTeste, "<procmon><processlist>$tabela</processlist><eventlist>$eventos</eventlist></procmon>")
        return Get-EstratoEvidencia -Xml $arquivoTeste -RaizPid 123 -RaizNome setup.exe -CapturaIntegral:$captura
    }
    function Assert([bool]$ok,[string]$msg){ if(!$ok){throw $msg} }
    $tabela=(Processo 10 123 51 500 setup.exe) + (Processo 11 124 10 123 child.exe 1005 1990) + (Processo 20 500 99 1 user.exe 10 9999)
    $ev=(Evento 20 500 user.exe WriteFile C:\Prova\concorrente)
    $ev+=(Evento 10 123 setup.exe 'Process Start')
    $ev+=(Evento 11 124 child.exe 'Process Start')
    $ev+=(Evento 11 124 child.exe WriteFile C:\Prova\concorrente)
    $ev+=(Evento 11 124 child.exe WriteFile C:\Prova\criado)
    $ev+=(Evento 11 124 child.exe CreateFile C:\Prova\apenas_aberto "Desired Access: Write, Disposition: OpenIf, OpenResult: Opened")
    $ev+=(Evento 11 124 child.exe CreateFile C:\Prova\rejeitado "" "ACCESS DENIED")
    $ev+=(Evento 10 123 setup.exe RegSetValue 'HKCU\Software\Prova\Valor' 'Type: REG_DWORD, Length: 4, Data: 2')
    $ev+=(Evento 20 500 user.exe RegSetInfoKey 'HKCU\Software\Prova' 'KeySetInformationClass: KeySetHandleTagsInformation, Length: 0')
    $ev+=(Evento 10 123 setup.exe RegSetValue 'HKLM\Software\Prova\Compartilhado')
    $ev+=(Evento 20 500 user.exe RegDeleteKey 'HKLM\Software\Prova')
    $ev+=(Evento 11 124 child.exe 'Process Exit')
    $ev+=(Evento 10 123 setup.exe 'Process Exit')
    $r=Ler $tabela $ev
    Assert $r.integra ("Sessão íntegra esperada: " + ($r.avisos -join ','))
    Assert ($r.processos.Count -eq 2) 'Árvore do instalador incorreta'
    Assert $r.mapa['F|C:\Prova\concorrente'].Foreign 'Escritor anterior de terceiro passou'
    Assert $r.mapa['F|C:\Prova\criado'].Owned 'Escrita filial perdida'
    Assert $r.mapa['R|HKLM64\Software\Prova|Compartilhado'].Foreign 'RegDeleteKey concorrente no pai não bloqueou'
    Assert $r.mapa['R|HKCU64\Software\Prova|Valor'].Owned 'Valor isolado não elegível'
    Assert (!$r.mapa.ContainsKey('F|C:\Prova\apenas_aberto')) 'Acesso de gravação foi considerado mutação'
    Assert (!$r.mapa.ContainsKey('F|C:\Prova\rejeitado')) 'Open falho foi considerado mutação'
    $mount=Ler $tabela ($ev+(Evento 20 500 user.exe RegLoadKey 'HKLM\Software\OutraArea'))
    Assert ($mount.integra -and $mount.mapa['F|C:\Prova\criado'].Owned -and $mount.mapa['R|HKCU64\Software\Prova|Valor'].Owned) 'Montagem em outro ramo invalidou a captura'
    $appHive=Ler $tabela ($ev+(Evento 20 500 user.exe RegLoadKey '\REGISTRY\A')+(Evento 20 500 user.exe RegUnloadKey '\REGISTRY\A\fixture'))
    Assert ($appHive.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and $appHive.mapa['R|HKLM64\Software\Prova|Compartilhado'].Foreign) 'Hive privado afetou a autoria ou mascarou um conflito real'
    $unknownHive=Ler $tabela ($ev+(Evento 20 500 user.exe RegLoadKey '\REGISTRY\Auxiliar'))
    Assert (!$unknownHive.mapa['R|HKCU64\Software\Prova|Valor'].Owned) 'Montagem em namespace desconhecido autorizou reversão'
    function MotivoDoValor($resultado){($resultado.itens|Where-Object chaveEstado -eq 'R|HKCU64\Software\Prova|Valor').motivo}
    Assert ((MotivoDoValor $unknownHive) -eq 'Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave: user.exe (500) RegLoadKey \REGISTRY\Auxiliar.') ('O motivo não identificou a montagem: '+(MotivoDoValor $unknownHive))
    $mount=Ler $tabela ($ev+(Evento 20 500 user.exe RegRestoreKey 'HKCU\Software\Prova'))
    Assert ($mount.integra -and !$mount.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and $mount.mapa['F|C:\Prova\criado'].Owned) 'Restauração indireta do Registro não ficou isolada na chave afetada'
    $renomeada=Ler $tabela ($ev+(Evento 20 500 user.exe RegRenameKey 'HKCU\Software\Prova\Antiga'))
    Assert ((MotivoDoValor $renomeada) -eq 'Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave: user.exe (500) RegRenameKey HKCU\Software\Prova\Antiga.') ('O motivo não identificou a renomeação: '+(MotivoDoValor $renomeada))
    $semCaminho=Ler $tabela ($ev+(Evento 20 500 user.exe RegSetValue ''))
    Assert (!$semCaminho.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and (MotivoDoValor $semCaminho) -eq 'Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave: user.exe (500) gravação de Registro sem caminho no rastreamento.') ('Gravação de Registro sem caminho não foi identificada: '+(MotivoDoValor $semCaminho))
    $tFence=$tabela+(Processo 30 $PID 99 9 coletor.exe 10 10000)+(Processo 31 4 99 9 System 10 10000)
    $fp='C:\Prova\programa.exe';$fence='C:\Prova\fim.probe'
    $created=(Evento 10 123 setup.exe CreateFile $fp 'Disposition: Create, OpenResult: Created')
    $base=$ev.Replace((Evento 10 123 setup.exe 'Process Exit'),($created+(Evento 10 123 setup.exe 'Process Exit')))
    $probe=Evento 30 $PID coletor.exe WriteFile $fence
    $paging=Evento 31 4 System WriteFile $fp 'Offset: 0, Length: 16, I/O Flags: Non-cached, Paging I/O, Synchronous Paging I/O'
    function Janela([string]$events,[Collections.IDictionary]$sondas) {
        [IO.File]::WriteAllText($arquivoTeste, "<procmon><processlist>$tFence</processlist><eventlist>$events</eventlist></procmon>")
        Get-EstratoEvidencia -Xml $arquivoTeste -RaizPid 123 -RaizNome setup.exe -CapturaIntegral -FimInventario $fence -SondasAtalhos $sondas
    }
    $r=Janela ($base+$probe+$paging)
    function IoSistema($resultado){($resultado.itens|Where-Object caminho -eq $fp).ioSistema}
    Assert ((IoSistema $r) -eq 'WriteFile com Paging I/O × 1 após a sonda') 'Descarga posterior sem diagnóstico'
    Assert ($r.mapa['F|'+$fp].Foreign -and $r.congelados.ContainsKey('F|'+$fp)) 'A descarga após a sonda requer validação independente do arquivo'
    $r=Janela ($base+$paging+$probe)
    Assert ((IoSistema $r) -eq 'WriteFile com Paging I/O × 1 antes da sonda') 'Ordem da descarga incorreta'
    Assert (!$r.congelados.ContainsKey('F|'+$fp)) 'Escrita antes da sonda não pode ser dispensada'
    $r=Janela ($base+$probe+$paging+(Evento 20 500 user.exe WriteFile $fp))
    Assert (!$r.congelados.ContainsKey('F|'+$fp)) 'Gravação de outro aplicativo após a sonda não pode ser dispensada'
    $semFlag=Evento 31 4 System WriteFile $fp 'I/O Flags: Non-cached, Outro campo: Paging I/O'
    $eof=Evento 31 4 System SetEndOfFileInformationFile $fp 'EndOfFile: 16'
    $escrita=Evento 10 123 setup.exe WriteFile $fp 'Offset: 0, Length: 16'
    $criadoEscrito=$base.Replace($created,$created+$escrita)
    $descarga=$paging+$eof+(Evento 31 4 System CreateFileMapping $fp 'SyncType: SyncTypeOther')+$probe
    $token='F|'+$fp
    $r=Janela ($criadoEscrito+$descarga)
    Assert ($r.mapa[$token].Foreign -and !$r.congelados.ContainsKey($token) -and $r.candidatosPacote[$token].tamanhoDescarga -eq 16) 'A escrita integral deve exigir uma prova separada do pacote.'
    $atalho='C:\Prova\7-Zip Help.lnk'
    $tokenAtalho='F|'+$atalho
    $marcaAtalho='C:\Prova\atalho-1.probe'
    $amostra=Evento 30 $PID coletor.exe WriteFile $marcaAtalho
    $sondas=@{$marcaAtalho=$atalho}
    $instalacaoAtalho=$criadoEscrito.Replace($fp,$atalho)
    $descargaAtalho=$descarga.Replace($fp,$atalho)
    $r=Janela ($instalacaoAtalho+$amostra+$descargaAtalho) $sondas
    Assert ($r.candidatosPacote[$tokenAtalho].amostraAntesDaPaginacao -and $r.mapa[$tokenAtalho].Foreign) 'A sonda entre a escrita completa e a paginação deveria comprovar a ordem, sem autorizar sozinha.'
    foreach($eventosAtalho in @(
        ($instalacaoAtalho+($paging.Replace($fp,$atalho))+$amostra+($eof.Replace($fp,$atalho))+$probe),
        ($instalacaoAtalho.Replace($escrita.Replace($fp,$atalho),$amostra+$escrita.Replace($fp,$atalho))+$descargaAtalho),
        ($instalacaoAtalho+$amostra+$amostra+$descargaAtalho),
        ($instalacaoAtalho+(Evento 20 500 user.exe WriteFile $marcaAtalho)+$descargaAtalho)
    )){
        Assert (!(Janela $eventosAtalho $sondas).candidatosPacote[$tokenAtalho].amostraAntesDaPaginacao) 'Uma sonda tardia, prematura, duplicada ou de terceiro recebeu autoridade.'
    }
    $escritorDoAtalho=Evento 20 500 user.exe WriteFile $atalho 'Offset: 0, Length: 16'
    foreach($eventosAtalho in ($instalacaoAtalho+$escritorDoAtalho+$amostra+$descargaAtalho),
        ($instalacaoAtalho+$amostra+$descargaAtalho+$escritorDoAtalho)){
        Assert (!(Janela $eventosAtalho $sondas).candidatosPacote.ContainsKey($tokenAtalho)) 'A gravação por terceiro no atalho perdeu o bloqueio.'
    }
    foreach($extra in (Evento 20 500 user.exe WriteFile $fp 'Offset: 0, Length: 16'),
        (Evento 20 500 user.exe CreateFile $fp 'Desired Access: Generic Write, OpenResult: Opened'),
        (Evento 20 500 user.exe CreateFileMapping $fp 'PageProtection: PAGE_READWRITE' 'FILE LOCKED WITH WRITERS'),
        (Evento 31 4 System CreateFileMapping $fp 'SyncType: SyncTypeCreateSection'),
        (Evento 31 4 System WriteFile $fp 'Offset: 0, Length: 16'),
        (Evento 31 4 System SetEndOfFileInformationFile $fp 'EndOfFile: 15')){
        Assert (!(Janela ($criadoEscrito+$extra+$descarga)).candidatosPacote.ContainsKey($token)) 'Operação incompatível permitiu candidato de pacote.'
    }
    foreach($incompleta in $base,$criadoEscrito.Replace('Offset: 0, Length: 16','Offset: 1, Length: 15')){
        Assert (!(Janela ($incompleta+$descarga)).candidatosPacote.ContainsKey($token)) 'Ausência ou lacuna de escrita foi aceita.'
    }
    # O Process Monitor escreve os inteiros do detalhe com o separador de milhar do idioma do Windows.
    function Grande([string]$tamanho,[string]$pagina,[string]$fim) {
        $escritaGrande=Evento 10 123 setup.exe WriteFile $fp ('Offset: 0, Length: '+$tamanho+', Priority: Normal')
        $paginaGrande=Evento 31 4 System WriteFile $fp ('Offset: 0, Length: '+$pagina+', I/O Flags: Non-cached, Paging I/O, Priority: Normal')
        $fimGrande=Evento 31 4 System SetEndOfFileInformationFile $fp ('EndOfFile: '+$fim)
        [pscustomobject]@{
            Pacote=(Janela ($base.Replace($created,$created+$escritaGrande)+$paginaGrande+$fimGrande+$probe))
            Congelado=(Janela ($base+$probe+$paginaGrande+$fimGrande))
        }
    }
    $nbsp=[string][char]0xA0;$estreito=[string][char]0x202F
    foreach($formato in @(@('127444','131072'),@('127,444','131,072'),@('127.444','131.072'),@("127${nbsp}444","131${nbsp}072"),
        @("127${estreito}444","131${estreito}072"),@("127'444","131'072"),@('1,27,444','1,31,072'))){
        $r=Grande $formato[0] $formato[1] $formato[0]
        Assert ($r.Pacote.candidatosPacote[$token].tamanhoDescarga -eq 127444) ('A escrita integral com o número '+$formato[0]+' não virou candidata de pacote.')
        Assert ($r.Congelado.congelados[$token].tamanhoDescarga -eq 127444) ('A descarga após a sonda com o fim de arquivo '+$formato[0]+' não foi congelada.')
    }
    foreach($ambiguo in '127.44','12.7444','127,444.0','127.444,0','1.234,567','127..444','.127444','-127444','0x1F1D4','127 444 ',"١٢٧٤٤٤"){
        $r=Grande $ambiguo '131,072' $ambiguo
        Assert (!$r.Pacote.candidatosPacote.ContainsKey($token)) ('O número ambíguo '+$ambiguo+' autorizou um candidato de pacote.')
        Assert (!$r.Congelado.congelados.ContainsKey($token)) ('O fim de arquivo ambíguo '+$ambiguo+' autorizou a descarga.')
    }
    # Um tamanho maior que o escrito continua sem cobrir o arquivo, em qualquer formato.
    Assert (!(Grande '127.444' '135.168' '127.444').Pacote.candidatosPacote.ContainsKey($token)) 'Uma paginação além do último bloco escrito foi aceita.'
    Assert (!(Grande '127.444' '131.072' '127.445').Pacote.candidatosPacote.ContainsKey($token)) 'Um fim de arquivo diferente do escrito foi aceito.'
    $r=Janela ($base+$paging+$paging+$probe+$semFlag+$eof)
    Assert ((IoSistema $r) -match 'Paging I/O × 2 antes da sonda' -and (IoSistema $r) -match 'sem indicação de Paging I/O × 1 após a sonda' -and (IoSistema $r) -match 'SetEndOfFileInformationFile × 1 após a sonda') 'Contagens de operações distintas foram misturadas'
    $r=Janela ($base+$probe+$semFlag)
    Assert (!$r.congelados.ContainsKey('F|'+$fp) -and $r.mapa['F|'+$fp].Foreign) 'Texto fora do campo I/O Flags autorizou tratar gravação como descarga'
    $r=Janela ($base+$paging)
    Assert ((IoSistema $r) -match 'sonda não observada' -and !$r.congelados.ContainsKey('F|'+$fp)) 'Falta de sonda classificada como descarga validada'
    $r=Ler $tabela $ev $false
    Assert (!$r.integra -and !$r.mapa['F|C:\Prova\criado'].Owned) 'XML isolado autorizou inversão'
    $r=Ler ($tabela+(Processo 32 123 90 9 setup.exe 3000 3500)) $ev
    Assert (!$r.integra) 'Raiz reutilizada sem criação foi aceita'
    $r=Ler $tabela ($ev+(Evento 11 124 child.exe WriteFile C:\Prova\tardio))
    Assert (!$r.integra) 'Operação após saída foi aceita'
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $imagem='\Device\HarddiskVolume7\Teste\setup.exe'
    $comImagem=$tabela.Replace('<ProcessName>setup.exe</ProcessName>',('<ProcessName>setup.exe</ProcessName><ImagePath>'+$imagem+'</ImagePath>'))
    $bam='HKLM\System\CurrentControlSet\Services\bam\State\UserSettings\'+$sid+$imagem
    $registroBam=Evento 10 123 setup.exe RegSetValue $bam
    $r=Ler $comImagem ($ev+$registroBam)
    $observacao=@($r.itens|Where-Object caminho -eq $bam)
    Assert ($r.integra -and $observacao.Count -eq 1 -and $observacao[0].conflito -and !$observacao[0].chaveEstado -and $r.mapa['F|C:\Prova\criado'].Owned) 'O BAM precisa ficar visível e fora da reversão'
    foreach($inesperado in ($bam+'2'),($bam.Replace($sid,'S-1-5-19')),($bam.Replace('Volume7','Volume8'))){
        Assert (!(Ler $comImagem ($ev+(Evento 10 123 setup.exe RegSetValue $inesperado))).integra) 'Registro tardio de outra identidade foi aceito'
    }
    Assert (!(Ler $comImagem ($registroBam+$ev)).integra) 'Evento antes do início foi aceito'
    Assert (!(Ler $comImagem ($ev+(Evento 10 123 setup.exe RegDeleteValue $bam))).integra) 'Exclusão tardia foi aceita'
    $r=Ler $tabela ($ev.Replace('<PID>124</PID>','<PID>999</PID>'))
    Assert (!$r.integra) 'Evento com índice/PID incompatíveis foi aceito'
    # Serviço do Windows Installer: msiexec.exe do System32 iniciado pelo services.exe, e seus filhos.
    $sistema=[Environment]::SystemDirectory
    function ProcessoImagem([int]$indice,[int]$id,[int]$indicePai,[int]$idPai,[string]$nome,[string]$imagem,[long]$inicio,[long]$fim=0) {
        return (Processo $indice $id $indicePai $idPai $nome $inicio $fim).Replace("<ProcessName>$nome</ProcessName>","<ProcessName>$nome</ProcessName><ImagePath>$imagem</ImagePath>")
    }
    $tabelaMsi=$tabela+(ProcessoImagem 40 700 1 4 services.exe (Join-Path $sistema 'services.exe') 5)+
        (ProcessoImagem 41 900 40 700 msiexec.exe (Join-Path $sistema 'msiexec.exe') 6)+
        (ProcessoImagem 42 950 41 900 msiexec.exe (Join-Path $sistema 'msiexec.exe') 1100)+
        (ProcessoImagem 43 960 20 500 msiexec.exe (Join-Path $sistema 'msiexec.exe') 1100)+
        (ProcessoImagem 44 970 40 700 msiexec.exe 'C:\Prova\msiexec.exe' 1100)
    $durante=(Evento 41 900 msiexec.exe CreateFile 'C:\Prova\Programa\app.dll' 'Disposition: Create, OpenResult: Created')+
        (Evento 41 900 msiexec.exe WriteFile 'C:\Prova\Programa\app.dll' 'Offset: 0, Length: 16')+
        (Evento 42 950 msiexec.exe RegSetValue 'HKLM\Software\ProvaMsi\Valor' 'Type: REG_SZ, Length: 4, Data: a')+
        (Evento 43 960 msiexec.exe WriteFile 'C:\Prova\falso')+
        (Evento 44 970 msiexec.exe WriteFile 'C:\Prova\outra-imagem')+
        (Evento 41 900 msiexec.exe WriteFile 'C:\Prova\criado')
    $saidaFilho=Evento 11 124 child.exe 'Process Exit'
    $eventosMsi=(Evento 41 900 msiexec.exe WriteFile 'C:\Prova\msi-antes')+$ev.Replace($saidaFilho,$durante+$saidaFilho)+(Evento 41 900 msiexec.exe WriteFile 'C:\Prova\msi-depois')
    $r=Ler $tabelaMsi $eventosMsi
    Assert $r.integra ('A atividade do serviço MSI não pode invalidar a captura: '+($r.avisos -join ','))
    Assert (@($r.servicoMsi | ForEach-Object pid) -join ',' -eq '900,950') 'Identidade do serviço MSI ou de seu servidor de ações incorreta'
    $msi=@($r.itens | Where-Object servicoMsi)
    Assert ((@($msi | ForEach-Object caminho | Sort-Object) -join '|') -eq 'C:\Prova\Programa\app.dll|HKLM\Software\ProvaMsi\Valor') ('Itens do serviço MSI incorretos: '+(@($msi | ForEach-Object caminho) -join '|'))
    foreach($i in $msi){
        Assert ($i.conflito -and $i.motivo -and $i.processos.Count -and !$r.mapa[$i.chaveEstado].Owned -and $r.mapa[$i.chaveEstado].Foreign) 'Item do serviço MSI recebeu autoria da árvore'
    }
    Assert ((@($msi | Where-Object alvo -eq 'Arquivo')[0].acao) -eq 'criado') 'A criação pelo serviço MSI não ficou registrada'
    Assert ($r.mutacoesMsiForaDaArvore -eq 2) 'Gravações do serviço fora da vida da árvore entraram na lista'
    foreach($fora in 'F|C:\Prova\falso','F|C:\Prova\outra-imagem','F|C:\Prova\msi-antes','F|C:\Prova\msi-depois'){
        Assert (!$r.mapa.ContainsKey($fora)) ('Objeto fora do serviço MSI ou da janela foi listado: '+$fora)
    }
    $proprio=@($r.itens | Where-Object caminho -eq 'C:\Prova\criado')
    Assert ($proprio.Count -eq 1 -and !$proprio[0].servicoMsi -and $r.mapa['F|C:\Prova\criado'].Foreign) 'Item da árvore alterado pelo serviço MSI deveria ficar em conflito'
    [IO.File]::WriteAllText($arquivoTeste,'<!DOCTYPE procmon [<!ENTITY incluir "texto">]><procmon/>')
    $r=Get-EstratoEvidencia -Xml $arquivoTeste -RaizPid 123 -RaizNome setup.exe -CapturaIntegral
    Assert (!$r.integra) 'DTD foi aceito'

    # Sondas de início e fim. A conferência aceita todo XML que o LeitorXml aceita e nunca derruba a sessão.
    $idSonda=[guid]::NewGuid().ToString('N')
    $sondas=@{}
    foreach($tag in 'inicio','fim'){
        $sondas[$tag]=(Evento 30 $PID coletor.exe WriteFile ([Security.SecurityElement]::Escape((Join-Path $pasta.FullName ($tag+'.probe')))))+
            (Evento 30 $PID coletor.exe RegSetValue ('HKCU\Software\Estrato\Sondas\'+$idSonda+'\'+$tag))
    }
    $inicioTrace="<?xml version=`"1.0`" encoding=`"UTF-8`"?><procmon><processlist>$tFence</processlist><eventlist>"
    function Sondas([string]$arquivo) {
        $ok=Test-EstratoProbes $arquivo $pasta.FullName $idSonda -WarningVariable avisos -WarningAction SilentlyContinue
        $script:avisoSondas=@(foreach($aviso in $avisos){$aviso.Message})
        return $ok
    }
    [IO.File]::WriteAllText($xmlSondas,$inicioTrace+$sondas.inicio+$ev+$sondas.fim+'</eventlist></procmon>')
    Assert ((Sondas $xmlSondas) -and !$avisoSondas.Count) 'Sondas completas não foram reconhecidas.'
    [IO.File]::WriteAllText($xmlSondas,$inicioTrace+$sondas.inicio+$ev+'</eventlist></procmon>')
    Assert (!(Sondas $xmlSondas) -and !$avisoSondas.Count) 'A falta da sonda de fim foi aceita ou tratada como falha de leitura.'

    # Traces de MSI em Windows Server recém-instalado ficaram entre 579 e 597 MB. O conteúdo é ASCII: bytes = caracteres.
    $leitura=Evento 20 500 user.exe ReadFile 'C:\Prova\leitura.bin' ('Offset: 0, Length: 65536, Dados: '+('0123456789ABCDEF'*4096))
    $escritor=[IO.StreamWriter]::new($xmlGrande,$false,[Text.UTF8Encoding]::new($false),1MB)
    try {
        $escritor.Write($inicioTrace+$ev)
        for($n=[Math]::Ceiling(600000000/$leitura.Length);$n -gt 0;$n--){$escritor.Write($leitura)}
        $escritor.Write($sondas.inicio+$sondas.fim+'</eventlist></procmon>')
    } finally { $escritor.Dispose() }
    $tamanho=[IO.FileInfo]::new($xmlGrande).Length
    Assert ($tamanho -gt 512MB -and $tamanho -lt 1GB) "Trace sintético com $tamanho bytes, fora da faixa entre 512 MiB e 1 GiB."
    Assert ((Sondas $xmlGrande) -and !$avisoSondas.Count) ('Sondas depois de 512 Mi caracteres não foram conferidas. '+($avisoSondas -join ' '))
    $r=Get-EstratoEvidencia -Xml $xmlGrande -RaizPid 123 -RaizNome setup.exe -CapturaIntegral
    Assert $r.integra ('O leitor de evidência recusou o mesmo trace. '+($r.avisos -join ' '))
    [IO.File]::Delete($xmlGrande)

    # Exportação interrompida antes da sonda de fim: sessão incompleta com aviso próprio, sem exceção.
    [IO.File]::WriteAllText($xmlSondas,$inicioTrace+$sondas.inicio+$ev+'<event><PID>')
    Assert (!(Sondas $xmlSondas) -and ($avisoSondas -join ' ') -match 'não pôde ser lido') 'O XML truncado não gerou aviso próprio.'

    # Acima do limite do LeitorXml, a conferência recusa pelo tamanho, antes de ler, mesmo com as sondas presentes.
    $fluxo=[IO.File]::Create($xmlExcedente)
    try {
        $cabecalho=[Text.Encoding]::ASCII.GetBytes($inicioTrace+$sondas.inicio+$sondas.fim)
        $fluxo.Write($cabecalho,0,$cabecalho.Length)
        $fluxo.SetLength(1GB+1)
    } finally { $fluxo.Dispose() }
    Assert (!(Sondas $xmlExcedente) -and ($avisoSondas -join ' ') -match 'limite de leitura') 'O XML acima de 1 GiB não gerou aviso próprio.'
    'PASS: árvore filial, negativa de abertura e tentativa, antes/depois concorrente, integridade, PID reutilizado, saída, identidade, DTD e sondas em trace acima de 512 Mi caracteres'
} finally {
    $alvo=[IO.Path]::GetFullPath($pasta.FullName)
    if([IO.Path]::GetDirectoryName($alvo) -eq $baseTemp -and $pasta.Name -match '^estrato-evidencia-qa-[0-9a-f]{32}$') {
        foreach($gerado in $arquivoTeste,$xmlSondas,$xmlGrande,$xmlExcedente){if([IO.File]::Exists($gerado)){[IO.File]::Delete($gerado)}}
        [IO.Directory]::Delete($alvo,$false)
    }
}
