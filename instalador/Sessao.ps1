#requires -Version 5.1
. (Join-Path $PSScriptRoot 'Cofre.ps1')
. (Join-Path $PSScriptRoot 'Evidencia.ps1')
. (Join-Path $PSScriptRoot 'Estados.ps1')

function Get-EstratoProcmon([string]$Caminho) {
    $p=(Get-Item -LiteralPath $Caminho -ErrorAction Stop).FullName
    if([IO.Path]::GetFileName($p) -ne 'Procmon64.exe'){throw 'Selecione o Procmon64.exe oficial da Microsoft Sysinternals.'}
    if((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne 'AA0B10E936FEEA464348695F8A85A2DCAFD2CB3DABD1D47D8A57E7594783B27B'){
        throw 'A versão validada no DatFrag é a 4.13 x64 do Process Monitor. O hash do executável selecionado é diferente.'
    }
    return $p
}

function Invoke-EstratoProcmon([string]$Exe,[string]$ArgsLine,[int]$TimeoutSec) {
    $pi=[Diagnostics.ProcessStartInfo]::new($Exe,$ArgsLine)
    $pi.UseShellExecute=$false
    $p=[Diagnostics.Process]::Start($pi)
    try {
        if(-not $p.WaitForExit($TimeoutSec*1000)){throw "O Process Monitor excedeu o tempo de espera ($TimeoutSec s)."}
        if($p.ExitCode -ne 0){throw "Process Monitor retornou $($p.ExitCode)."}
    }finally{$p.Dispose()}
}

function Write-EstratoProbe([string]$Directory,[string]$Id,[string]$Label) {
    [IO.File]::WriteAllText((Join-Path $Directory ($Label+'.probe')),$Id,[Text.Encoding]::ASCII)
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Estrato\Sondas\'+$Id)
    try{$key.SetValue($Label,$Id,[Microsoft.Win32.RegistryValueKind]::String)}finally{$key.Dispose()}
}

function Test-EstratoProbes([string]$Xml,[string]$Directory,[string]$Id){
    $expected=@{}
    foreach($tag in 'inicio','fim'){
        $expected['F'+(Join-Path $Directory ($tag+'.probe'))]=$false
        $expected['R\Software\Estrato\Sondas\'+$Id+'\'+$tag]=$false
    }
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing='Prohibit'
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=512MB
    $reader=[Xml.XmlReader]::Create($Xml,$settings)
    try{
        while($reader.Read()){
            if($reader.NodeType -ne 'Element' -or $reader.LocalName -ne 'event'){continue}
            $sub=$reader.ReadSubtree()
            try{
                $doc=[xml]::new();$doc.XmlResolver=$null;$doc.Load($sub)
                $evt=$doc.DocumentElement
                $result=[string]$evt.Result
                if($result -ne 'SUCCESS' -or [string]$evt.PID -ne [string]$PID){continue}
                $op=[string]$evt.Operation;$path=[string]$evt.Path
                if($op -eq 'WriteFile' -and $expected.ContainsKey('F'+$path)){$expected['F'+$path]=$true}
                if($op -eq 'RegSetValue'){
                    foreach($tag in 'inicio','fim'){
                        $suffix='\Software\Estrato\Sondas\'+$Id+'\'+$tag
                        if($path.EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)){$expected['R'+$suffix]=$true}
                    }
                }
            }finally{$sub.Dispose()}
            if(-not $expected.ContainsValue($false)){return $true}
        }
    }finally{$reader.Dispose()}
    return $false
}

function Get-EstratoChangeView($c) {
    # A prévia jamais inclui o conteúdo base64 dos arquivos.
    function Vista($s){
        if($null -eq $s){return 'Ausente'}
        if($s.Kind -eq 'RegistryValue'){
            $types=@{0='REG_NONE';1='REG_SZ';2='REG_EXPAND_SZ';3='REG_BINARY';4='REG_DWORD';7='REG_MULTI_SZ';11='REG_QWORD'}
            $type=$types[[int]$s.Type];if(-not $type){$type='REG_'+$s.Type}
            if($null -ne $s.Data){
                $bytes=[Convert]::FromBase64String($s.Data)
                if($s.Type -in 1,2,7){$v=[Text.Encoding]::Unicode.GetString($bytes).TrimEnd([char]0).Replace([char]0,' ');return ($type+' · '+$v.Substring(0,[Math]::Min(240,$v.Length)))}
                if($s.Type -eq 4 -and $bytes.Length -eq 4){return ($type+' · '+[BitConverter]::ToUInt32($bytes,0))}
                if($s.Type -eq 11 -and $bytes.Length -eq 8){return ($type+' · '+[BitConverter]::ToUInt64($bytes,0))}
            }
            return ($type+' · '+$s.Size+' bytes · SHA-256 '+$s.Hash)
        }
        if($s.Kind -eq 'File'){return ('{0} bytes · SHA-256 {1}' -f $s.Size,$s.Hash)}
        return [string]$s.Fingerprint
    }
    [pscustomobject]@{ Id=$c.Id;Tipo=$c.Kind;Acao=$c.Action;Caminho=$c.Path;Valor=$c.Name;Antes=(Vista $c.Before);Depois=(Vista $c.After);Elegivel=$c.Eligible;Motivo=$c.Reason }
}

function New-EstratoInstallation {
    [CmdletBinding()]param(
        [Parameter(Mandatory)][string]$Installer,
        [string]$Arguments='',
        [Parameter(Mandatory)][string]$Procmon,
        [string[]]$FileRoots=@(),[string[]]$RegistryRoots=@(),
        [string]$BackupDirectory,
        [psobject]$PontoWindows,
        [switch]$AcceptProcmonLicense,
        [scriptblock]$BeforeFinish,
        [scriptblock]$OnStage
    )
    $ErrorActionPreference='Stop'
    Assert-EstratoAdministrator
    if(-not [Environment]::Is64BitProcess){throw 'Use o Windows PowerShell x64.'}
    $automatic=($FileRoots.Count+$RegistryRoots.Count -eq 0)
    if($automatic){. (Join-Path $PSScriptRoot 'Automatico.ps1')}
    if(-not ('Estrato.Captura.LeitorXml' -as [type])){Initialize-EstratoLeitorXml}
    $exe=Get-EstratoProcmon $Procmon
    $setup=(Get-Item -LiteralPath $Installer -ErrorAction Stop).FullName
    $ext=[IO.Path]::GetExtension($setup)
    if($ext -notin '.exe','.msi'){throw 'Selecione um instalador EXE ou MSI.'}
    $backup=Get-EstratoBackupDirectory $BackupDirectory
    $null=Get-EstratoAge;$null=Get-EstratoAge -Keygen
    # Uma instância externa nunca pode ser encerrada pelo DatFrag.
    if(Get-Process -Name Procmon,Procmon64,Procmon64a -ErrorAction SilentlyContinue){throw 'Há uma captura do Process Monitor aberta. Finalize-a antes de iniciar uma sessão do Estrato.'}
    $guard=[Threading.Mutex]::new($false,'Global\Estrato.Instalacao.Captura.v1')
    $locked=$false;$temp=$null;$started=$false;$capture=$null;$tree=$null
    $files=$null;$registry=$null;$fence=$null
    $id=[guid]::NewGuid().ToString('N')
    try{
        try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'Já existe uma instalação monitorada.'}
        $temp=New-EstratoPrivateTemp
        $pml=Join-Path $temp 'eventos.pml';$xml=Join-Path $temp 'eventos.xml'
        $cmd='/Quiet /Minimized /NoFilter /BackingFile "'+$pml+'"'
        if($AcceptProcmonLicense){$cmd='/AcceptEula '+$cmd}
        $capture=[Diagnostics.Process]::Start([Diagnostics.ProcessStartInfo]::new($exe,$cmd))
        $started=$true
        Invoke-EstratoProcmon $exe '/WaitForIdle' 25
        if($capture.HasExited -or -not [IO.File]::Exists($pml)){throw 'O Process Monitor não iniciou a captura.'}
        Write-EstratoProbe $temp $id 'inicio'
        if($OnStage){& $OnStage 'Guardando o estado anterior dos volumes e das configurações de aplicativos.' | Out-Null}
        if($automatic){
            $files=New-EstratoFileBaseline -SessionId $id
            $registry=New-EstratoRegistryBaseline
            $before=New-EstratoAutomaticState $id
        }else{$before=New-EstratoState -FileRoots $FileRoots -RegistryRoots $RegistryRoots}
        if(@($before.Issues).Count -gt 0){Write-Verbose 'Há cobertura parcial. Os objetos correspondentes serão bloqueados.'}
        $startedAt=[DateTimeOffset]::Now
        $setupHash=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
        $initial=[pscustomobject]@{
            Versao=1;Id=$id;Nome=[IO.Path]::GetFileName($setup);SHA256=$setupHash;Inicio=$startedAt.ToString('o')
            Fim=$null;ExitCode=$null;Integra=$false;FileRoots=$FileRoots;RegistryRoots=$RegistryRoots
            Processos=@();Modulos=@();Atividade=@();Memoria=$null;Mudancas=@();Antes=$before;PontoWindows=$PontoWindows
            Avisos=@('Fotografia anterior preservada. Falta uma captura final verificada para desfazer itens.')
        }
        if($automatic){
            $initial | Add-Member NoteProperty Modo 'Automatico'
            $initial.Avisos=@('Sessão iniciada. A gravação definitiva dos itens atribuídos depende da conclusão da captura.')
        }
        Save-EstratoBundle $initial $backup $temp -Initial
        if($ext -eq '.msi'){$launcher=Join-Path $env:SystemRoot 'System32\msiexec.exe';$argsLine='/i "'+$setup+'" '+$Arguments}else{$launcher=$setup;$argsLine=$Arguments}
        if($OnStage){& $OnStage 'Instalador e processos filhos em acompanhamento. Feche os programas que ele abriu para concluir a sessão.' | Out-Null}
        $tree=[Estrato.Captura.Arvore]::Iniciar($launcher,$argsLine,[IO.Path]::GetDirectoryName($setup))
        $rootPid=$tree.Pid;$rootTime=$tree.Inicio
        $tree.Aguardar()
        $code=$tree.Saida;$samples=$tree.Amostras;$peak=$tree.PicoResidente;$priv=$tree.MaxPrivado
        if($BeforeFinish){& $BeforeFinish | Out-Null}
        if($OnStage){& $OnStage 'A árvore terminou. Registrando o estado final.' | Out-Null}
        $finalStarted=[DateTime]::UtcNow.ToFileTimeUtc()
        if($automatic){
            $files.FreezeNewBranches()
            $fence=Join-Path $temp 'inventario.probe'
            [IO.File]::WriteAllText($fence,$id,[Text.Encoding]::ASCII)
            Complete-EstratoFileBaseline -Baseline $files
            Complete-EstratoRegistryBaseline -Baseline $registry
        }else{$after=New-EstratoState -FileRoots $FileRoots -RegistryRoots $RegistryRoots -SkipFileContent}
        Write-EstratoProbe $temp $id 'fim'
        # O driver pode entregar o último buffer depois da escrita da sonda.
        Start-Sleep -Seconds 4
        if($capture.HasExited){throw 'A captura terminou antes da fotografia final. Nenhuma reversão autorizada.'}
        Invoke-EstratoProcmon $exe '/Terminate /Quiet' 30
        if(-not $capture.WaitForExit(30000)){throw 'A captura não foi finalizada.'}
        $started=$false
        if($OnStage){& $OnStage 'Conferindo autoria e comparando os itens observados.' | Out-Null}
        Invoke-EstratoProcmon $exe ('/Quiet /OpenLog "'+$pml+'" /SaveAs "'+$xml+'"') 240
        $complete=Test-EstratoProbes $xml $temp $id
        $e=Get-EstratoEvidencia -Xml $xml -RaizPid $rootPid -RaizNome ([IO.Path]::GetFileName($launcher)) -RaizInicio $rootTime -CapturaIntegral:$complete -FimInventario $fence
        if(@($e.processos | Where-Object {$_.fimFileTime -gt $finalStarted}).Count){
            $e.integra=$false
            $e.avisos+=@('Um processo atribuído ainda estava em execução quando a fotografia final começou.')
        }
        if($automatic){
            $comparison=Get-EstratoAutomaticComparison $e $files $registry $id
            $changes=$comparison.Changes;$authority=$comparison.Authority;$activity=$comparison.Items
            $warnings=@($e.avisos)+@($comparison.Warnings)
        }else{
            $map=if($e.integra){$e.mapa}else{@{}}
            $changes=@(Get-EstratoChanges -Before $before -After $after -Evidence $map)
            $warnings=@($e.avisos)+@($before.Issues)+@($after.Issues)
            $authority=[pscustomobject]@{Id=$before.Id;FileRoots=$before.FileRoots;RegistryRoots=$before.RegistryRoots}
            $activity=@($e.itens)
        }
        if(-not $complete){$warnings+='Eventos de controle de início/fim ausentes no arquivo ou Registro. A reversão foi bloqueada.'}
        if($ext -eq '.msi'){$warnings+='Ações executadas por um serviço MSI preexistente podem ficar sem vínculo com a árvore iniciada.'}
        $bundle=[pscustomobject]@{
            Versao=1;Id=$id;Nome=[IO.Path]::GetFileName($setup);SHA256=$setupHash
            Inicio=$startedAt.ToString('o');Fim=[DateTimeOffset]::Now.ToString('o');ExitCode=$code
            Integra=[bool]$e.integra;FileRoots=$FileRoots;RegistryRoots=$RegistryRoots
            Processos=@($e.processos);Modulos=@($e.modulos);Atividade=$activity;PontoWindows=$PontoWindows
            Memoria=[pscustomobject]@{Pid=$rootPid;Amostras=$samples;PeakWorkingSetBytes=$peak;MaiorPrivateBytesObservado=$priv}
            Avisos=$warnings;Antes=$authority;Mudancas=$changes;TraceBytes=(Get-Item -LiteralPath $xml).Length
        }
        if($automatic){
            $bundle | Add-Member NoteProperty Modo 'Automatico'
            $bundle | Add-Member NoteProperty CoberturaArquivos ([string]$files.Mode)
            $bundle | Add-Member NoteProperty VolumesVSS (@($files.Volumes))
            Close-EstratoRegistryBaseline -Baseline $registry
            $registry=$null
            Close-EstratoFileBaseline -Baseline $files
            $files=$null
        }
        if($OnStage){& $OnStage 'Cifrando o catálogo e verificando a cópia de recuperação.' | Out-Null}
        Save-EstratoBundle $bundle $backup $temp
        return $bundle
    }finally{
        if($started -and $capture -and -not $capture.HasExited){try{Invoke-EstratoProcmon $exe '/Terminate /Quiet' 30}catch{Write-Warning $_.Exception.Message}}
        if($registry){Close-EstratoRegistryBaseline -Baseline $registry}
        if($files){Close-EstratoFileBaseline -Baseline $files}
        if($tree){$tree.Dispose()};if($capture){$capture.Dispose()}
        $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Estrato\Sondas',$true)
        if($k){try{$k.DeleteSubKey($id,$false)}finally{$k.Dispose()}}
        if($locked){$guard.ReleaseMutex()};$guard.Dispose()
        if($temp){Remove-EstratoPrivateTemp $temp}
    }
}

