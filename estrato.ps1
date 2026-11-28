[CmdletBinding()]
param(
    [ValidateRange(0, 65535)][int]$Porta = 48766,
    [switch]$AbrirPainel,
    [switch]$ModoTeste,
    [string]$RaizTeste,
    [string]$SessoesTeste
)

$ErrorActionPreference = 'Stop'
$pastaAplicativo = $PSScriptRoot
$armazenamento = Join-Path $pastaAplicativo 'sessoes'
$temporarios = Join-Path $pastaAplicativo 'qa\.temporarios'
if ($ModoTeste) {
    if (-not $RaizTeste -or -not $SessoesTeste) {
        throw 'O teste exige -RaizTeste e -SessoesTeste em uma pasta descartavel propria.'
    }
    $RaizTeste = [IO.Path]::GetFullPath($RaizTeste).TrimEnd('\')
    $armazenamento = [IO.Path]::GetFullPath($SessoesTeste).TrimEnd('\')
    $areaTeste = [IO.Directory]::GetParent($RaizTeste)
    $basesTeste = @($temporarios, [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\'))
    if (-not $areaTeste -or -not $areaTeste.Parent -or $areaTeste.Parent.FullName -notin $basesTeste -or
        $areaTeste.Name -notmatch '^estrato-teste-[0-9a-z-]+$' -or
        [IO.Path]::GetDirectoryName($armazenamento) -ne $areaTeste.FullName -or
        $RaizTeste -eq $armazenamento -or -not [IO.Directory]::Exists($RaizTeste)) {
        throw 'O teste exige duas subpastas distintas dentro de uma área descartável estrato-teste-<id>.'
    }
    foreach ($verificar in @($areaTeste.FullName,$RaizTeste,$armazenamento)) {
        if ([IO.Directory]::Exists($verificar) -and ((Get-Item -LiteralPath $verificar -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Uma raiz de teste nao pode redirecionar para outro diretorio.'
        }
    }
} elseif ($RaizTeste -or $SessoesTeste) {
    throw 'Os caminhos de teste exigem -ModoTeste.'
}

$baseCompilacao = if ($ModoTeste) { $areaTeste.FullName } else { $pastaAplicativo }
$pastaCompilacao = Join-Path $baseCompilacao ('.datfrag-compilacao-' + [Guid]::NewGuid().ToString('N'))
$antigoTemp = $env:TEMP
$antigoTmp = $env:TMP
[IO.Directory]::CreateDirectory($pastaCompilacao) | Out-Null
try {
    $env:TEMP = $pastaCompilacao
    $env:TMP = $pastaCompilacao
    $fonte = (@('EstratoMonitor.cs','DiscoHistorico.cs','PicosDisco.cs','BandejaDisco.cs') | ForEach-Object {
        [IO.File]::ReadAllText((Join-Path $pastaAplicativo $_), [Text.Encoding]::UTF8)
    }) -join [Environment]::NewLine
    Add-Type -TypeDefinition $fonte -Language CSharp -ReferencedAssemblies @(
        'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll','System.Web.Extensions.dll'
    ) -ErrorAction Stop
} finally {
    $env:TEMP = $antigoTemp
    $env:TMP = $antigoTmp
    $resolvida = [IO.Path]::GetFullPath($pastaCompilacao)
    if ([IO.Path]::GetDirectoryName($resolvida) -eq $baseCompilacao -and
        [IO.Path]::GetFileName($resolvida) -match '^\.datfrag-compilacao-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolvida -Recurse -Force
    }
}
[Estrato.Hospedeiro]::Rodar($pastaAplicativo, $armazenamento, $RaizTeste, $Porta, [bool]$ModoTeste, [bool]$AbrirPainel)
