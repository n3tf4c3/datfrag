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

function Get-EstratoAutomaticComparison($Evidence,$FileBaseline,$RegistryBaseline,[string]$Id,[switch]$Pacote7Zip,[string]$ApprovedMarker,$Atalhos) {
    $before=New-EstratoAutomaticState $Id
    $after=New-EstratoAutomaticState $Id
    $warnings=@($FileBaseline.Warnings)
    $keys=@{}
    $items=[Collections.Generic.List[object]]::new()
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
    [pscustomobject]@{
        Changes=$changes; Items=$items.ToArray(); Warnings=$warnings+@($before.Issues)+@($after.Issues)
        Authority=[pscustomobject]@{Id=$Id;Modo='Automatico';FileRoots=@();RegistryRoots=@();Objetos=$catalog}
    }
}
