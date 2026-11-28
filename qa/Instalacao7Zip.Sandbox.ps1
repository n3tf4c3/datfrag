#requires -Version 5.1
<#
.SYNOPSIS
Valida uma instalação do 7-Zip 26.06 e seu desfazer dentro de um Windows Sandbox descartável.
.DESCRIPTION
O host prepara as entradas verificadas e lê o resultado. Todas as instalações, mutações de
Registro e operações de reversão do teste executam em um novo convidado identificado por GUID.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Instalador7Zip,
    [Parameter(Mandatory)][string]$Procmon64,
    [Parameter(Mandatory)][switch]$AceitarLicencaProcmonNoSandbox
)
$ErrorActionPreference = 'Stop'
if (-not $AceitarLicencaProcmonNoSandbox) { throw 'A captura de teste requer a licença do Process Monitor no convidado.' }
$wsb = (Get-Command wsb.exe -ErrorAction Stop).Source
$hashSetup = '9B697F65ECC2D9B0152F5EE96D72DDE522A7827690349D9307935DACF40F42EC'
$hashPm = 'AA0B10E936FEEA464348695F8A85A2DCAFD2CB3DABD1D47D8A57E7594783B27B'
if ((Get-FileHash -LiteralPath $Instalador7Zip).Hash -ne $hashSetup) { throw 'O executável não corresponde ao 7-Zip 26.06 x64 usado nesta prova.' }
if ((Get-FileHash -LiteralPath $Procmon64).Hash -ne $hashPm -or
    (Get-AuthenticodeSignature -LiteralPath $Procmon64).Status -ne 'Valid') { throw 'Process Monitor 4.13 x64 com assinatura válida é necessário.' }
