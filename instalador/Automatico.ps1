#requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArquivosAuto.ps1')
. (Join-Path $PSScriptRoot 'RegistroAuto.ps1')
$hash7Zip2606='9B697F65ECC2D9B0152F5EE96D72DDE522A7827690349D9307935DACF40F42EC'

function New-EstratoAutomaticState([string]$Id) {
    [pscustomobject]@{
        Id=$Id; Version=1; Modo='Automatico'; FileRoots=@(); RegistryRoots=@()
        Files=@{}; Keys=@{}; Values=@{}; Issues=@()
    }
}

function Get-EstratoAutomaticComparison($Evidence,$FileBaseline,$RegistryBaseline,[string]$Id,[switch]$Pacote7Zip,[string]$ApprovedMarker,$Atalhos,$Msi) {
    $before=New-EstratoAutomaticState $Id
    $after=New-EstratoAutomaticState $Id
    $warnings=@($FileBaseline.Warnings)
    $keys=@{}
    $items=[Collections.Generic.List[object]]::new()
    $msiItems=[Collections.Generic.List[object]]::new()
    $retained=0L
    $reg=Get-EstratoRegistryStates -Baseline $RegistryBaseline -Evidence $Evidence
    $hashPorCaminho=@{}
    $instalado=$reg.After.Values['HKLM64\SOFTWARE\7-Zip|Path64']
    if($Pacote7Zip -and $Evidence.integra -and $instalado.Type -eq 1 -and $instalado.Data){
        try{
            $raiz=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($instalado.Data)).TrimEnd([char]0).TrimEnd('\')
            $texto=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '7zip-26.06-x64.json')).Replace([string][char]13,'')
            if([Estrato.Reversao.Native]::Digest($texto) -ne 'E530A521F23BE5FBE2AD612B503ECFB08EC667ABD5AE26BC57DB72BF4D068535'){
                throw 'A referência de conteúdo do pacote 7-Zip divergiu.'
            }
            if($raiz -match '^[A-Za-z]:\\' -and [IO.Path]::GetFullPath($raiz) -eq $raiz){
                $manifesto=$texto|ConvertFrom-Json
                foreach($entrada in $manifesto.PSObject.Properties){$hashPorCaminho[[IO.Path]::Combine($raiz,$entrada.Name)]=$entrada.Value}
            }
        }catch{$hashPorCaminho.Clear();$warnings+=('Comparação com o pacote indisponível. '+$_.Exception.GetBaseException().Message)}
    }
    $warnings+=@($reg.Warnings)
    foreach($side in 'Before','After'){
        $state=if($side -eq 'Before'){$before}else{$after}
        $state.Keys=$reg.$side.Keys
        $state.Values=$reg.$side.Values
        $state.Issues=@($reg.$side.Issues)
    }
    foreach($item in $Evidence.itens){
        $token=[string]$item.chaveEstado
        if($token -and $reg.Aliases -and $reg.Aliases.ContainsKey($token)){continue}
        $items.Add($item)
        # Windows Installer service writes are shown for review and never reach the catalog.
        if($item.servicoMsi){$msiItems.Add($item);continue}
        if(!$Evidence.integra){
            if(!$item.motivo){$item.motivo='A captura completa da árvore não pôde ser confirmada.'}
            continue
        }
        if(!$token){continue}
        $proof=$Evidence.mapa[$token]
        $target=$item
        $frozen=$Evidence.congelados[$token]
        $candidato=$Evidence.candidatosPacote[$token]
        $porPacote=$false
        $porAtalho=$false
        if($frozen -and $FileBaseline.MatchesFrozenCreation($frozen.PSObject.BaseObject)){
            # Physical paging after the fingerprint was sealed can be matched to
            # that exact file. Ordinary writes, even after the seal, remain conflicts.
            $target=$frozen
        }elseif($hashPorCaminho.ContainsKey($item.caminho) -and $candidato){
            $target=$candidato
            $porPacote=$true
        }elseif($Pacote7Zip -and $Atalhos -and $candidato -and $candidato.amostraAntesDaPaginacao){
            $target=$candidato
            $porAtalho=$true
        }elseif($item.conflito){
            if($frozen){$item.motivo='A criação e a identidade do arquivo não puderam ser confirmadas antes e depois da descarga.'}
            elseif($candidato -and [IO.Path]::GetExtension($item.caminho) -eq '.lnk'){
                $item.motivo='O instalador gravou o atalho e o Windows registrou paginação. Falta uma amostra independente dos bytes antes da paginação.'
            }
            continue
        }
        if($target -eq $item -and (!$proof.Owned -or $proof.Foreign)){continue}
        if($item.alvo -eq 'Registro'){
            if($reg.Blocked.ContainsKey($token)){$item.motivo=$reg.Blocked[$token];continue}
            if(!$ApprovedMarker -and [Estrato.Reversao.Native]::IsApprovedExtensionList($item.chave)){
                $item.motivo='Após a captura, outro processo pode registrar a mesma extensão com dados idênticos. O histórico não distingue essa gravação.'
                $reg.Blocked[$token]=$item.motivo
                continue
            }
        }elseif($item.alvo -eq 'Arquivo'){
            try {
                $pair=Get-EstratoAutoFilePair -Baseline $FileBaseline -Target $target
                if($pair.Issue){throw [string]$pair.Issue}
                if(!$pair.Before -and $pair.After.Kind -eq 'File' -and $hashPorCaminho.ContainsKey($item.caminho) -and
                   $pair.After.Hash -ne $hashPorCaminho[$item.caminho]){
                    $proof.Owned=$false;$proof.Foreign=$true;$item.conflito=$true
                    throw 'O conteúdo final divergiu do arquivo do pacote oficial do 7-Zip.'
                }
                if($target -ne $item){
                    if($pair.Before -or !$pair.After -or $pair.After.Kind -ne 'File' -or
                        ($target.tamanhoDescarga -ge 0 -and $pair.After.Size -ne $target.tamanhoDescarga)){
                        throw 'O estado do arquivo divergiu da criação e do tamanho registrados.'
                    }
                    if($porAtalho -and !$Atalhos.Matches($pair.After)){
                        throw 'A identidade ou os bytes do atalho divergem da amostra anterior à paginação.'
                    }
                    $proof.Owned=$true;$proof.Foreign=$false;$item.conflito=$false;$item.motivo=''
                    if($porPacote){
                        $item.observacao='Criação e escrita integral pela árvore do instalador. SHA-256 conferido no pacote 7-Zip 26.06 x64. O PID 4 registrou paginação.'
                    }elseif($porAtalho){
                        $item.observacao='Criação e escrita integral pela árvore do instalador. Identidade e SHA-256 conferidos com a amostra anterior à paginação do PID 4.'
                    }else{$item.observacao='Arquivo conferido antes e depois da descarga de cache do Windows. Processos da descarga: '+($item.terceiros -join ', ')}
                }
                if(!$pair.Before -and $pair.After -and @($item.operacoes)[0] -ne 'criado'){
                    throw 'A primeira operação registrada neste caminho não comprovou a criação do objeto ausente na cópia anterior.'
                }
                if($pair.Before -and !$pair.After -and $item.operacoes -notcontains 'removido'){
                    throw 'A remoção não foi confirmada pelo rastreamento.'
                }
                if($pair.Before -and $null -ne $pair.Before.Data){
                    if($retained+[long]$pair.Before.Size -gt 256MB){throw 'Os dados anteriores deste arquivo excedem o espaço restante no cofre da sessão.'}
                    $retained+=[long]$pair.Before.Size
                }
                if($pair.Before){$before.Files[$item.caminho]=$pair.Before}
                if($pair.After){$after.Files[$item.caminho]=$pair.After}
            } catch { $item.motivo=$_.Exception.GetBaseException().Message;continue }
        }else{continue}
        $keys[$token]=$true
    }
    $changes=@(Get-EstratoChanges -Before $before -After $after -Evidence $Evidence.mapa)
    # Only exact observed and independently covered objects may be passed to undo.
    # The encrypted catalog carries no directory-wide permissions in automatic mode.
    $catalog=@{}
    foreach($c in $changes){
        $token=switch($c.Kind){
            'RegistryValue'{'R|'+$c.Path+'|'+$c.Name}
            'RegistryKey'{'K|'+$c.Path}
            default{'F|'+$c.Path}
        }
        if(!$keys.ContainsKey($token)){
            $c.Eligible=$false
            if($reg.Blocked -and $reg.Blocked.ContainsKey($token)){$c.Reason=$reg.Blocked[$token]}
            elseif(!$c.Reason){$c.Reason='Cobertura do objeto não confirmada.'}
        }
        if($c.Eligible){$catalog[$token]=$true}
    }
    $msiSummary=$null
    if($msiItems.Count){
        $observed=@(Get-EstratoMsiObservedChanges $Evidence $FileBaseline $RegistryBaseline $Id $msiItems $Msi)
        $changes+=$observed
        $msiSummary=Get-EstratoMsiSummary $Msi $msiItems.Count $observed
        $warnings+=$msiSummary.Aviso
    }
    [pscustomobject]@{
        Changes=$changes; Items=$items.ToArray(); Warnings=$warnings+@($before.Issues)+@($after.Issues)
        Authority=[pscustomobject]@{Id=$Id;Modo='Automatico';FileRoots=@();RegistryRoots=@();Objetos=$catalog}
        Msi=$msiSummary
    }
}

