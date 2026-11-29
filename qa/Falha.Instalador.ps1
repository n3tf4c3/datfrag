#requires -Version 5.1
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$Identificador,
    [Parameter(Mandatory)][ValidateSet('preparar','pai','filho')][string]$Papel,
    [switch]$PastaNova
)
$ErrorActionPreference='Stop'
$area=Join-Path 'R:\' ('estrato-qa-'+$Identificador)
$registro='HKLM:\SOFTWARE\EstratoQa'+$Identificador
if([IO.DriveInfo]::new('R').VolumeLabel -ne 'EstratoQA' -or
    [IO.File]::ReadAllText((Join-Path $area 'criado-pelo-teste.txt')) -cne $Identificador -or
    !(Test-Path -LiteralPath $registro)){
    throw 'A fixture requer a pasta e a chave de teste no volume descartável.'
}
$origem=Join-Path $area 'originais'
if($Papel -eq 'preparar'){
    $chave=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(('SOFTWARE\EstratoQa'+$Identificador),$true)
    try{
        foreach($autor in 'pai','filho'){
            $chave.SetValue(($autor+'-alterado'),41,[Microsoft.Win32.RegistryValueKind]::DWord)
            $chave.SetValue(($autor+'-apagado'),[byte[]](8,19,253,1),[Microsoft.Win32.RegistryValueKind]::Binary)
        }
        foreach($nome in 'posterior','vizinho'){$chave.SetValue($nome,51,[Microsoft.Win32.RegistryValueKind]::DWord)}
    }finally{$chave.Dispose()}
    $null=New-Item -ItemType Directory -Path $origem
    foreach($autor in 'pai','filho'){
        [IO.File]::WriteAllBytes((Join-Path $origem ($autor+'-novo')),[byte[]](,71*4096))
        [IO.File]::WriteAllBytes((Join-Path $origem ($autor+'-alterado')),[byte[]](,72*4096))
        [IO.File]::WriteAllBytes((Join-Path $area ($autor+'-alterado')),[byte[]](,41*4096))
        [IO.File]::WriteAllBytes((Join-Path $area ($autor+'-apagado')),[byte[]](,42*4096))
    }
    [IO.File]::WriteAllBytes((Join-Path $area 'vizinho'),[byte[]](,51*4096))
    [IO.File]::WriteAllBytes((Join-Path $area 'posterior'),[byte[]](,51*4096))
    [IO.File]::WriteAllBytes((Join-Path $origem 'posterior'),[byte[]](,73*4096))
    exit 0
}
$nomes=@(($Papel+'-novo'),($Papel+'-alterado'))
if($Papel -eq 'pai'){$nomes+='posterior'}
# /J pede cópia sem buffer, para o trace poder atribuir as gravações ao processo.
& (Join-Path ([Environment]::SystemDirectory) 'robocopy.exe') $origem $area @nomes /J /IS /R:0 /W:0 /NFL /NDL /NJH /NJS /NP | Out-Null
if($LASTEXITCODE -ge 8){throw ('A cópia da fixture falhou, código '+$LASTEXITCODE)}
if($PastaNova){
    if([IO.Path]::GetTempPath().TrimEnd('\') -ne (Join-Path $area 'temp')){throw 'A nova pasta deve ficar no volume NTFS privado do teste.'}
    $destino=Join-Path ([IO.Path]::GetTempPath()) ('DatFragQA-'+$Identificador)
    if($Papel -eq 'pai'){
        if(Test-Path -LiteralPath $destino){throw 'A pasta de instalação do teste já existe.'}
        $null=New-Item -ItemType Directory -Path $destino
    }
    $novos=@($Papel+'-novo')
    if($Papel -eq 'pai'){$novos+='posterior'}
    & (Join-Path ([Environment]::SystemDirectory) 'robocopy.exe') $origem $destino @novos /J /IS /R:0 /W:0 /NFL /NDL /NJH /NJS /NP | Out-Null
    if($LASTEXITCODE -ge 8){throw 'Falha na cópia para a nova pasta de instalação do teste.'}
    [IO.File]::Open((Join-Path $destino ($Papel+'-marca')),[IO.FileMode]::CreateNew).Dispose()
    $cfg=[Text.Encoding]::UTF8.GetBytes('configuração criada pelo '+$Papel)
    $saida=[IO.FileStream]::new((Join-Path $destino ($Papel+'-config.txt')),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
    try{$saida.Write($cfg,0,$cfg.Length);$saida.Flush($true)}finally{$saida.Dispose()}
}
Remove-Item -LiteralPath (Join-Path $area ($Papel+'-apagado'))
$chave=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(('SOFTWARE\EstratoQa'+$Identificador),$true)
try{
    $chave.SetValue(($Papel+'-novo'),'criado',[Microsoft.Win32.RegistryValueKind]::String)
    $chave.SetValue(($Papel+'-alterado'),72,[Microsoft.Win32.RegistryValueKind]::DWord)
    $chave.DeleteValue(($Papel+'-apagado'))
    if($Papel -eq 'pai'){
        $chave.SetValue('posterior',73,[Microsoft.Win32.RegistryValueKind]::DWord)
        $chave.SetValue('removido-antes',73,[Microsoft.Win32.RegistryValueKind]::DWord)
    }
}finally{$chave.Dispose()}
if($Papel -eq 'filho'){exit 0}
$opcoes=@()
if($PastaNova){$opcoes=@('-PastaNova')}
& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -File $PSCommandPath -Identificador $Identificador -Papel filho @opcoes
if($LASTEXITCODE -ne 0){throw 'O filho da fixture falhou antes do previsto.'}
exit 23
