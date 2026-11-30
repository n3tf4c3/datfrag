#requires -Version 5.1
# Estados em memória. Nenhuma inversa é executada.
$ErrorActionPreference='Stop'
$produto=Split-Path -Parent $PSScriptRoot
. (Join-Path $produto 'Estados.ps1')
. (Join-Path $produto 'Automatico.ps1')
$raiz='R:\DatFrag-QA\7-Zip'
$original='DC0493429FE28136FCB177A0E77C9875CBB3B0BFF5F2F8EEBA4DF302E98CEF76'
function Get-EstratoRegistryStates($Baseline,$Evidence){return $Baseline}
function Get-EstratoAutoFilePair($Baseline,$Target){return $Baseline}
function Conferir($caso,[bool]$esperado,[bool]$pacote=$true,[string]$arquivo='7z.exe',[string]$hash=$original,
    [long]$cobertos=-1,[bool]$preexistente=$false,[bool]$integra=$true,[bool]$candidato=$true,
    [bool]$amostraAntes=$false,[bool]$amostraConfere=$false){
    $path=[IO.Path]::Combine($raiz,$arquivo)
    $token='F|'+$path
    $tamanho=if([IO.Path]::GetExtension($arquivo) -eq '.lnk'){1529}else{574464}
    if($cobertos -lt 0){$cobertos=$tamanho}
    $item=[pscustomobject]@{alvo='Arquivo';caminho=$path;chaveEstado=$token;operacoes=@('criado','alterado');conflito=$true;motivo='Outro escritor';observacao=''}
    $e=@{integra=$integra;itens=@($item);congelados=@{};candidatosPacote=@{};mapa=@{}}
    $e.mapa[$token]=[pscustomobject]@{Owned=$false;Foreign=$true}
    if($candidato){$e.candidatosPacote[$token]=[pscustomobject]@{tamanhoDescarga=$cobertos;amostraAntesDaPaginacao=$amostraAntes}}
    $estado=@{Kind='File';Path=$path;Name='';Hash=$hash;Size=$tamanho;Fingerprint=$hash}
    $par=@{Warnings=@();Before=$null;After=$estado}
    if($preexistente){$par.Before=$estado}
    $antes=@{Keys=@{};Values=@{};Issues=@()}
    $depois=@{Keys=@{};Values=@{};Issues=@()}
    $depois.Values['HKLM64\SOFTWARE\7-Zip|Path64']=@{Kind='RegistryValue';Type=1;Data=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($raiz+'\'+[char]0))}
    $registro=@{Aliases=@{};Before=$antes;After=$depois;Warnings=@()}
    $atalhos=[pscustomobject]@{Confere=$amostraConfere}
    $atalhos | Add-Member ScriptMethod Matches {param($estadoFinal) $this.Confere -and $null -ne $estadoFinal}
    $r=Get-EstratoAutomaticComparison $e $par $registro 'qa' -Pacote7Zip:$pacote -Atalhos $atalhos
    if($r.Authority.Objetos.ContainsKey($token) -ne $esperado){throw ('Autorização incorreta em '+$caso)}
}
Conferir 'conteúdo do pacote' $true
Conferir 'instalador diferente' $false -pacote $false
Conferir 'mesmo nome, outros bytes' $false -hash ('0'*64)
Conferir 'mesmos bytes em outro caminho' $false -arquivo 'sub\7z.exe'
Conferir 'escrita parcial' $false -cobertos 16
Conferir 'arquivo já existente' $false -preexistente $true
Conferir 'captura incompleta' $false -integra $false
Conferir 'escritor externo com bytes idênticos' $false -candidato $false
Conferir 'atalho gerado fora do pacote' $false -arquivo '7-Zip Help.lnk'
Conferir 'atalho com amostra anterior compatível' $true -arquivo '7-Zip Help.lnk' -amostraAntes $true -amostraConfere $true
Conferir 'atalho com amostra tardia' $false -arquivo '7-Zip Help.lnk' -amostraConfere $true
Conferir 'atalho com identidade ou conteúdo divergente' $false -arquivo '7-Zip Help.lnk' -amostraAntes $true
Conferir 'atalho de um instalador diferente' $false -arquivo '7-Zip Help.lnk' -amostraAntes $true -amostraConfere $true -pacote $false
Conferir 'atalho com escrita concorrente' $false -arquivo '7-Zip Help.lnk' -amostraAntes $true -amostraConfere $true -candidato $false
Conferir 'atalho já existente apesar da amostra' $false -arquivo '7-Zip Help.lnk' -amostraAntes $true -amostraConfere $true -preexistente $true

# O catálogo exige autoria durante a instalação e um marcador para a revisão posterior.
foreach($vista in '32','64'){
    $chave="HKLM$vista\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved"
    $nome='{23170F69-40C1-278A-1000-000100020000}'
    $token='R|'+$chave+'|'+$nome
    $antes=@{Keys=@{};Values=@{};Issues=@()}
    $depois=@{Keys=@{};Values=@{};Issues=@()}
    $depois.Values[$chave+'|'+$nome]=@{Kind='RegistryValue';Path=$chave;Name=$nome;Fingerprint='valor observado'}
    $registro=@{Aliases=@{};Blocked=@{};Before=$antes;After=$depois;Warnings=@()}
    $item=[pscustomobject]@{alvo='Registro';caminho=$chave+'\'+$nome;chave=$chave;chaveEstado=$token;motivo='';conflito=$false}
    $e=@{integra=$true;itens=@($item);congelados=@{};candidatosPacote=@{};mapa=@{}}
    $e.mapa[$token]=[pscustomobject]@{Owned=$true;Foreign=$false}
    $r=Get-EstratoAutomaticComparison $e @{Warnings=@()} $registro 'qa'
    if($r.Changes.Count -ne 1 -or $r.Changes[0].Eligible -or !$r.Changes[0].Reason -or $r.Authority.Objetos.ContainsKey($token)){
        throw "O registro de extensão de $vista bits deve aparecer somente para inspeção."
    }
    $registro.Blocked=@{}
    $r=Get-EstratoAutomaticComparison $e @{Warnings=@()} $registro 'qa' -ApprovedMarker ('Approved-'+[guid]::NewGuid().ToString('N'))
    if(!$r.Changes[0].Eligible -or !$r.Authority.Objetos.ContainsKey($token)){throw 'Faltou o candidato para revisão posterior.'}
    $e.mapa[$token].Foreign=$true
    $r=Get-EstratoAutomaticComparison $e @{Warnings=@()} $registro 'qa' -ApprovedMarker ('Approved-'+[guid]::NewGuid().ToString('N'))
    if($r.Changes[0].Eligible -or $r.Authority.Objetos.ContainsKey($token)){throw 'O rastreamento posterior não pode autorizar autoria mista.'}
}
# Serviço do Windows Installer: vínculo pelo log de Aplicativo e itens só para revisão.
$s=[TimeSpan]::TicksPerSecond
$arvoreMsi=@([pscustomobject]@{pid=3556;inicioFileTime=1000*$s;fimFileTime=1050*$s})
$servicoMsi=@([pscustomobject]@{pid=900})
function T([int]$id,[long]$registro,[long]$segundo,[int]$cliente,[string]$pacote='C:\QA\7z2606-x64.msi'){
    [pscustomobject]@{Id=$id;Registro=$registro;Utc=$segundo*$s;ClientePid=$cliente;Pacote=$pacote;Escritor=900}
}
$inicioT=T 1040 10 1001 3556
$fimT=T 1042 20 1040 3556
$casos=[ordered]@{
    'transação da árvore'=@{t=@($inicioT,$fimT);ok=$true}
    'sem eventos'=@{t=@();ok=$false}
    'outro cliente durante a sessão'=@{t=@($inicioT,(T 1040 12 1010 4000 'C:\Outro.msi'),(T 1042 14 1020 4000 'C:\Outro.msi'),$fimT);ok=$false}
    'sem término'=@{t=@($inicioT);ok=$false}
    'término depois da árvore'=@{t=@($inicioT,(T 1042 20 1051 3556));ok=$false}
    'término de transação anterior'=@{t=@((T 1042 5 1002 3556 'C:\Anterior.msi'),$inicioT,$fimT);ok=$false}
    'PID reaproveitado antes do início'=@{t=@((T 1040 3 999 3556),$fimT);ok=$false}
    'pacote diferente no término'=@{t=@($inicioT,(T 1042 20 1040 3556 'C:\Outro.msi'));ok=$false}
    'evento gravado fora do serviço'=@{t=@($inicioT,((T 1042 20 1040 3556) | ForEach-Object {$_.Escritor=4444;$_}));ok=$false}
}
foreach($nome in $casos.Keys){
    $v=Resolve-EstratoMsiLink $casos[$nome].t $arvoreMsi $servicoMsi ''
    if(($v.Estado -eq 'Vinculada') -ne $casos[$nome].ok -or !$v.Motivo){throw ('Vínculo MSI incorreto: '+$nome+' -> '+$v.Estado+' · '+$v.Motivo)}
}
$v=Resolve-EstratoMsiLink @($inicioT,$fimT) $arvoreMsi $servicoMsi 'acesso negado'
if($v.Estado -eq 'Vinculada'){throw 'Falha de leitura do log não pode comprovar vínculo.'}
# Leitura do log: o Windows PowerShell 5.1 trata StartTime como hora local, mesmo com Kind Utc.
# Formato observado na VM: pacote, PID do cliente e quatro "(NULL)"; o escritor é o serviço.
$script:filtroLido=$null
function Get-WinEvent{param([hashtable]$FilterHashtable,$ErrorAction)
    $script:filtroLido=$FilterHashtable
    $propriedade={param($v)[pscustomobject]@{Value=$v}}
    [pscustomobject]@{Id=1040;RecordId=28;ProcessId=3144;TimeCreated=[DateTime]::new(2026,11,30,20,28,42,654,'Utc')
        Properties=@((& $propriedade 'C:\QA\7z2606-x64.msi'),(& $propriedade '6120'),(& $propriedade '(NULL)'),(& $propriedade '(NULL)'))}
}
$desde=[DateTime]::new(2026,11,30,20,28,41,197,'Utc')
$lidas=@(Get-EstratoMsiTransactions $desde)
if($script:filtroLido.StartTime.Kind -ne 'Local' -or $script:filtroLido.StartTime -ne $desde.ToLocalTime().AddSeconds(-5) -or
   $script:filtroLido.LogName -ne 'Application' -or $script:filtroLido.ProviderName -ne 'MsiInstaller'){throw 'Filtro do log de Aplicativo com início incorreto.'}
if($lidas.Count -ne 1 -or $lidas[0].ClientePid -ne 6120 -or $lidas[0].Escritor -ne 3144 -or $lidas[0].Pacote -ne 'C:\QA\7z2606-x64.msi' -or
   $lidas[0].Utc -ne [DateTime]::new(2026,11,30,20,28,42,654,'Utc').ToFileTimeUtc()){throw 'Evento 1040 interpretado incorretamente.'}
Remove-Item Function:\Get-WinEvent

$codigo='{23170F69-40C1-2702-2606-000001000000}'
$chaveDesinstalar='HKLM64\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\'+$codigo
$arquivoMsi='C:\Program Files\7-Zip\7z.dll'
function ItemMsi([string]$alvo,[string]$token,[string]$caminho,[string]$chave='',[string]$nome='',[string]$kind='file',[string]$observacao=''){
    [pscustomobject]@{alvo=$alvo;kind=$kind;caminho=$caminho;chave=$chave;nomeValor=$nome;chaveEstado=$token;servicoMsi=$true;conflito=$true;
        motivo='Gravado pelo serviço Windows Installer, fora da árvore acompanhada.';operacoes=@('criado');observacao=$observacao}
}
# O serviço roda como SYSTEM: o HKCU dele não é o do usuário que a fotografia leu.
$chaveRm='HKCU64\SOFTWARE\Microsoft\RestartManager\Session0000'
$itensMsi=@(
    (ItemMsi 'Arquivo' ('F|'+$arquivoMsi) $arquivoMsi),
    (ItemMsi 'Registro' ('R|'+$chaveDesinstalar+'|DisplayName') ($chaveDesinstalar+'\DisplayName') $chaveDesinstalar 'DisplayName' 'value'),
    (ItemMsi 'Arquivo' 'F|C:\Windows\Installer\4ad27.msi' 'C:\Windows\Installer\4ad27.msi'),
    (ItemMsi 'Registro' ('R|'+$chaveRm+'|Owner') ($chaveRm+'\Owner') $chaveRm 'Owner' 'value' 'HKCU de uma identidade diferente ou não identificada no rastreamento.')
)
function Get-EstratoObservedFilePair($Baseline,[string]$Path){
    if($Path -like 'C:\Windows\*'){return [pscustomobject]@{Issue='Área protegida do Windows.'}}
    [pscustomobject]@{Issue='';Before=$null;After=@{Kind='File';Path=$Path;Name='';Hash='AB';Size=10;Fingerprint='arquivo-msi'}}
}
function Get-EstratoObservedRegistryPair($Baseline,$Item){
    $dados=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('7-Zip 26.06 (x64 edition)'+[char]0))
    [pscustomobject]@{Issue='';Bucket='Values';StateKey=$Item.chaveEstado.Substring(2);Before=$null
        After=@{Kind='RegistryValue';Path=$Item.chave;Name=$Item.nomeValor;Type=1;Data=$dados;Fingerprint='valor-msi'}}
}
function CompararMsi([bool]$integra,$vinculo){
    $e=@{integra=$integra;itens=$itensMsi;congelados=@{};candidatosPacote=@{};mapa=@{}}
    foreach($i in $itensMsi){$i.motivo='Gravado pelo serviço Windows Installer, fora da árvore acompanhada.';$e.mapa[$i.chaveEstado]=[pscustomobject]@{Owned=$false;Foreign=$true}}
    $registro=@{Aliases=@{};Blocked=@{};Before=@{Keys=@{};Values=@{};Issues=@()};After=@{Keys=@{};Values=@{};Issues=@()};Warnings=@()}
    Get-EstratoAutomaticComparison $e @{Warnings=@()} $registro 'qa' -Msi $vinculo
}
$vinculada=Resolve-EstratoMsiLink @($inicioT,$fimT) $arvoreMsi $servicoMsi ''
$r=CompararMsi $true $vinculada
$observados=@($r.Changes | Where-Object Origem -eq 'ServicoMsi')
if($observados.Count -ne 2 -or @($r.Changes).Count -ne 2){throw ('Diferenças do serviço MSI esperadas: 2, obtidas: '+@($r.Changes).Count)}
if(@($observados | Where-Object {$_.Eligible -or $_.Reason -notmatch 'cliente PID 3556'}).Count -or $r.Authority.Objetos.Count){throw 'Item do serviço MSI ficou elegível ou entrou no catálogo.'}
if(@($r.Items).Count -ne 4 -or @($r.Items | Where-Object {$_.motivo -notmatch 'Windows Installer'}).Count){throw 'Itens observados do serviço MSI sem motivo.'}
if($r.Msi.Estado -ne 'Vinculada' -or $r.Msi.Itens -ne 4 -or $r.Msi.Diferencas -ne 2 -or $r.Msi.Produtos[0].Codigo -ne $codigo -or $r.Msi.Produtos[0].Nome -ne '7-Zip 26.06 (x64 edition)'){
    throw 'Resumo do produto MSI incorreto.'
}
if(@($r.Warnings | Where-Object {$_ -match 'pela metade'}).Count -ne 1){throw 'Aviso sobre o registro do produto ausente.'}
$semVinculo=Resolve-EstratoMsiLink @() $arvoreMsi $servicoMsi ''
$r=CompararMsi $true $semVinculo
if($r.Msi.Estado -ne 'SemVinculo' -or @($r.Changes | Where-Object {$_.Eligible -or $_.Reason -notmatch 'sem vínculo'}).Count -or $r.Authority.Objetos.Count){throw 'Itens sem vínculo precisam de motivo próprio.'}
$r=CompararMsi $false $vinculada
if(@($r.Changes).Count -or @($r.Items).Count -ne 4){throw 'Captura incompleta deve listar os itens do serviço sem diferenças.'}
'PASS: pacote, caminho, conteúdo, cobertura, preexistência, conflito e serviço do Windows Installer'
