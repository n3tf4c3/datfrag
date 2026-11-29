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
    [long]$cobertos=574464,[bool]$preexistente=$false,[bool]$integra=$true,[bool]$candidato=$true){
    $path=[IO.Path]::Combine($raiz,$arquivo)
    $token='F|'+$path
    $item=[pscustomobject]@{alvo='Arquivo';caminho=$path;chaveEstado=$token;operacoes=@('criado','alterado');conflito=$true;motivo='Outro escritor';observacao=''}
    $e=@{integra=$integra;itens=@($item);congelados=@{};candidatosPacote=@{};mapa=@{}}
    $e.mapa[$token]=[pscustomobject]@{Owned=$false;Foreign=$true}
    if($candidato){$e.candidatosPacote[$token]=[pscustomobject]@{tamanhoDescarga=$cobertos}}
    $estado=@{Kind='File';Path=$path;Name='';Hash=$hash;Size=574464;Fingerprint=$hash}
    $par=@{Warnings=@();Before=$null;After=$estado}
    if($preexistente){$par.Before=$estado}
    $antes=@{Keys=@{};Values=@{};Issues=@()}
    $depois=@{Keys=@{};Values=@{};Issues=@()}
    $depois.Values['HKLM64\SOFTWARE\7-Zip|Path64']=@{Kind='RegistryValue';Type=1;Data=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($raiz+'\'+[char]0))}
    $registro=@{Aliases=@{};Before=$antes;After=$depois;Warnings=@()}
    $r=Get-EstratoAutomaticComparison $e $par $registro 'qa' -Pacote7Zip:$pacote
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
'PASS: pacote, caminho, conteúdo, cobertura, preexistência e conflito'