# Windows Installer runs the execute sequence in its own service (msiexec.exe started by
# services.exe), outside the job object of the launched tree. Event 1040 opens and 1042 closes
# each transaction in the Application log, with the PID of the client that requested it.
function Get-EstratoMsiTransactions([datetime]$Desde,[string]$Path) {
    # Windows PowerShell 5.1 reads StartTime as local time even when Kind is Utc.
    $filter=@{ProviderName='MsiInstaller';Id=1040,1042;StartTime=$Desde.ToLocalTime().AddSeconds(-5)}
    if($Path){$filter.Path=$Path}else{$filter.LogName='Application'}
    $events=@()
    try{$events=@(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop)}
    catch{if($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*'){throw}}
    foreach($e in $events | Sort-Object RecordId){
        $values=@($e.Properties | ForEach-Object {[string]$_.Value})
        $client=0
        $digits=@($values | Where-Object {$_ -match '^\d{1,10}$'})
        if($digits.Count -eq 1){$client=[int]$digits[0]}
        [pscustomobject]@{
            Id=[int]$e.Id; Registro=[long]$e.RecordId; Utc=$e.TimeCreated.ToUniversalTime().ToFileTimeUtc()
            ClientePid=$client; Pacote=[string]$values[0]; Escritor=[int]$e.ProcessId
        }
    }
}

# The link holds only when every transaction seen during the session was requested by a tree
# process that was alive at that moment, and each one began and ended inside the session.
function Resolve-EstratoMsiLink($Transacoes,$Arvore,$Servico,[string]$Erro) {
    $servicePids=@($Servico | ForEach-Object {[int]$_.pid})
    $result=[pscustomobject]@{Estado='SemVinculo';Motivo='';Transacoes=@();Servico=$servicePids;ClientePids=@()}
    if($Erro){$result.Motivo='O log de Aplicativo não pôde ser lido: '+$Erro;return $result}
    $tree=@($Arvore | Where-Object {$_.inicioFileTime -gt 0})
    if(!$tree.Count){$result.Motivo='A árvore não tem horários de processo.';return $result}
    $start=($tree | Measure-Object inicioFileTime -Minimum).Minimum
    $alive=@($tree | Where-Object {$_.fimFileTime -le 0})
    $end=if($alive.Count){[long]::MaxValue}else{($tree | Measure-Object fimFileTime -Maximum).Maximum}
    # A wider window only adds foreign transactions to the check.
    $margin=2*[TimeSpan]::TicksPerSecond
    $seen=@($Transacoes | Where-Object {$_.Utc -ge $start-$margin -and ($end -eq [long]::MaxValue -or $_.Utc -le $end+$margin)} | Sort-Object Registro)
    $result.Transacoes=$seen
    $begins=@($seen | Where-Object Id -eq 1040)
    if(!$begins.Count){$result.Motivo='O log de Aplicativo não registrou uma transação do Windows Installer durante a sessão.';return $result}
    # The service writes both events itself. Its PID comes from the process table of the trace.
    $forged=@($seen | Where-Object {$servicePids -notcontains [int]$_.Escritor})
    if($forged.Count){
        $result.Motivo='Um evento de transação foi gravado por um processo diferente do serviço Windows Installer observado no rastreamento (PID '+$forged[0].Escritor+').'
        return $result
    }
    $clients=@()
    foreach($b in $begins){
        $owner=@($tree | Where-Object {$_.pid -eq $b.ClientePid -and $_.inicioFileTime -le $b.Utc -and ($_.fimFileTime -le 0 -or $b.Utc -le $_.fimFileTime)})
        if($b.ClientePid -le 0 -or !$owner.Count){
            $result.Motivo='Uma transação do Windows Installer pedida por outro processo (PID '+$b.ClientePid+') ocorreu durante a sessão.'
            return $result
        }
        $close=@($seen | Where-Object {$_.Id -eq 1042 -and $_.Registro -gt $b.Registro -and $_.ClientePid -eq $b.ClientePid -and $_.Pacote -eq $b.Pacote})
        if(!$close.Count -or ($end -ne [long]::MaxValue -and $close[0].Utc -gt $end)){
            $result.Motivo='Uma transação da árvore não registrou o término dentro da sessão.'
            return $result
        }
        $clients+=$b.ClientePid
    }
    foreach($c in @($seen | Where-Object Id -eq 1042)){
        if(!@($begins | Where-Object {$_.Registro -lt $c.Registro -and $_.ClientePid -eq $c.ClientePid -and $_.Pacote -eq $c.Pacote}).Count){
            $result.Motivo='Uma transação do Windows Installer iniciada antes da sessão terminou durante ela.'
            return $result
        }
    }
    $result.Estado='Vinculada'
    $result.ClientePids=@($clients | Select-Object -Unique)
    $result.Motivo='Transação pedida pela árvore (cliente PID '+($result.ClientePids -join ', ')+').'
    return $result
}

function Get-EstratoMsiReason($Msi) {
    if($Msi -and $Msi.Estado -eq 'Vinculada'){
        return ('Gravado pelo serviço Windows Installer na transação pedida pela árvore (cliente PID '+($Msi.ClientePids -join ', ')+'). Para remover o produto, use o desinstalador do Windows.')
    }
    'Gravado pelo serviço Windows Installer, sem vínculo comprovado com a árvore acompanhada.'
}

function Get-EstratoMsiObservedChanges($Evidence,$FileBaseline,$RegistryBaseline,[string]$Id,$Items,$Msi) {
    $reason=Get-EstratoMsiReason $Msi
    $before=New-EstratoAutomaticState $Id
    $after=New-EstratoAutomaticState $Id
    foreach($item in $Items){
        $item.motivo=$reason
        # A parser caveat (HKCU of another identity, WOW64 or Classes view, alternate stream)
        # means the baseline may hold a different object. Keep the observation only.
        if(!$Evidence.integra -or !$item.chaveEstado -or $item.observacao){continue}
        if($item.alvo -eq 'Arquivo'){
            $pair=Get-EstratoObservedFilePair -Baseline $FileBaseline -Path $item.caminho
            if($pair.Issue){continue}
            if($pair.Before){$before.Files[$item.caminho]=$pair.Before}
            if($pair.After){$after.Files[$item.caminho]=$pair.After}
        }elseif($item.alvo -eq 'Registro'){
            $pair=Get-EstratoObservedRegistryPair -Baseline $RegistryBaseline -Item $item
            if($pair.Issue){continue}
            if($pair.Before){$before.($pair.Bucket)[$pair.StateKey]=$pair.Before}
            if($pair.After){$after.($pair.Bucket)[$pair.StateKey]=$pair.After}
        }
    }
    foreach($c in @(Get-EstratoChanges -Before $before -After $after -Evidence $Evidence.mapa)){
        $c.Eligible=$false
        $c.Reason=$reason
        $c | Add-Member NoteProperty Origem 'ServicoMsi'
        $c
    }
}

function Get-EstratoMsiSummary($Msi,[int]$Count,$Observed) {
    $products=@()
    foreach($c in @($Observed | Where-Object {$_.Kind -eq 'RegistryValue' -and $_.Name -eq 'DisplayName' -and $_.After -and $_.After.Type -eq 1 -and $_.After.Data})){
        if($c.Path -notmatch '^HK(?:CU|LM)(?:32|64)\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\(\{[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}\})$'){continue}
        $name=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($c.After.Data)).TrimEnd([char]0) -replace '[\p{C}]',''
        $products+=[pscustomobject]@{Codigo=$Matches[1].ToUpperInvariant();Nome=$name}
    }
    $linked=$Msi -and $Msi.Estado -eq 'Vinculada'
    $notice=if($linked){
        'O serviço Windows Installer gravou '+$Count+' item(ns) na transação pedida por esta sessão. Eles aparecem como não elegíveis: o registro do produto no Windows Installer fica fora do catálogo, e desfazer só uma parte deixaria o produto registrado pela metade. Para remover o produto, use o desinstalador do Windows.'
    }else{
        $why=if($Msi -and $Msi.Motivo){' '+$Msi.Motivo}else{''}
        'O serviço Windows Installer gravou '+$Count+' item(ns) durante a sessão, sem vínculo comprovado com a árvore.'+$why+' Eles aparecem como não elegíveis.'
    }
    [pscustomobject]@{
        Estado=$(if($linked){'Vinculada'}else{'SemVinculo'}); Motivo=$(if($Msi){$Msi.Motivo}else{''})
        ClientePids=@($(if($Msi){$Msi.ClientePids})); Servico=@($(if($Msi){$Msi.Servico}))
        Transacoes=@($(if($Msi){$Msi.Transacoes})); Itens=$Count; Diferencas=@($Observed).Count
        Produtos=@($products | Sort-Object Codigo -Unique); Aviso=$notice
    }
}
