#requires -Version 5.1
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateSet('Fixture','7zip','Falha')][string]$Caso,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$Sessao,
    [switch]$VolumeNTFSPara7Zip,
    [switch]$AgendarFalha
)
$ErrorActionPreference='Stop'
$enc=[Text.UTF8Encoding]::new($true)
$result=[ordered]@{caso=$Caso; verificacoes=[ordered]@{}}
$script:checks=$result.verificacoes
function Confere([string]$nome,[bool]$valor) { $script:checks[$nome]=$valor }
function Pagina([int]$n) { return ,([byte[]](,( [byte]$n ) * 4096)) }
function BytesIguais([string]$path,[int]$valor) {
    if(![IO.File]::Exists($path)){return $false}
    return [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) -ceq [Convert]::ToBase64String((Pagina $valor))
}
function PrepararDisco([string]$pasta){
    if(Test-Path 'R:\') {
        if([IO.DriveInfo]::new('R').VolumeLabel -ne 'EstratoQA'){throw 'A unidade de teste está ocupada.'}
        return
    }
    $vhd=Join-Path $pasta 'teste.vhdx'
    $script=Join-Path $pasta 'diskpart.txt'
    @("create vdisk file=""$vhd"" maximum=2048 type=expandable","select vdisk file=""$vhd""","attach vdisk","create partition primary","format fs=ntfs label=EstratoQA quick","assign letter=R") | Set-Content -Encoding ascii -LiteralPath $script
    $null=& diskpart /s $script
    if($LASTEXITCODE -ne 0 -or [IO.DriveInfo]::new('R').VolumeLabel -ne 'EstratoQA'){throw 'Volume NTFS descartável indisponível.'}
}
function Indicadores($s) {
    $result.sessao=$s.Id
    $result.saidaDoInstalador=$s.ExitCode
    $result.processos=@($s.Processos | Select-Object pid,pidPai,imagem,inicioFileTime,fimFileTime)
    $result.diferencas=@($s.Mudancas).Count
    $result.elegiveis=@($s.Mudancas | Where-Object Eligible).Count
    $result.itensObservados=@($s.Atividade).Count
    $result.modulos=@($s.Modulos).Count
    $result.memoria=$s.Memoria
    $result.traceBytes=$s.TraceBytes
    $result.avisos=@($s.Avisos | Select-Object -First 25 | ForEach-Object {if($_ -is [string]){$_}else{$_.Path+' '+$_.Reason}})
    Confere 'sessaoReabertaIntegra' ($s.Integra -and $s.ExitCode -eq 0)
    Confere 'modoAutomatico' ($s.Modo -eq 'Automatico')
}
try {
    $identidade=[Security.Principal.WindowsIdentity]::GetCurrent()
    if(($Caso -ne 'Falha' -and !$identidade.IsSystem) -or ($Caso -eq 'Falha' -and $PSScriptRoot -ne 'C:\Entradas') -or
       -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot ('sandbox-registro-'+$Sessao))) -or
       -not (Test-Path (Join-Path $PSScriptRoot 'Automatico.Fixture.cs')) -or
       -not (Test-Path 'C:\Saidas') -or
       (Get-CimInstance Win32_ComputerSystem).Model -notmatch 'Virtual') { throw 'Este roteiro só executa no convidado isolado preparado pelo teste.' }
    if($Caso -eq 'Falha'){
        if($AgendarFalha){
            if(!$identidade.IsSystem){throw 'A tarefa interativa precisa do agente do Sandbox.'}
            $desktop=Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object SessionId -gt 0 | Select-Object -First 1
            $dono=Invoke-CimMethod -InputObject $desktop -MethodName GetOwner
            $principal=New-ScheduledTaskPrincipal -UserId ($dono.Domain+'\'+$dono.User) -LogonType Interactive -RunLevel Highest
            $acao=New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument ('-STA -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Caso Falha -Sessao '+$Sessao)
            $null=Register-ScheduledTask -TaskName ('DatFragFalha-'+$Sessao) -Action $acao -Principal $principal
            Start-ScheduledTask -TaskName ('DatFragFalha-'+$Sessao)
            return
        }
        if([Diagnostics.Process]::GetCurrentProcess().SessionId -le 0){throw 'O assistente precisa do desktop interativo da VM.'}
        if(!([Security.Principal.WindowsPrincipal]::new($identidade)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
            [IO.File]::WriteAllText('C:\Saidas\desktop-pronto','Elevar a tarefa de teste.')
            return
        }
    }
    $id=[guid]::NewGuid().ToString('N')
    $pasta=Join-Path ([IO.Path]::GetTempPath()) ('estrato-qa-'+$id)
    $null=New-Item -ItemType Directory -Path $pasta
    PrepararDisco $pasta
    $area=Join-Path 'R:\' ('estrato-qa-'+$id)
    $null=New-Item -ItemType Directory -Path $area
    if(($VolumeNTFSPara7Zip -and $Caso -eq '7zip') -or $Caso -eq 'Falha'){
        $tmpNTFS=Join-Path $area 'temp'
        $null=New-Item -ItemType Directory -Path $tmpNTFS
        foreach($nomeVar in 'TEMP','TMP','SystemTemp'){[Environment]::SetEnvironmentVariable($nomeVar,$tmpNTFS,'Process')}
        if([IO.Path]::GetTempPath().TrimEnd('\') -ne $tmpNTFS){throw 'O ambiente de teste não redirecionou a pasta temporária para o volume NTFS dedicado.'}
        $pasta=Join-Path $tmpNTFS ('estrato-qa-'+$id)
        $null=New-Item -ItemType Directory -Path $pasta
    }
    $backup=Join-Path $pasta 'cofre'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'instalador') -Destination $pasta -Recurse
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Procmon64.exe') -Destination $pasta
    . (Join-Path $pasta 'instalador\Sessao.ps1')
    $comum=@{Procmon=(Join-Path $pasta 'Procmon64.exe');BackupDirectory=$backup;AcceptProcmonLicense=$true}
    if($Caso -in 'Fixture','Falha') {
        $chave='HKLM:\Software\EstratoQa'+$id
        $null=New-Item -Path $chave
        [IO.File]::WriteAllText((Join-Path $area 'criado-pelo-teste.txt'),$id)
        if($Caso -eq 'Falha'){
            & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Falha.Motor.ps1') -SessaoSandbox $Sessao
            $result.Motor=Get-Content 'C:\Saidas\Motor.json' -Raw -Encoding UTF8 | ConvertFrom-Json
            & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Falha.Instalador.ps1') -Identificador $id -Papel preparar
            if($LASTEXITCODE -ne 0){throw 'A preparação dos arquivos de teste falhou.'}
            $brand=New-Item -ItemType Directory -Path (Join-Path $pasta 'docs\branding') -Force
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'datfrag.ico') -Destination $brand.FullName
            foreach($etapa in 'Capturar','Limpar'){
                & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Falha.Convidado.ps1') -Etapa $etapa -Identificador $id -SessaoSandbox $Sessao
                $registro=Get-Content -LiteralPath (Join-Path $pasta ($etapa+'.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
                $result[$etapa]=$registro
                if($LASTEXITCODE -ne 0 -or !$registro.aprovado){throw ('Falha na etapa '+$etapa+': '+$registro.erro)}
            }
            $result.aprovado=[bool]$result.Motor.aprovado
            [IO.File]::WriteAllText('C:\Saidas\Falha.json',($result|ConvertTo-Json -Depth 8),$enc)
            if($result.aprovado){exit 0}else{exit 7}
        }
        $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(('Software\EstratoQa'+$id),$true)
        try {
            foreach($p in 'pai','filho') {
                $k.SetValue(($p+'-alterado'),41,[Microsoft.Win32.RegistryValueKind]::DWord)
                $k.SetValue(($p+'-apagado'),[byte[]](8,19,253,1),[Microsoft.Win32.RegistryValueKind]::Binary)
            }
            foreach($n in 'misto','posterior','vizinho'){
                $k.SetValue($n,51,[Microsoft.Win32.RegistryValueKind]::DWord)
            }
        }finally{$k.Dispose()}
        $exe=Join-Path $pasta ('aplicativo-'+$id+'.exe')
        Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Automatico.Fixture.cs'))) -OutputAssembly $exe -OutputType ConsoleApplication
        & $exe $id preparar
        if($LASTEXITCODE -ne 0){throw 'A preparação dos arquivos de teste falhou.'}
        $pi=[Diagnostics.ProcessStartInfo]::new($exe,($id+' terceiro'));$pi.UseShellExecute=$false
        $terceiro=[Diagnostics.Process]::Start($pi)
        $cap=New-EstratoInstallation -Installer $exe -Arguments ($id+' pai') @comum
        $s=Get-EstratoInstallation -Id $cap.Id -BackupDirectory $backup
        Indicadores $s
        Confere 'paiEFilhoDistintos' (@($s.Processos).Count -eq 2 -and @($s.Processos | Where-Object pidPai -eq $cap.Memoria.Pid).Count -eq 1)
        Confere 'terceiroForaDaArvore' ($s.Processos.pid -notcontains $terceiro.Id -and $terceiro.HasExited -and $terceiro.ExitCode -eq 0)
        $terceiro.Dispose()
        $parcelas=@($s.Mudancas | Where-Object { $_.Path -like ($area+'\*') -or $_.Path -like ('*EstratoQa'+$id)})
        $result.alvos=@($parcelas|Select-Object Kind,Name,Path,Action,Eligible,Reason)
        $atividades=@($s.Atividade|Where-Object { $_.caminho -like ($area+'\*') -or $_.caminho -like ('*EstratoQa'+$id+'*') })
        $result.atividadeDaProva=@($atividades|Select-Object alvo,caminho,acao,motivo,conflito,processos,terceiros)
        $mistos=@($atividades|Where-Object {$_.caminho -like '*\misto' -and $_.conflito})
        Confere 'doisObjetosComAutoriaMistaBloqueados' ($mistos.Count -eq 2)
        Confere 'sessaoDescobriuCaminhosAleatorios' (@($parcelas | Where-Object Eligible).Count -ge 12)
        Confere 'vizinhoForaDoCatalogo' (@($parcelas|Where-Object {$_.Path -eq (Join-Path $area 'vizinho') -or $_.Name -eq 'vizinho'}).Count -eq 0)
        $k=Get-Item $chave
        foreach($p in 'pai','filho'){
            Confere ($p+'ArquivoCapturado') ((BytesIguais (Join-Path $area ($p+'-novo')) 71) -and (BytesIguais (Join-Path $area ($p+'-alterado')) 72) -and -not [IO.File]::Exists((Join-Path $area ($p+'-apagado'))))
            Confere ($p+'RegistroCapturado') ($k.GetValue(($p+'-novo')) -eq 'criado' -and $k.GetValue(($p+'-alterado')) -eq 72 -and $null -eq $k.GetValue(($p+'-apagado')))
        }
        $k.Dispose()
        # Alteração posterior à sessão: o valor e o arquivo precisam sobreviver ao lote.
        [IO.File]::WriteAllBytes((Join-Path $area 'posterior'),(Pagina 111))
        Set-ItemProperty -LiteralPath $chave -Name posterior -Value 111
        $lote=@(Undo-EstratoInstallation -Id $cap.Id -All -BackupDirectory $backup)
        $result.reversoes=@($lote | Group-Object Status | Select-Object Name,Count)
        $result.bloqueadas=@($lote|Where-Object Status -eq 'Blocked'|Select-Object Id,Message)
        $k=Get-Item $chave
        foreach($p in 'pai','filho'){
            Confere ($p+'ArquivoCriadoRemovido') (-not [IO.File]::Exists((Join-Path $area ($p+'-novo'))))
            Confere ($p+'ArquivoModificadoRestaurado') (BytesIguais (Join-Path $area ($p+'-alterado')) 41)
            Confere ($p+'ArquivoApagadoRestaurado') (BytesIguais (Join-Path $area ($p+'-apagado')) 42)
            Confere ($p+'ValorCriadoRemovido') ($null -eq $k.GetValue(($p+'-novo')))
            Confere ($p+'ValorModificadoRestaurado') ($k.GetValue(($p+'-alterado')) -eq 41 -and $k.GetValueKind(($p+'-alterado')) -eq 'DWord')
            $dados=$k.GetValue(($p+'-apagado'))
            Confere ($p+'ValorApagadoRestaurado') ($null -ne $dados -and [Convert]::ToBase64String($dados) -eq 'CBP9AQ==' -and $k.GetValueKind(($p+'-apagado')) -eq 'Binary')
        }
        Confere 'terceiroPreservado' ((BytesIguais (Join-Path $area 'misto') 99) -and $k.GetValue('misto') -eq 99)
        Confere 'posteriorPreservado' ((BytesIguais (Join-Path $area 'posterior') 111) -and $k.GetValue('posterior') -eq 111)
        Confere 'vizinhoPreservado' ((BytesIguais (Join-Path $area 'vizinho') 51) -and $k.GetValue('vizinho') -eq 51)
        $k.Dispose()
    }else{
        $chave='HKLM:\SOFTWARE\7-Zip'
        if(Test-Path $chave){throw 'O convidado para esta execução precisa estar sem o 7-Zip.'}
        $alvo=if($VolumeNTFSPara7Zip){Join-Path $tmpNTFS ('Produto-'+$id)}else{Join-Path $env:ProgramFiles '7-Zip'}
        if(Test-Path -LiteralPath $alvo){throw 'O destino do 7-Zip precisa estar ausente neste convidado descartável.'}
        $result.destino=$alvo
        $vizinho=Join-Path $area 'vizinho.txt'
        [IO.File]::WriteAllText($vizinho,'dados do vizinho')
        $null=New-Item -Path $chave
        foreach($nome in 'Path','Path64','Vizinho'){$null=New-ItemProperty -LiteralPath $chave -Name $nome -PropertyType String -Value ('antes '+$nome)}
        Copy-Item (Join-Path $PSScriptRoot '7z2606-x64.exe') $pasta
        $argumentos=if($VolumeNTFSPara7Zip){'/S /D='+$alvo}else{'/S'}
        $cap=New-EstratoInstallation -Installer (Join-Path $pasta '7z2606-x64.exe') -Arguments $argumentos @comum
        $s=Get-EstratoInstallation -Id $cap.Id -BackupDirectory $backup
        Indicadores $s
        $result.destinoAntes='Ausente'
        $result.arquivosInstalados=@([IO.Directory]::EnumerateFiles($alvo,'*','AllDirectories')).Count
        Confere 'instalados107Arquivos' ($result.arquivosInstalados -eq 107)
        $exe=Join-Path $alvo '7z.exe'
        $observado=@($s.Atividade|Where-Object {$_.caminho -eq $exe -and $_.operacoes -contains 'criado'})
        Confere 'executavelDescobertoNoDestino' ($observado.Count -eq 1 -and (Test-Path -LiteralPath $exe))
        $arquivos=@($s.Mudancas|Where-Object {$_.Eligible -and $_.Kind -eq 'File' -and $_.Action -eq 'Created' -and $_.Path -like ($alvo+'\*') -and $_.Path -notlike '*\History.txt'} | Sort-Object Path)
        $result.arquivosReversiveisNoDestino=@($s.Mudancas|Where-Object {$_.Eligible -and $_.Kind -eq 'File' -and $_.Path -like ($alvo+'\*')}).Count
        $result.ioDoSistema=@($s.Atividade|Where-Object {$_.ioSistema -and $_.caminho.StartsWith($alvo+'\',[StringComparison]::OrdinalIgnoreCase)}|Select-Object caminho,ioSistema,conflito,motivo,observacao)
        if($VolumeNTFSPara7Zip){Confere 'arquivoComReversaoNoNTFS' ($arquivos.Count -gt 0)}
        $result.motivo7zExe=[string]$observado[0].motivo
        $result.escritores7zExe=@($observado[0].terceiros)
        $item=@($arquivos|Select-Object -First 1)
        if(!$item.Count){
            # O cache do Windows pode gravar após o executável terminar. O produto
            # permite selecionar individualmente um valor comprovado nessas sessões.
            $item=@($s.Mudancas|Where-Object {$_.Eligible -and $_.Kind -eq 'RegistryValue' -and $_.Name -eq 'Path' -and $_.Path -eq 'HKLM64\SOFTWARE\7-Zip'})
        }
        $result.selecaoIndividual=@($item|Select-Object Kind,Name,Path)
        if($item.Count -ne 1){throw 'Nenhum item individual comprovadamente reversível foi oferecido.'}
        $um=Undo-EstratoInstallation -Id $s.Id -ItemIds @($item[0].Id) -BackupDirectory $backup
        $releitura=if($item[0].Kind -eq 'File'){!(Test-Path -LiteralPath $item[0].Path)}else{(Get-ItemPropertyValue -LiteralPath $chave -Name Path) -eq 'antes Path'}
        Confere 'desfazerIndividual' ($um.Status -eq 'Applied' -and $releitura)
        $hist=Join-Path $alvo 'History.txt'
        [IO.File]::AppendAllText($hist,'posterior')
        $hash=(Get-FileHash -LiteralPath $hist).Hash
        Set-ItemProperty -LiteralPath $chave -Name Path64 -Value 'posterior'
        $lote=@(Undo-EstratoInstallation -Id $s.Id -All -BackupDirectory $backup)
        $result.reversoes=@($lote | Group-Object Status | Select-Object Name,Count)
        $restantes=if([IO.Directory]::Exists($alvo)){@([IO.Directory]::EnumerateFiles($alvo,'*','AllDirectories'))}
        $result.arquivosRestantes=@($restantes|Where-Object {$_}).Count
        $result.arquivosRemovidosNoDestino=$result.arquivosInstalados-$result.arquivosRestantes
        $result.exemplosPreservados=@($restantes|Where-Object {$_}|ForEach-Object {$_.Substring($alvo.Length+1)}|Sort-Object|Select-Object -First 12)
        $result.catalogoPorTipo=@($s.Mudancas|Group-Object Kind|Select-Object Name,Count)
        $k=Get-Item $chave
        Confere 'registroAnterior' ($k.GetValue('Path') -eq 'antes Path')
        Confere 'escritaPosteriorPreservada' ($k.GetValue('Path64') -eq 'posterior' -and (Get-FileHash -LiteralPath $hist).Hash -eq $hash)
        Confere 'vizinhosPreservados' ($k.GetValue('Vizinho') -eq 'antes Vizinho' -and [IO.File]::ReadAllText($vizinho) -eq 'dados do vizinho')
        if($item.Count -eq 1){
            $refeito=Undo-EstratoInstallation -Id $s.Id -ItemIds @($item[0].Id) -BackupDirectory $backup
            Confere 'idempotente' ($refeito.Status -eq 'AlreadyApplied')
        }
        $k.Dispose()
    }
    Confere 'requestersVssEncerrados' (@(Get-Process -Name VssEstrato -ErrorAction SilentlyContinue).Count -eq 0)
    $result.aprovado=$checks.Count -gt 0 -and @($checks.Values|Where-Object {$_ -ne $true}).Count -eq 0
}catch{
    $result.erro=$_.Exception.GetBaseException().Message
    $result.local=$_.ScriptStackTrace
    $result.aprovado=$false
}
[IO.File]::WriteAllText(('C:\Saidas\'+$Caso+'.json'),($result|ConvertTo-Json -Depth 8),$enc)
if(-not $result.aprovado){exit 7}
