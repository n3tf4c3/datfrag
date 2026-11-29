#requires -Version 5.1
[CmdletBinding()]param([Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$SessaoSandbox)
$ErrorActionPreference='Stop'
if($PSScriptRoot -ne 'C:\Entradas' -or !(Test-Path -LiteralPath (Join-Path $PSScriptRoot ('sandbox-registro-'+$SessaoSandbox))) -or
    (Get-CimInstance Win32_ComputerSystem).Model -notmatch 'Virtual' -or [IO.DriveInfo]::new('R').VolumeLabel -ne 'EstratoQA'){
    throw 'Execute no convidado descartável preparado pelo launcher.'
}
$relatorio=[ordered]@{tipo='Integração do motor com autoria definida pela fixture e catálogo em memória';aprovado=$false;verificacoes=[ordered]@{}}
function Confere([string]$nome,[bool]$valor){
    $relatorio.verificacoes[$nome]=$valor
    if(!$valor){throw ('Falha na verificação '+$nome)}
}
try{
    . (Join-Path $PSScriptRoot 'instalador\Estados.ps1')
    $id=[guid]::NewGuid().ToString('N')
    $area=Join-Path 'R:\' ('estrato-qa-'+$id)
    $reg='HKLM:\SOFTWARE\EstratoQa'+$id
    $logico='HKLM64\SOFTWARE\EstratoQa'+$id
    if((Test-Path -LiteralPath $area) -or (Test-Path -LiteralPath $reg)){throw 'Colisão no escopo de teste.'}
    $null=New-Item -ItemType Directory -Path $area
    $null=New-Item -Path $reg
    [IO.File]::WriteAllText((Join-Path $area 'criado-pelo-teste.txt'),$id)
    $fixture=Join-Path $PSScriptRoot 'Falha.Instalador.ps1'
    & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -File $fixture -Identificador $id -Papel preparar
    if($LASTEXITCODE -ne 0){throw 'Preparo da fixture falhou.'}
    $antes=New-EstratoState -FileRoots @($area) -RegistryRoots @($logico)
    & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -File $fixture -Identificador $id -Papel pai
    $relatorio.codigoDaFixture=$LASTEXITCODE
    Confere 'saida23DoPai' ($LASTEXITCODE -eq 23)
    $regAusente=Join-Path $reg 'vazia'
    $arqAusente=Join-Path $area 'removido-antes'
    $null=New-Item -Path $regAusente
    [IO.File]::WriteAllText($arqAusente,'arquivo criado pela fixture')
    $depois=New-EstratoState -FileRoots @($area) -RegistryRoots @($logico) -SkipFileContent
    $provas=@{}
    foreach($nome in 'pai-novo','pai-alterado','pai-apagado','filho-novo','filho-alterado','filho-apagado','posterior','removido-antes'){
        $provas['F|'+(Join-Path $area $nome)]=$true
        $provas['R|'+$logico+'|'+$nome]=$true
    }
    $provas['K|'+$logico+'\vazia']=$true
    $itens=@(Get-EstratoChanges $antes $depois $provas | Where-Object Eligible)
    Confere 'catalogoCom17Itens' ($itens.Count -eq 17)
    # Recria o mesmo modelo de autorização por objeto usado em modo automático.
    $autoridade=[pscustomobject]@{Id=$antes.Id;Modo='Automatico';Objetos=$provas}
    $journal=Join-Path $area 'journal.txt'
    [IO.File]::Delete($arqAusente)
    Remove-ItemProperty -LiteralPath $reg -Name 'removido-antes'
    $chave=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(('SOFTWARE\EstratoQa'+$id),$true)
    try{$chave.DeleteSubKey('vazia')}finally{$chave.Dispose()}
    [IO.File]::WriteAllBytes((Join-Path $area 'posterior'),[byte[]](,111*4096))
    Set-ItemProperty -LiteralPath $reg -Name posterior -Value 111
    $resultados=@(foreach($item in $itens){
        $nome=if($item.Kind -eq 'RegistryValue'){$item.Name}else{[IO.Path]::GetFileName($item.Path)}
        $r=Undo-EstratoChange $item $autoridade $journal
        [pscustomobject]@{kind=$item.Kind;nome=$nome;status=$r.Status;mensagem=$r.Message}
    })
    $relatorio.alvos=$resultados
    foreach($kind in 'File','RegistryValue','RegistryKey'){
        Confere ('jaAusente'+$kind) (@($resultados|Where-Object {$_.kind -eq $kind -and $_.status -eq 'AlreadyAbsent'}).Count -eq 1)
    }
    Confere 'conflitosArquivoERegistro' (@($resultados|Where-Object {$_.nome -eq 'posterior' -and $_.status -eq 'Blocked'}).Count -eq 2)
    foreach($nome in 'posterior','vizinho'){
        $esperado=if($nome -eq 'posterior'){111}else{51}
        $bytes=[IO.File]::ReadAllBytes((Join-Path $area $nome))
        Confere ('preservados'+$nome) ([Convert]::ToBase64String($bytes) -ceq [Convert]::ToBase64String([byte[]](,$esperado*4096)) -and
           (Get-ItemPropertyValue -LiteralPath $reg -Name $nome) -eq $esperado)
    }
    Confere 'dozeReversoesAplicadas' (@($resultados|Where-Object status -eq 'Applied').Count -eq 12)
    $chave=Get-Item -LiteralPath $reg
    try{
        foreach($autor in 'pai','filho'){
            Confere ($autor+'CriacoesRemovidas') (!(Test-Path -LiteralPath (Join-Path $area ($autor+'-novo'))) -and $null -eq $chave.GetValue(($autor+'-novo')))
            foreach($acao in 'alterado','apagado'){
                $valor=if($acao -eq 'alterado'){41}else{42}
                $bytes=[IO.File]::ReadAllBytes((Join-Path $area ($autor+'-'+$acao)))
                Confere ($autor+$acao+'Bytes') ([Convert]::ToBase64String($bytes) -ceq [Convert]::ToBase64String([byte[]](,$valor*4096)))
            }
            Confere ($autor+'TiposEDadosRegistro') ($chave.GetValue(($autor+'-alterado')) -eq 41 -and $chave.GetValueKind(($autor+'-alterado')) -eq 'DWord' -and
                [Convert]::ToBase64String($chave.GetValue(($autor+'-apagado'))) -ceq 'CBP9AQ==' -and $chave.GetValueKind(($autor+'-apagado')) -eq 'Binary')
        }
    }finally{$chave.Dispose()}
    [IO.File]::WriteAllText($arqAusente,'recriado depois da limpeza')
    $anterior=@($itens|Where-Object {$_.Kind -eq 'File' -and $_.Path -eq $arqAusente})[0]
    $repeticao=Undo-EstratoChange $anterior $autoridade $journal
    Confere 'repeticaoPreservaArquivoRecriado' ($repeticao.Status -eq 'AlreadyApplied' -and [IO.File]::ReadAllText($arqAusente) -ceq 'recriado depois da limpeza')
    $relatorio.aprovado=$true
}catch{$relatorio.erro=$_.Exception.GetBaseException().Message;$relatorio.local=$_.ScriptStackTrace}
[IO.File]::WriteAllText('C:\Saidas\Motor.json',($relatorio | ConvertTo-Json -Depth 6),[Text.Encoding]::UTF8)
if(!$relatorio.aprovado){exit 7}
