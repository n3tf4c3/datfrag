#requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Evidencia.ps1')
$baseTemp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$pasta=[IO.Directory]::CreateDirectory((Join-Path $baseTemp ('estrato-evidencia-qa-'+[guid]::NewGuid().ToString('N'))))
$arquivoTeste=Join-Path $pasta.FullName 'prova-sintetica.xml'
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
    $mount=Ler $tabela ($ev+(Evento 20 500 user.exe RegRestoreKey 'HKCU\Software\Prova'))
    Assert ($mount.integra -and !$mount.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and $mount.mapa['F|C:\Prova\criado'].Owned) 'Restauração indireta do Registro não ficou isolada na chave afetada'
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
    [IO.File]::WriteAllText($arquivoTeste,'<!DOCTYPE procmon [<!ENTITY incluir "texto">]><procmon/>')
    $r=Get-EstratoEvidencia -Xml $arquivoTeste -RaizPid 123 -RaizNome setup.exe -CapturaIntegral
    Assert (!$r.integra) 'DTD foi aceito'
    'PASS: árvore filial, negativa de abertura e tentativa, antes/depois concorrente, integridade, PID reutilizado, saída, identidade e DTD'
} finally {
    $alvo=[IO.Path]::GetFullPath($pasta.FullName)
    if([IO.Path]::GetDirectoryName($alvo) -eq $baseTemp -and $pasta.Name -match '^estrato-evidencia-qa-[0-9a-f]{32}$') {
        if([IO.File]::Exists($arquivoTeste)){[IO.File]::Delete($arquivoTeste)}
        [IO.Directory]::Delete($alvo,$false)
    }
}