function Get-EstratoInstallation([string]$Id,[string]$BackupDirectory){
    Assert-EstratoAdministrator
    $dir=New-EstratoPrivateTemp
    try{return Read-EstratoBundle $Id $BackupDirectory $dir}finally{Remove-EstratoPrivateTemp $dir}
}

function Undo-EstratoInstallation {
    [CmdletBinding(DefaultParameterSetName='selection')]param(
        [Parameter(Mandatory)][string]$Id,[string]$BackupDirectory,
        [Parameter(Mandatory,ParameterSetName='selection')][string[]]$ItemIds,
        [Parameter(Mandatory,ParameterSetName='all')][switch]$All
    )
    $ErrorActionPreference='Stop'
    Assert-EstratoAdministrator
    $bundle=Get-EstratoInstallation $Id $BackupDirectory
    if(-not $bundle.Integra){throw 'A sessão não tem evidência suficiente para aplicar a reversão.'}
    $known=@{};foreach($c in $bundle.Mudancas){$known[$c.Id]=$c}
    if(-not $All){foreach($item in $ItemIds){if(-not $known.ContainsKey($item)){throw 'Um dos itens não pertence a esta sessão.'}}}
    $selected=@($bundle.Mudancas | Where-Object {$All -or $ItemIds -contains $_.Id})
    $guard=[Threading.Mutex]::new($false,('Global\Estrato.Reverter.'+$Id))
    $locked=$false;$tmp=$null;$key=$null
    try{
        try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'Já há uma revisão desta sessão sendo aplicada.'}
        $key=Get-EstratoVaultKey $Id
        $tmp=New-EstratoPrivateTemp
        $journal=Join-Path $tmp 'journal.ndjson'
        $prior=$key.GetValue('Journal')
        if($prior){[IO.File]::WriteAllText($journal,[string]$prior,[Text.UTF8Encoding]::new($false))}
        $selected=@($selected | Sort-Object @{Expression={if($_.Action -eq 'Deleted' -and $_.Kind -in 'RegistryKey','Directory'){0}elseif($_.Action -eq 'Created' -and $_.Kind -in 'RegistryKey','Directory'){2}else{1}}},@{Expression={if($_.Action -eq 'Created'){-$_.Path.Length}else{$_.Path.Length}}})
        foreach($c in $selected){
            if(-not $c.Eligible){[pscustomobject]@{Id=$c.Id;Status='Blocked';Message=$c.Reason};continue}
            $done=$key.GetValue('Done-'+$c.Id)
            if($done){[pscustomobject]@{Id=$c.Id;Status='AlreadyApplied';Message='Item já revertido.'};continue}
            $intent=$key.GetValue('Pending-'+$c.Id)
            if($intent){[pscustomobject]@{Id=$c.Id;Status='Blocked';Message='Interrupção durante uma aplicação anterior. Requer revisão manual.'};continue}
            $key.SetValue('Pending-'+$c.Id,[datetime]::UtcNow.ToString('o'));$key.Flush()
            $result=Undo-EstratoChange -Change $c -State $bundle.Antes -JournalPath $journal
            $key.SetValue(('Result-'+$c.Id),($result.Status+' · '+$result.Message))
            if($result.Status -in 'Applied','Reverted','AlreadyApplied','AlreadyReverted'){$key.SetValue('Done-'+$c.Id,[datetime]::UtcNow.ToString('o'))}
            $key.DeleteValue('Pending-'+$c.Id,$false);$key.Flush()
            $result
        }
    }finally{
        if($key){$key.Dispose()};if($locked){$guard.ReleaseMutex()};$guard.Dispose()
        if($tmp){Remove-EstratoPrivateTemp $tmp}
    }
}
