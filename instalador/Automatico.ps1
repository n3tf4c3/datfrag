#requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArquivosAuto.ps1')
. (Join-Path $PSScriptRoot 'RegistroAuto.ps1')

function New-EstratoAutomaticState([string]$Id) {
    [pscustomobject]@{
        Id=$Id; Version=1; Modo='Automatico'; FileRoots=@(); RegistryRoots=@()
        Files=@{}; Keys=@{}; Values=@{}; Issues=@()
    }
}

function Get-EstratoAutomaticComparison($Evidence,$FileBaseline,$RegistryBaseline,[string]$Id) {
    $before=New-EstratoAutomaticState $Id
    $after=New-EstratoAutomaticState $Id
    $warnings=@($FileBaseline.Warnings)
    $keys=@{}
    $items=[Collections.Generic.List[object]]::new()
    $retained=0L
    $reg=Get-EstratoRegistryStates -Baseline $RegistryBaseline -Evidence $Evidence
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
        if(!$Evidence.integra){
            if(!$item.motivo){$item.motivo='A captura completa da árvore não pôde ser confirmada.'}
            continue
        }
        if(!$token){continue}
        $proof=$Evidence.mapa[$token]
        $target=$item
        $frozen=$Evidence.congelados[$token]
        if($frozen -and $FileBaseline.MatchesFrozenCreation($frozen.PSObject.BaseObject)){
            # Physical paging after the fingerprint was sealed can be matched to
            # that exact file. Ordinary writes, even after the seal, remain conflicts.
            $target=$frozen
        }elseif($item.conflito){continue}
        if($target -eq $item -and (!$proof.Owned -or $proof.Foreign)){continue}
        if($item.alvo -eq 'Registro'){
            if($reg.Blocked.ContainsKey($token)){$item.motivo=$reg.Blocked[$token];continue}
        }elseif($item.alvo -eq 'Arquivo'){
            try {
                $pair=Get-EstratoAutoFilePair -Baseline $FileBaseline -Target $target
                if($pair.Issue){throw [string]$pair.Issue}
                if($target -ne $item){
                    if($pair.Before -or !$pair.After -or $pair.After.Kind -ne 'File' -or
                        ($target.tamanhoDescarga -ge 0 -and $pair.After.Size -ne $target.tamanhoDescarga)){
                        throw 'A descarga posterior divergiu do arquivo confirmado no encerramento.'
                    }
                    $proof.Owned=$true;$proof.Foreign=$false;$item.conflito=$false;$item.motivo=''
                    $item.observacao='Arquivo conferido antes e depois da descarga de cache do Windows. Processos da descarga: '+($item.terceiros -join ', ')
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
        if(!$keys.ContainsKey($token)){$c.Eligible=$false;if(!$c.Reason){$c.Reason='Cobertura do objeto não confirmada.'}}
        if($c.Eligible){$catalog[$token]=$true}
    }
    [pscustomobject]@{
        Changes=$changes; Items=$items.ToArray(); Warnings=$warnings+@($before.Issues)+@($after.Issues)
        Authority=[pscustomobject]@{Id=$Id;Modo='Automatico';FileRoots=@();RegistryRoots=@();Objetos=$catalog}
    }
}
