#requires -Version 5.1
<# .SYNOPSIS
Executa instalações monitoradas no Windows Sandbox. -FalhaGuiada testa um instalador com saída 23
e a recuperação pelo histórico. Também verifica o motor com catálogo em memória no mesmo convidado.
#>
[CmdletBinding(DefaultParameterSetName='Automatico')]param(
    [Parameter(Mandatory,ParameterSetName='Automatico')][string]$Instalador7Zip,
    [Parameter(Mandatory,ParameterSetName='Falha')][switch]$FalhaGuiada,
    [Parameter(Mandatory)][string]$Procmon64,
    [Parameter(Mandatory)][switch]$AceitarLicencaProcmonNoSandbox,
    [Parameter(ParameterSetName='Automatico')][switch]$VolumeNTFSPara7Zip
)
$ErrorActionPreference='Stop'
if(!$AceitarLicencaProcmonNoSandbox){throw 'O teste precisa do aceite da licença do Process Monitor no convidado.'}
if(!$FalhaGuiada -and (Get-FileHash -LiteralPath $Instalador7Zip).Hash -ne '9B697F65ECC2D9B0152F5EE96D72DDE522A7827690349D9307935DACF40F42EC'){throw 'O teste requer o 7-Zip 26.06 para x64.'}
if((Get-FileHash -LiteralPath $Procmon64).Hash -ne 'AA0B10E936FEEA464348695F8A85A2DCAFD2CB3DABD1D47D8A57E7594783B27B' -or
   (Get-AuthenticodeSignature -LiteralPath $Procmon64).Status -ne 'Valid'){throw 'Process Monitor oficial 4.13 x64 necessário.'}
$wsb=(Get-Command wsb.exe).Source
$id=[guid]::NewGuid().Guid
$tempBase=Join-Path $PSScriptRoot '.temporarios'
$lab=Join-Path $tempBase ('estrato-qa-auto-'+$id)
$entrada=Join-Path $lab 'entrada'
$saida=Join-Path $lab 'saida'
if(Test-Path -LiteralPath $lab){throw 'Colisão na área de teste.'}
$iniciada=$false
try {
    $null=New-Item -ItemType Directory -Path $lab,$entrada,$saida
    if($FalhaGuiada){
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Falha.Convidado.ps1'),(Join-Path $PSScriptRoot 'Falha.Instalador.ps1'),(Join-Path $PSScriptRoot 'Falha.Motor.ps1'),(Join-Path $PSScriptRoot '..\docs\branding\datfrag.ico') -Destination $entrada
    }else{Copy-Item -LiteralPath $Instalador7Zip -Destination (Join-Path $entrada '7z2606-x64.exe')}
    Copy-Item -LiteralPath $Procmon64 -Destination (Join-Path $entrada 'Procmon64.exe')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Automatico.Fixture.cs'),(Join-Path $PSScriptRoot 'Automatico.Convidado.ps1'),(Join-Path $PSScriptRoot 'RegistroAuto.Convidado.ps1') -Destination $entrada
    $tagRegistro=$id.Replace('-','')
    [IO.File]::WriteAllText((Join-Path $entrada ('sandbox-registro-'+$tagRegistro)),'')
    Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'instalador') -Recurse -Destination $entrada
    $config='<Configuration><Networking>Disable</Networking><ClipboardRedirection>Disable</ClipboardRedirection><vGPU>Disable</vGPU><AudioInput>Disable</AudioInput><VideoInput>Disable</VideoInput><PrinterRedirection>Disable</PrinterRedirection><MemoryInMB>6144</MemoryInMB><MappedFolders><MappedFolder><HostFolder>'+
        [Security.SecurityElement]::Escape($entrada)+'</HostFolder><SandboxFolder>C:\Entradas</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder><MappedFolder><HostFolder>'+
        [Security.SecurityElement]::Escape($saida)+'</HostFolder><SandboxFolder>C:\Saidas</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder></MappedFolders></Configuration>'
    if($FalhaGuiada){
        $comando='powershell.exe -STA -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File C:\Entradas\Automatico.Convidado.ps1 -Caso Falha -Sessao '+$tagRegistro
        $config=$config.Replace('</Configuration>','<LogonCommand><Command>'+$comando+'</Command></LogonCommand></Configuration>')
    }
    $iniciada=$true
    $null=& $wsb start --id $id --config $config --raw
    if($LASTEXITCODE -ne 0){throw 'Falha ao criar o convidado.'}
    $falhas=@()
    $casos=if($FalhaGuiada){@('Falha')}else{@('Fixture','7zip','Registro')}
    foreach($caso in $casos){
        $roteiro=if($caso -eq 'Registro'){"C:\Entradas\RegistroAuto.Convidado.ps1 -Sessao "+$tagRegistro}else{"C:\Entradas\Automatico.Convidado.ps1 -Caso "+$caso+" -Sessao "+$tagRegistro}
        if($caso -eq '7zip' -and $VolumeNTFSPara7Zip){$roteiro+=' -VolumeNTFSPara7Zip'}
        if($FalhaGuiada){
            $null=Start-Process -FilePath $wsb -ArgumentList @('connect','--id',$id,'--raw') -WindowStyle Hidden
            $limite=[datetime]::UtcNow.AddMinutes(8)
            $agendado=$false
            while(!(Test-Path -LiteralPath (Join-Path $saida 'Falha.json')) -and [datetime]::UtcNow -lt $limite){
                if(!$agendado -and (Test-Path -LiteralPath (Join-Path $saida 'desktop-pronto'))){
                    $tarefa=& $wsb exec --id $id --run-as System --command ($comando+' -AgendarFalha') --raw | ConvertFrom-Json
                    if($LASTEXITCODE -ne 0 -or $null -eq $tarefa.ExitCode -or $tarefa.ExitCode -ne 0){throw 'Falha ao iniciar a tarefa interativa elevada na VM.'}
                    $agendado=$true
                }
                Start-Sleep -Seconds 1
            }
            if(!(Test-Path -LiteralPath (Join-Path $saida 'Falha.json'))){throw 'O ensaio interativo não gerou resultado no prazo.'}
            $status=@{ExitCode=0}
        }else{
            $status=& $wsb exec --id $id --run-as System --command ("powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "+$roteiro) --raw | ConvertFrom-Json
        }
        $res=Get-Content (Join-Path $saida ($caso+'.json')) -Raw -Encoding utf8 | ConvertFrom-Json
        $res
        if($null -eq $status.ExitCode -or $status.ExitCode -ne 0 -or !$res.aprovado){
            $falhas+=($caso+' (código '+$status.ExitCode+'): '+$res.erro+' '+$res.local)
        }
    }
    if($falhas.Count){throw ('Casos reprovados: '+($falhas -join ', '))}
}finally{
    if($iniciada){
        $vms=& $wsb list --raw | ConvertFrom-Json
        if($vms.WindowsSandboxEnvironments.Id -contains $id){
            $null=& $wsb stop --id $id --raw
            if($LASTEXITCODE -ne 0){throw ('Não foi possível confirmar o fechamento. Área de teste em '+$lab)}
        }
    }
    if(Test-Path -LiteralPath $lab){
        $real=(Resolve-Path -LiteralPath $lab).ProviderPath
        if([IO.Path]::GetDirectoryName($real) -ne $tempBase -or [IO.Path]::GetFileName($real) -ne ('estrato-qa-auto-'+$id)){throw 'Área temporária fora do escopo.'}
        Remove-Item -LiteralPath $real -Recurse -Force
    }
}
