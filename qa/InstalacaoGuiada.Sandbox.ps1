#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName='DatFrag')]param(
    [Parameter(Mandatory,ParameterSetName='DatFrag')][Parameter(Mandatory,ParameterSetName='Fabricante')][string]$Instalador7Zip,
    [Parameter(Mandatory,ParameterSetName='DatFrag')][string]$Procmon64,
    [Parameter(Mandatory,ParameterSetName='DatFrag')][switch]$AceitarLicencaProcmonNoSandbox,
    [switch]$RedeParaReputacao,
    [Parameter(Mandatory,ParameterSetName='Fabricante')][switch]$ApenasFornecedor,
    [Parameter(Mandatory,ParameterSetName='Painel')][switch]$ApenasPainel
)
$ErrorActionPreference='Stop'
if(!$ApenasPainel -and (Get-FileHash -LiteralPath $Instalador7Zip).Hash -ne '9B697F65ECC2D9B0152F5EE96D72DDE522A7827690349D9307935DACF40F42EC'){throw 'Use o 7-Zip 26.06 x64.'}
if($PSCmdlet.ParameterSetName -eq 'DatFrag'){
    if(!$AceitarLicencaProcmonNoSandbox){throw 'Aceite a licença do Procmon para este convidado.'}
    if((Get-FileHash -LiteralPath $Procmon64).Hash -ne 'AA0B10E936FEEA464348695F8A85A2DCAFD2CB3DABD1D47D8A57E7594783B27B' -or (Get-AuthenticodeSignature -LiteralPath $Procmon64).Status -ne 'Valid'){throw 'Use o Procmon 4.13 x64 oficial assinado.'}
}
$wsb=(Get-Command wsb.exe -ErrorAction Stop).Source
$id=[guid]::NewGuid().Guid
$raiz=Join-Path $PSScriptRoot '.temporarios'
$lab=Join-Path $raiz ('guiada-'+$id)
$entrada=Join-Path $lab 'entrada'
$saida=Join-Path $lab 'saida'
$projeto=Split-Path $PSScriptRoot -Parent
$vm=$false
if(Test-Path -LiteralPath $lab){throw 'Identificador temporário já existe.'}
try{
    $null=New-Item -ItemType Directory -Path $entrada,$saida
    if(!$ApenasFornecedor){
        $null=New-Item -ItemType Directory -Path (Join-Path $entrada 'docs\branding')
        Copy-Item -LiteralPath (Join-Path $projeto 'docs\branding\datfrag.ico') -Destination (Join-Path $entrada 'docs\branding')
        Copy-Item -LiteralPath (Join-Path $projeto 'instalador') -Destination $entrada -Recurse
        if(!$ApenasPainel){Copy-Item -LiteralPath $Procmon64 -Destination (Join-Path $entrada 'instalador\bin\Procmon64.exe')}
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'InstalacaoGuiada.Convidado.ps1'),(Join-Path $PSScriptRoot 'InstalacaoGuiada.Controles.cs') -Destination $entrada
    if(!$ApenasPainel){Copy-Item -LiteralPath $Instalador7Zip -Destination (Join-Path $entrada '7z2606-x64.exe')}
    [IO.File]::WriteAllText((Join-Path $entrada ('sandbox-'+$id)),'DatFrag QA')
    if($ApenasFornecedor){[IO.File]::WriteAllText((Join-Path $entrada 'controle-fornecedor'),'')}
    if($ApenasPainel){[IO.File]::WriteAllText((Join-Path $entrada 'painel-sem-sessao'),'')}
    $comando='powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File C:\Entradas\InstalacaoGuiada.Convidado.ps1 -Sessao '+$id
    $rede='<Networking>Disable</Networking>'
    if($RedeParaReputacao){$rede='';[IO.File]::WriteAllText((Join-Path $entrada 'rede-padrao'),'')}
    $config='<Configuration>'+$rede+'<ClipboardRedirection>Disable</ClipboardRedirection><vGPU>Disable</vGPU><AudioInput>Disable</AudioInput><VideoInput>Disable</VideoInput><PrinterRedirection>Disable</PrinterRedirection><MemoryInMB>6144</MemoryInMB><MappedFolders><MappedFolder><HostFolder>'+
        [Security.SecurityElement]::Escape($entrada)+'</HostFolder><SandboxFolder>C:\Entradas</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder><MappedFolder><HostFolder>'+
        [Security.SecurityElement]::Escape($saida)+'</HostFolder><SandboxFolder>C:\Saidas</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder></MappedFolders><LogonCommand><Command>'+
        $comando+'</Command></LogonCommand></Configuration>'
    $vm=$true
    $res=& $wsb start --id $id --config $config --raw
    if($LASTEXITCODE -ne 0){throw ("Falha ao iniciar a VM: "+$res)}
    Write-Verbose ('Sandbox '+$id)
    $null=Start-Process -FilePath $wsb -ArgumentList @('connect','--id',$id,'--raw') -WindowStyle Hidden
    $relatorio=Join-Path $saida 'resultado.json'
    $progresso=Join-Path $saida 'progresso.txt'
    $prazo=[datetime]::UtcNow.AddMinutes(12)
    $ultima=''
    $agendado=$false
    while(!(Test-Path -LiteralPath $relatorio) -and [datetime]::UtcNow -lt $prazo){
        if(!$agendado -and (Test-Path -LiteralPath (Join-Path $saida 'desktop-pronto'))){
            $estado=& $wsb exec --id $id --run-as System --command ($comando+' -Agendar') --raw
            if($LASTEXITCODE -ne 0 -or ($estado|ConvertFrom-Json).ExitCode -ne 0){throw ('Falha ao iniciar a tarefa no desktop do convidado: '+$estado)}
            $agendado=$true
        }
        if(Test-Path -LiteralPath $progresso){
            $etapa=Get-Content -LiteralPath $progresso -Encoding utf8 -ErrorAction SilentlyContinue | Select-Object -Last 1
            if($ultima -ne $etapa){Write-Verbose $etapa;$ultima=$etapa}
        }
        Start-Sleep -Seconds 1
    }
    if(!(Test-Path -LiteralPath $relatorio)){throw ('Sem resultado do convidado. Última etapa: '+$ultima)}
    $json=Get-Content -LiteralPath $relatorio -Raw -Encoding utf8
    $json
    if(!($json|ConvertFrom-Json).aprovado){throw 'O fluxo guiado reprovou no Sandbox.'}
}finally{
    if($vm){
        $lista=& $wsb list --raw | ConvertFrom-Json
        if($lista.WindowsSandboxEnvironments.Id -contains $id){
            $null=& $wsb stop --id $id --raw
            if($LASTEXITCODE -ne 0){throw ('Falha ao fechar a VM. Temporários preservados em '+$lab)}
        }
    }
    if(Test-Path -LiteralPath $lab){
        $real=(Resolve-Path -LiteralPath $lab).ProviderPath
        if([IO.Path]::GetDirectoryName($real) -ne [IO.Path]::GetFullPath($raiz) -or [IO.Path]::GetFileName($real) -ne ('guiada-'+$id)){throw 'Área temporária fora do escopo.'}
        Remove-Item -LiteralPath $real -Recurse -Force
    }
}
