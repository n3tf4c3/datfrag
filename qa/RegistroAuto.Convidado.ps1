#requires -Version 5.1
# Teste de integração do provedor do Registro. O host mapeia a entrada como
# somente leitura e um diretório vazio para o resultado, e descarta o convidado.
[CmdletBinding()]param([Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$Sessao)
$ErrorActionPreference='Stop'
if (!(Test-Path -LiteralPath ("C:\Entradas\sandbox-registro-"+$Sessao)) -or
    ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { throw 'Execute no Windows Sandbox de QA do Registro.' }
$report = 'C:\Saidas\Registro.json'
try {
    . 'C:\Entradas\instalador\Estados.ps1'
    . 'C:\Entradas\instalador\RegistroAuto.ps1'
    $name='EstratoQaRegistro'+$Sessao
    $logical="HKLM64\Software\$name"
    $hkcu="HKCU64\Software\$name"
    $key=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("Software\$name")
    $userKey=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Software\$name")
    $key.SetValue('tipo',[int]17,'DWord')
    $key.SetValue('apagado',[long]4294967399,'QWord')
    $key.SetValue('vizinho','valor de terceiro')
    $key.SetValue('inconsistente','configuração anterior')
    $key.SetValue('Password','Dado fictício excluído pelo filtro de nomes')
    $userKey.SetValue('comum','A')
    $userKey.SetValue('misto','A')
    foreach($branch in 'implicita','explicita') {
        $sub=$key.CreateSubKey($branch)
        try { $sub.SetValue('campo','conteúdo anterior') } finally { $sub.Dispose() }
    }
    $sub=$key.CreateSubKey('arvore\filha'); $sub.Dispose()
    $locked=$key.CreateSubKey('leituraNegada')
    $locked.SetValue('existe','configuração anterior')
    $priorAcl=$locked.GetAccessControl()
    $acl=$locked.GetAccessControl()
    $who=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
    $deny=[Security.AccessControl.RegistryAccessRule]::new($who,'QueryValues','Deny')
    $acl.AddAccessRule($deny)
    $locked.SetAccessControl($acl)
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $baseline=New-EstratoRegistryBaseline
    $beforeMs=$watch.ElapsedMilliseconds
    $locked.SetAccessControl($priorAcl)
    $locked.Dispose()
    $key.SetValue('tipo','texto','String'); $key.DeleteValue('apagado'); $key.DeleteValue('inconsistente')
    $userKey.SetValue('comum','B'); $userKey.SetValue('misto','B')
    $key.DeleteSubKey('implicita')
    $key.DeleteSubKey('arvore\filha'); $key.DeleteSubKey('arvore')
    $sub=$key.OpenSubKey('explicita',$true); $sub.DeleteValue('campo'); $sub.Dispose()
    $key.DeleteSubKey('explicita')
    $sub=$key.CreateSubKey('nova'); $sub.SetValue('binario',[byte[]](1,2,249,255),'Binary'); $sub.Dispose()
    $key.Dispose(); $userKey.Dispose()
    $watch.Restart()
    Complete-EstratoRegistryBaseline -Baseline $baseline
    $afterMs=$watch.ElapsedMilliseconds
    $entries=[Collections.Generic.List[object]]::new()
    $map=@{}
    function Add-Prova([string]$path,[string]$value,[bool]$isValue,[bool]$foreign=$false,[string]$operation='alterado') {
        $kind=if($isValue){'value'}else{'key'}
        $token=if($isValue){'R|'+$path+'|'+$value}else{'K|'+$path}
        $entries.Add([pscustomobject]@{alvo='Registro';chaveEstado=$token;kind=$kind;chave=$path;nomeValor=$value;conflito=$foreign;motivo='';operacoes=@($operation)})
        $map[$token]=[pscustomobject]@{Owned=!$foreign;Foreign=$foreign}
    }
    foreach($n in 'tipo','Password','inconsistente'){Add-Prova $logical $n $true}
    Add-Prova $logical 'apagado' $true $false 'removido'
    Add-Prova ($logical+'\nova') '' $false $false 'criado'
    Add-Prova ($logical+'\nova') 'binario' $true
    Add-Prova ($logical+'\leituraNegada') 'existe' $true
    Add-Prova ($logical+'\implicita') '' $false $false 'removido'
    Add-Prova ($logical+'\explicita') '' $false $false 'removido'
    Add-Prova ($logical+'\explicita') 'campo' $true $false 'removido'
    Add-Prova ($logical+'\arvore') '' $false $false 'removido'
    Add-Prova $hkcu 'comum' $true
    Add-Prova (($hkcu -replace '^HKCU64','HKCU32')) 'comum' $true
    Add-Prova $hkcu 'misto' $true
    Add-Prova (($hkcu -replace '^HKCU64','HKCU32')) 'misto' $true $true
    $states=Get-EstratoRegistryStates -Baseline $baseline -Evidence ([pscustomobject]@{integra=$true;itens=$entries.ToArray();mapa=$map})
    $before=$states.Before.Values; $after=$states.After.Values; $blocked=$states.Blocked
    $results=[ordered]@{
        tipoAntes=$before["$logical|tipo"].Type -eq 4 -and [BitConverter]::ToInt32([Convert]::FromBase64String($before["$logical|tipo"].Data),0) -eq 17
        tipoDepois=$after["$logical|tipo"].Type -eq 1 -and [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($after["$logical|tipo"].Data)).TrimEnd([char]0) -eq 'texto'
        valorApagado=$before["$logical|apagado"].Type -eq 11 -and [BitConverter]::ToInt64([Convert]::FromBase64String($before["$logical|apagado"].Data),0) -eq 4294967399 -and !$after.ContainsKey("$logical|apagado")
        novaComBytes=$states.After.Keys.ContainsKey($logical+'\nova') -and !$states.Before.Keys.ContainsKey($logical+'\nova') -and $after[($logical+'\nova|binario')].Data -ceq 'AQL5/w=='
        semVizinho=!$before.ContainsKey("$logical|vizinho") -and !$after.ContainsKey("$logical|vizinho")
        protegida=$blocked.ContainsKey("R|$logical|Password") -and !$before.ContainsKey("$logical|Password")
        permissao=$blocked.ContainsKey("R|$logical\leituraNegada|existe") -and !$after.ContainsKey("$logical\leituraNegada|existe")
        exclusaoImplicita=$blocked.ContainsKey("K|$logical\implicita") -and !$states.Before.Keys.ContainsKey($logical+'\implicita')
        exclusaoExplicita=$states.Before.Keys.ContainsKey($logical+'\explicita') -and $before.ContainsKey("$logical\explicita|campo") -and !$after.ContainsKey("$logical\explicita|campo")
        subchaveSemProva=$blocked.ContainsKey("K|$logical\arvore") -and !$states.Before.Keys.ContainsKey($logical+'\arvore')
        vistaCompartilhada=$before.ContainsKey("$hkcu|comum") -and !$before.ContainsKey((($hkcu -replace '^HKCU64','HKCU32')+'|comum')) -and $states.Aliases.Count -eq 1
        conflitoNaOutraVista=$blocked.ContainsKey("R|$hkcu|misto") -and !$before.ContainsKey("$hkcu|misto")
        operacaoIncompativel=$blocked.ContainsKey("R|$logical|inconsistente") -and !$before.ContainsKey("$logical|inconsistente")
    }
    $ok=@($results.Values|Where-Object {$_ -ne $true}).Count -eq 0
    [ordered]@{aprovado=$ok;verificacoes=$results;antesMs=$beforeMs;depoisMs=$afterMs;chavesInspecionadas=$baseline.Before.InspectedKeys;bloqueios=$blocked} |
        ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 -LiteralPath $report
    if(!$ok){exit 3}
} catch {
    [pscustomobject]@{erro=$_.Exception.GetBaseException().Message;linha=$_.InvocationInfo.ScriptLineNumber} | ConvertTo-Json | Set-Content -Encoding UTF8 -LiteralPath $report
    exit 4
} finally {
    if($baseline) {Close-EstratoRegistryBaseline -Baseline $baseline}
}