$repositorio = Split-Path -Parent $PSScriptRoot
$id = [guid]::NewGuid().Guid
$tempPai = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$laboratorio = Join-Path $tempPai ('estrato-lab-' + $id)
if (Test-Path -LiteralPath $laboratorio) { throw 'Colisão no diretório de teste.' }
$entrada = Join-Path $laboratorio 'entrada'
$saida = Join-Path $laboratorio 'saida'
$tentouIniciar = $false
try {
    [void][IO.Directory]::CreateDirectory($entrada)
    [void][IO.Directory]::CreateDirectory($saida)
    Copy-Item -LiteralPath $Instalador7Zip -Destination (Join-Path $entrada '7z2606-x64.exe')
    Copy-Item -LiteralPath $Procmon64 -Destination (Join-Path $entrada 'Procmon64.exe')
    Copy-Item -LiteralPath (Join-Path $repositorio 'instalador') -Destination $entrada -Recurse
    $prova = @'
$ErrorActionPreference = 'Stop'
try {
    if (-not [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { throw 'A prova requer a identidade do convidado.' }
    if (Test-Path 'HKLM:\SOFTWARE\7-Zip') { throw 'O convidado precisa estar limpo.' }
    $pasta = Join-Path ([IO.Path]::GetTempPath()) ('estrato-qa-' + [guid]::NewGuid().ToString('N'))
    $alvo = Join-Path $pasta '7-Zip'
    $backup = Join-Path $pasta 'cofre'
    [void][IO.Directory]::CreateDirectory($alvo)
    $chave = 'HKLM:\SOFTWARE\7-Zip'
    [void](New-Item -Path $chave)
    [void](New-ItemProperty -LiteralPath $chave -Name Path -PropertyType String -Value 'Antes da instalação')
    [void](New-ItemProperty -LiteralPath $chave -Name Path64 -PropertyType String -Value 'Antes da instalação x64')
    [void](New-ItemProperty -LiteralPath $chave -Name ValorVizinho -PropertyType DWord -Value 351)
    [IO.File]::WriteAllText((Join-Path $alvo 'vizinho.txt'),'pertence a outro programa')
    Copy-Item -LiteralPath 'C:\Entradas\instalador' -Destination $pasta -Recurse
    Copy-Item -LiteralPath 'C:\Entradas\7z2606-x64.exe','C:\Entradas\Procmon64.exe' -Destination $pasta
    . (Join-Path $pasta 'instalador\Sessao.ps1')
    $cap = New-EstratoInstallation -Installer (Join-Path $pasta '7z2606-x64.exe') -Arguments ('/S /D=' + $alvo) -Procmon (Join-Path $pasta 'Procmon64.exe') -FileRoots @($alvo) -RegistryRoots @('HKLM64\Software\7-Zip') -BackupDirectory $backup -AcceptProcmonLicense
    $lida = Get-EstratoInstallation -Id $cap.Id -BackupDirectory $backup
    if (!$lida.Integra -or $lida.ExitCode -ne 0 -or !(Test-Path (Join-Path $backup ($lida.Id + '.antes.age')))) { throw 'A captura não foi declarada íntegra, as pré-imagens não persistiram ou a instalação falhou.' }
    $executavel = Join-Path $alvo '7z.exe'
    $item = @($lida.Mudancas | Where-Object { $_.Kind -eq 'File' -and $_.Path -eq $executavel -and $_.Eligible })
    if ($item.Count -ne 1) { throw 'O binário ficou fora da cobertura comprovada desta execução.' }
    $unica = Undo-EstratoInstallation -Id $lida.Id -ItemIds @($item[0].Id) -BackupDirectory $backup
    if ($unica.Status -ne 'Applied' -or (Test-Path -LiteralPath $executavel)) { throw 'Falha na reversão individual do executável.' }
    $historico = Join-Path $alvo 'History.txt'
    [IO.File]::AppendAllText($historico,'mudança posterior ao instalador')
    $hashHistorico = (Get-FileHash -LiteralPath $historico).Hash
    Set-ItemProperty -LiteralPath $chave -Name Path64 -Value 'Sob controle de outro programa'
    $lote = @(Undo-EstratoInstallation -Id $lida.Id -All -BackupDirectory $backup)
    $refeito = Undo-EstratoInstallation -Id $lida.Id -ItemIds @($item[0].Id) -BackupDirectory $backup
    $reg = Get-Item -LiteralPath $chave
    $confirmacoes = [ordered]@{
        registroAnterior = $reg.GetValue('Path') -eq 'Antes da instalação'
        registroEmConflito = $reg.GetValue('Path64') -eq 'Sob controle de outro programa'
        registroVizinho = $reg.GetValue('ValorVizinho') -eq 351
        arquivoEmConflito = (Get-FileHash -LiteralPath $historico).Hash -eq $hashHistorico
        arquivoVizinho = [IO.File]::ReadAllText((Join-Path $alvo 'vizinho.txt')) -eq 'pertence a outro programa'
        idempotente = $refeito.Status -eq 'AlreadyApplied'
    }
    $relatorio = [ordered]@{ id=$lida.Id; elegiveis=@($lida.Mudancas|Where-Object Eligible).Count; verificacoes=$confirmacoes; resultadosLote=@($lote|Group-Object Status|Select-Object Name,Count) }
    $relatorio | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 -LiteralPath 'C:\Saidas\resultado.json'
    if (@($confirmacoes.Values|Where-Object {$_ -ne $true}).Count) { exit 3 }
    exit 0
} catch {
    [pscustomobject]@{erro=$_.Exception.Message;linha=$_.InvocationInfo.ScriptLineNumber} | ConvertTo-Json | Set-Content -Encoding utf8 -LiteralPath 'C:\Saidas\resultado.json'
    exit 7
}
'@
    [IO.File]::WriteAllText((Join-Path $entrada 'verificar.ps1'),$prova,[Text.UTF8Encoding]::new($true))
    $config = '<Configuration><Networking>Disable</Networking><ClipboardRedirection>Disable</ClipboardRedirection><vGPU>Disable</vGPU><AudioInput>Disable</AudioInput><VideoInput>Disable</VideoInput><PrinterRedirection>Disable</PrinterRedirection><MappedFolders><MappedFolder><HostFolder>' +
      [Security.SecurityElement]::Escape($entrada) + '</HostFolder><SandboxFolder>C:\Entradas</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder><MappedFolder><HostFolder>' +
      [Security.SecurityElement]::Escape($saida) + '</HostFolder><SandboxFolder>C:\Saidas</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder></MappedFolders></Configuration>'
    $tentouIniciar = $true
    & $wsb start --id $id --config $config --raw | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'O Windows Sandbox não iniciou a instância exclusiva.' }
    $resultado = & $wsb exec --id $id --run-as System --command 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File C:\Entradas\verificar.ps1' --raw | ConvertFrom-Json
    $relatorio = Get-Content -LiteralPath (Join-Path $saida 'resultado.json') -Raw -Encoding utf8 | ConvertFrom-Json
    $relatorio
    if (!$resultado -or $null -eq $resultado.ExitCode -or $resultado.ExitCode -ne 0) { throw 'Consulte o relatório da prova no convidado.' }
} finally {
    if ($tentouIniciar) {
        $ativas = & $wsb list --raw | ConvertFrom-Json
        if ($ativas.WindowsSandboxEnvironments.Id -contains $id) {
            & $wsb stop --id $id --raw | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Fechamento da instância $id não confirmado. Temporários preservados em $laboratorio." }
        }
    }
    if (Test-Path -LiteralPath $laboratorio) {
        $resolvida = (Resolve-Path -LiteralPath $laboratorio).ProviderPath
        if ([IO.Path]::GetDirectoryName($resolvida) -ne $tempPai -or [IO.Path]::GetFileName($resolvida) -ne ('estrato-lab-' + $id)) { throw 'Diretório temporário inesperado durante a limpeza.' }
        Remove-Item -LiteralPath $resolvida -Recurse -Force
    }
}
