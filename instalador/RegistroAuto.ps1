#requires -Version 5.1

function New-EstratoRegistryBaseline {
    [CmdletBinding()]param()
    [pscustomobject]@{Before=[Estrato.Reversao.Native+ApplicationRegistrySnapshot]::Capture(); After=$null}
}

function Complete-EstratoRegistryBaseline {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline)
    if (!$Baseline.Before -or $Baseline.After) { throw 'Ordem inválida das leituras do Registro.' }
    $Baseline.After = [Estrato.Reversao.Native+ApplicationRegistrySnapshot]::Capture()
}

function Close-EstratoRegistryBaseline {
    [CmdletBinding()]param($Baseline)
    if ($null -ne $Baseline) {
        foreach ($state in 'Before','After') {
            if ($Baseline.$state) { $Baseline.$state.Dispose(); $Baseline.$state=$null }
        }
    }
}

# Before and after of a value or key another process wrote, for review only.
function Get-EstratoObservedRegistryPair {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline,[Parameter(Mandatory)]$Item)
    $isValue = $Item.kind -eq 'value'
    $path = [string]$Item.chave
    $name = [string]$Item.nomeValor
    $expected = if ($isValue) {'R|'+$path+'|'+$name} else {'K|'+$path}
    if ($Item.kind -notin 'key','value' -or $expected -ne [string]$Item.chaveEstado) { return [pscustomobject]@{Issue='Identidade de Registro incompatível.'} }
    $problem = $Baseline.Before.Problem($path,$name,$isValue)
    if (!$problem) { $problem = $Baseline.After.Problem($path,$name,$isValue) }
    if ($problem) { return [pscustomobject]@{Issue=$problem} }
    [pscustomobject]@{
        Issue=''; Bucket=$(if ($isValue) {'Values'} else {'Keys'}); StateKey=$expected.Substring(2)
        Before=$Baseline.Before.Lookup($path,$name,$isValue); After=$Baseline.After.Lookup($path,$name,$isValue)
    }
}

function Get-EstratoRegistryStates {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline,[Parameter(Mandatory)]$Evidence)
    if (!$Baseline.Before -or !$Baseline.After) { throw 'Falta uma das leituras de configurações do Registro.' }
    $before = [pscustomobject]@{Keys=@{}; Values=@{}; Issues=@()}
    $after = [pscustomobject]@{Keys=@{}; Values=@{}; Issues=@()}
    $blocked = @{}
    $aliases = @{}
    $roots = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $approved = @{}
    foreach ($entry in $Evidence.itens) {
        if ($entry.alvo -ne 'Registro' -or !$entry.chaveEstado) { continue }
        $token = [string]$entry.chaveEstado
        $proof = $Evidence.mapa[$token]
        if (!$Evidence.integra -or !$proof -or !$proof.Owned -or $proof.Foreign -or $entry.conflito) {
            $blocked[$token] = if ($entry.motivo) { [string]$entry.motivo } else { 'Autoria exclusiva sem comprovação no rastreamento.' }
            continue
        }
        $approved[$token] = $entry
    }
    # An absent parent can be recreated only after every former member has its
    # own authenticated preimage. Check values first, then deepest keys first.
    $sorted = @($approved.Values | Sort-Object @{Expression={$_.kind -eq 'value'}; Descending=$true},
        @{Expression={$_.chave.Length}; Descending=$true})
    foreach ($entry in $sorted) {
        $path = [string]$entry.chave
        $token = [string]$entry.chaveEstado
        $name = [string]$entry.nomeValor
        $isValue = $entry.kind -eq 'value'
        $expected = if ($isValue) {'R|'+$path+'|'+$name} else {'K|'+$path}
        if ($entry.kind -notin 'key','value' -or $expected -ne $token) {
            $blocked[$token]='Identidade de Registro incompatível.'; continue
        }
        if ([Environment]::Is64BitOperatingSystem -and $path -match '^HKCU(32|64)\\') {
            $isMirror = $Matches[1] -eq '32'
            $otherView = if ($isMirror) {'HKCU64'} else {'HKCU32'}
            $otherPath = $otherView + $path.Substring(6)
            $otherToken = if ($isValue) {'R|'+$otherPath+'|'+$name} else {'K|'+$otherPath}
            if ($blocked.ContainsKey($otherToken)) { $blocked[$token]='A vista compartilhada registra uma alteração sem autoria exclusiva.'; continue }
            if ($isMirror -and $approved.ContainsKey($otherToken)) { $aliases[$token]=$otherToken; continue }
        }
        $problem = $Baseline.Before.Problem($path,$name,$isValue)
        if (!$problem) { $problem = $Baseline.After.Problem($path,$name,$isValue) }
        if ($problem) { $blocked[$token]=$problem; continue }
        $old = $Baseline.Before.Lookup($path,$name,$isValue)
        $new = $Baseline.After.Lookup($path,$name,$isValue)
        $operation = if ($old -and !$new) {'removido'} elseif (!$old -and $new -and !$isValue) {'criado'}
            elseif ($isValue -and $new -and (!$old -or $old.Fingerprint -ne $new.Fingerprint)) {'alterado'}
        if ($operation -and @($entry.operacoes) -notcontains $operation) {
            $blocked[$token]='A operação observada é incompatível com o antes e depois deste item.'; continue
        }
        if (!$isValue -and $old -and !$new) {
            # RegDeleteKey can silently remove values without a separate RegDeleteValue.
            # There must be independent ownership and a preimage for every former value.
            foreach ($member in $Baseline.Before.PriorNames($path)) {
                $memberToken='R|'+$path+'|'+$member
                if (!$before.Values.ContainsKey($memberToken.Substring(2))) {
                    $blocked[$token]='A chave foi apagada com valores sem captura e autoria individuais.'; break
                }
            }
            foreach ($child in $Baseline.Before.PriorChildren($path)) {
                if (!$before.Keys.ContainsKey($path+'\'+$child)) {
                    $blocked[$token]='A chave foi apagada com subchaves sem captura e autoria individuais.'; break
                }
            }
            if ($blocked.ContainsKey($token)) { continue }
        }
        [void]$roots.Add($path)
        $bucket = if ($isValue) {'Values'} else {'Keys'}
        $stateKey = $token.Substring(2)
        if ($old) { $before.$bucket[$stateKey]=$old }
        if ($new) { $after.$bucket[$stateKey]=$new }
    }
    $warnings = @()
    $partial = $Baseline.Before.PartialBranches + $Baseline.After.PartialBranches +
        $Baseline.Before.PartialValues + $Baseline.After.PartialValues
    if ($partial) { $warnings += 'Algumas configurações tiveram leitura incompleta. A cobertura de cada alvo foi conferida antes de disponibilizar o desfazer.' }
    [pscustomobject]@{Before=$before; After=$after; RegistryRoots=@($roots | Sort-Object); Blocked=$blocked; Aliases=$aliases; Warnings=$warnings}
}
