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
    $mount=Ler $tabela ($ev+(Evento 20 500 user.exe RegRestoreKey 'HKCU\Software\Prova'))
    Assert ($mount.integra -and !$mount.mapa['R|HKCU64\Software\Prova|Valor'].Owned -and $mount.mapa['F|C:\Prova\criado'].Owned) 'Restauração indireta do Registro não ficou isolada na chave afetada'
    $tFence=$tabela+(Processo 30 $PID 99 9 coletor.exe 10 10000)+(Processo 31 4 99 9 System 10 10000)
    $fp='C:\Prova\programa.exe';$fence='C:\Prova\fim.probe'
    $created=(Evento 10 123 setup.exe CreateFile $fp 'Disposition: Create, OpenResult: Created')
    $base=$ev.Replace((Evento 10 123 setup.exe 'Process Exit'),($created+(Evento 10 123 setup.exe 'Process Exit')))
    $probe=Evento 30 $PID coletor.exe WriteFile $fence
    $paging=Evento 31 4 System WriteFile $fp 'Offset: 0, Length: 16, I/O Flags: Non-cached, Paging I/O, Synchronous Paging I/O'
    function Janela([string]$events) {
        [IO.File]::WriteAllText($arquivoTeste, "<procmon><processlist>$tFence</processlist><eventlist>$events</eventlist></procmon>")
        Get-EstratoEvidencia -Xml $arquivoTeste -RaizPid 123 -RaizNome setup.exe -CapturaIntegral -FimInventario $fence
    }
    $r=Janela ($base+$probe+$paging)
    Assert ($r.mapa['F|'+$fp].Foreign -and $r.congelados.ContainsKey('F|'+$fp)) 'A descarga após a sonda requer validação independente do arquivo'
    $r=Janela ($base+$paging+$probe)
    Assert (!$r.congelados.ContainsKey('F|'+$fp)) 'Escrita antes da sonda não pode ser dispensada'
    $r=Janela ($base+$probe+$paging+(Evento 20 500 user.exe WriteFile $fp))
    Assert (!$r.congelados.ContainsKey('F|'+$fp)) 'Gravação de outro aplicativo após a sonda não pode ser dispensada'
    $r=Ler $tabela $ev $false
    Assert (!$r.integra -and !$r.mapa['F|C:\Prova\criado'].Owned) 'XML isolado autorizou inversão'
    $r=Ler ($tabela+(Processo 32 123 90 9 setup.exe 3000 3500)) $ev
    Assert (!$r.integra) 'Raiz reutilizada sem criação foi aceita'
    $r=Ler $tabela ($ev+(Evento 11 124 child.exe WriteFile C:\Prova\tardio))
    Assert (!$r.integra) 'Operação após saída foi aceita'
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
