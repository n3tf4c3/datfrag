#requires -Version 5.1
# Conversão do trace: limite proporcional, encerramento do conversor no tempo esgotado
# e limpeza da área temporária que espera arquivos presos sem esconder o erro da sessão.
$ErrorActionPreference = 'Stop'
$produto = Split-Path -Parent $PSScriptRoot
$baseTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$nomeDaArea = 'datfrag-teste-conversao-' + [guid]::NewGuid().ToString('N')
$area = [IO.Directory]::CreateDirectory((Join-Path $baseTemp $nomeDaArea)).FullName
$tempAnterior = $env:TEMP
$tmpAnterior = $env:TMP
$auxiliares = [Collections.Generic.List[Diagnostics.Process]]::new()
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
try {
    $env:TEMP = $env:TMP = $area
    . (Join-Path $produto 'Sessao.ps1')
    function Conferir([bool]$condicao,[string]$mensagem) { if (!$condicao) { throw $mensagem } }
    function Comando([string]$texto) {
        '-NoProfile -NonInteractive -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($texto))
    }
    function NovaSessao {
        [IO.Directory]::CreateDirectory((Join-Path $area ('estrato-sessao-' + [guid]::NewGuid().ToString('N')))).FullName
    }
    function EsperarArquivo([string]$caminho) {
        $ate = [DateTime]::UtcNow.AddSeconds(60)
        while (![IO.File]::Exists($caminho)) {
            if ([DateTime]::UtcNow -ge $ate) { throw 'O processo auxiliar não iniciou.' }
            Start-Sleep -Milliseconds 100
        }
    }

    # 1. O limite da conversão cresce com o trace, com teto.
    Conferir ((Get-EstratoConversionTimeout 0) -eq 240) 'Trace vazio sem a base de 240 s.'
    Conferir ((Get-EstratoConversionTimeout 1) -eq 241) 'Um byte não arredondou para 1 MiB.'
    Conferir ((Get-EstratoConversionTimeout 3GB) -eq 3312) 'Trace de 3 GiB fora da proporção.'
    Conferir ((Get-EstratoConversionTimeout 100GB) -eq 7200) 'O teto de 2 horas não foi aplicado.'

    # 2. No tempo esgotado, o processo iniciado é encerrado e solta o trace (falha da VM em 30/11/2026).
    $sessao = NovaSessao
    $trace = Join-Path $sessao 'eventos-1.pml'
    [IO.File]::WriteAllText($trace,'trace sintético')
    $marca = Join-Path $area ('conversor-' + [guid]::NewGuid().ToString('N'))
    $preso = "`$f=[IO.File]::Open('$trace','Open','Read','None');[IO.File]::WriteAllText('$marca',`$PID);Start-Sleep -Seconds 300"
    $erro = $null
    try { Invoke-EstratoProcmon $powershell (Comando $preso) 15 } catch { $erro = $_.Exception.Message }
    Conferir ([IO.File]::Exists($marca)) 'O processo auxiliar não chegou a prender o trace no prazo.'
    $vivo = Get-Process -Id ([int][IO.File]::ReadAllText($marca)) -ErrorAction SilentlyContinue
    if ($vivo) { $auxiliares.Add($vivo) }
    Conferir ($erro -eq 'O Process Monitor excedeu o tempo de espera (15 s) e foi encerrado.') ('Mensagem inesperada: ' + $erro)
    Conferir (!$vivo) 'O conversor continuou em execução depois do tempo esgotado.'
    Remove-EstratoPrivateTemp $sessao -EsperaSegundos 0
    Conferir (![IO.Directory]::Exists($sessao)) 'O trace continuou na área temporária.'

    # 3. A limpeza espera um arquivo solto logo depois.
    $sessao = NovaSessao
    $trace = Join-Path $sessao 'eventos.pml'
    [IO.File]::WriteAllText($trace,'trace sintético')
    $marca = Join-Path $area ('antivirus-' + [guid]::NewGuid().ToString('N'))
    $solta = "`$f=[IO.File]::Open('$trace','Open','Read','None');[IO.File]::WriteAllText('$marca',`$PID);Start-Sleep -Seconds 2;`$f.Dispose()"
    $auxiliares.Add((Start-Process -FilePath $powershell -ArgumentList (Comando $solta) -WindowStyle Hidden -PassThru))
    EsperarArquivo $marca
    Remove-EstratoPrivateTemp $sessao -EsperaSegundos 30
    Conferir (![IO.Directory]::Exists($sessao)) 'A limpeza não esperou o arquivo ser solto.'

    # 4. Um arquivo preso além do prazo ainda faz a limpeza falhar.
    $sessao = NovaSessao
    $aberto = [IO.File]::Open((Join-Path $sessao 'eventos.xml'),'CreateNew','ReadWrite','None')
    try {
        $falhou = $false
        try { Remove-EstratoPrivateTemp $sessao -EsperaSegundos 1 } catch [IO.IOException] { $falhou = $true }
        Conferir $falhou 'A limpeza ignorou um arquivo preso.'
    } finally { $aberto.Dispose() }
    Remove-EstratoPrivateTemp $sessao -EsperaSegundos 0

    # 5. Uma limpeza que falha não substitui o erro da sessão.
    function Assert-EstratoAdministrator {}
    function Initialize-EstratoLeitorXml {}
    function Get-EstratoProcmon([string]$Caminho) { return $Caminho }
    function Get-EstratoBackupDirectory([string]$Requested) { return $area }
    function New-EstratoPrivateTemp { NovaSessao }
    $script:limpezaTentada = $null
    function Remove-EstratoPrivateTemp([string]$Directory) {
        $script:limpezaTentada = $Directory
        throw [IO.IOException]::new('O arquivo eventos-1.pml está em uso por outro processo.')
    }
    $setup = Join-Path $area 'instalador-teste.exe'
    [IO.File]::WriteAllBytes($setup,[byte[]](0x4D,0x5A))
    $erro = $null
    $avisos = $null
    try {
        $null = New-EstratoInstallation -Installer $setup -Procmon (Join-Path $area 'Procmon64.exe') -FileRoots @($area) `
            -OnStage { param($texto) if ($texto -like 'Iniciando o Process Monitor*') { throw 'Falha original da sessão.' } } `
            -WarningVariable avisos -WarningAction SilentlyContinue
    } catch { $erro = $_.Exception.Message }
    Conferir ($erro -eq 'Falha original da sessão.') ('A limpeza escondeu o erro da sessão: ' + $erro)
    Conferir ([string]$script:limpezaTentada -like '*\estrato-sessao-*') 'A área temporária da sessão não foi limpa.'
    $textos = @(foreach ($aviso in $avisos) { $aviso.Message })
    Conferir (@($textos | Where-Object { $_.Contains($script:limpezaTentada) -and $_.Contains('em uso') }).Count -eq 1) 'A falha na limpeza não virou aviso.'
    'PASS: limite proporcional, conversor encerrado no tempo esgotado, limpeza com espera e erro da sessão preservado.'
} finally {
    foreach ($processo in $auxiliares) {
        if (!$processo.HasExited) { $processo.Kill(); $null = $processo.WaitForExit(10000) }
        $processo.Dispose()
    }
    $env:TEMP = $tempAnterior
    $env:TMP = $tmpAnterior
    $real = [IO.Path]::GetFullPath($area)
    if ([IO.Path]::GetDirectoryName($real) -ne $baseTemp -or [IO.Path]::GetFileName($real) -ne $nomeDaArea) { throw 'Área de teste fora da raiz esperada.' }
    # O teste só cria arquivos e diretórios comuns nesta área.
    Remove-Item -LiteralPath $real -Recurse -Force
}
