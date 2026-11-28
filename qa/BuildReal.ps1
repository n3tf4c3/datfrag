#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$scratch = Join-Path $PSScriptRoot '.temporarios'
$lab = Join-Path $scratch ('estrato-teste-' + [guid]::NewGuid().ToString('N'))
$volume = Join-Path $lab 'volume'
$projetoRust = Join-Path $volume 'projeto'
$target = Join-Path $projetoRust 'target'
$sessoes = Join-Path $lab 'sessoes'
$temporarios = Join-Path $lab 'tmp'
$sinal = Join-Path $lab 'encerrar.teste'
$tokenFile = Join-Path $lab 'chave.teste'
$ps = Join-Path $PSHOME 'powershell.exe'
$processo = $null
$seed = $null
$envAnterior = @{}
foreach ($nome in 'TEMP','TMP','CARGO_HOME','RUSTC','CARGO_TARGET_DIR') {
    $envAnterior[$nome] = [Environment]::GetEnvironmentVariable($nome,'Process')
}
function Esperar([scriptblock]$leitura, [string]$contexto) {
    $prazo = [Diagnostics.Stopwatch]::StartNew()
    do {
        $valor = & $leitura
        if ($valor) { return $valor }
        if ($processo -and $processo.HasExited) { throw (Get-Content $errLog -Raw) }
        Start-Sleep -Milliseconds 150
    } while ($prazo.Elapsed.TotalSeconds -lt 50)
    throw "Tempo excedido em $contexto"
}
function IniciarServidor {
    if (Test-Path -LiteralPath $sinal) { [IO.File]::Delete($sinal) }
    if (Test-Path -LiteralPath $tokenFile) { [IO.File]::Delete($tokenFile) }
    $argsServidor = '-NoProfile -STA -ExecutionPolicy Bypass -File "' + (Join-Path $repo 'estrato.ps1') +
        '" -ModoTeste -RaizTeste "' + $volume + '" -SessoesTeste "' + $sessoes + '" -Porta 0'
    $script:processo = Start-Process $ps -ArgumentList $argsServidor -WindowStyle Hidden -PassThru -WorkingDirectory $repo -RedirectStandardOutput $log -RedirectStandardError $errLog
    $null = Esperar { Test-Path -LiteralPath $tokenFile } 'abrir o servidor local'
    $script:endereco = [IO.File]::ReadAllText((Join-Path $lab 'endereco.teste')).TrimEnd('/')
    if (-not $endereco) { throw 'O servidor não informou a porta.' }
    $script:headers = @{'X-Estrato-Token'=[IO.File]::ReadAllText($tokenFile)}
}
function FecharServidor {
    if ($processo -and -not $processo.HasExited) {
        [IO.File]::WriteAllText($sinal,'')
        if (-not $processo.WaitForExit(20000)) { throw 'O servidor de QA não encerrou.' }
    }
    $script:processo = $null
}
function Api([string]$rota, $corpo) {
    if ($null -eq $corpo) { return Invoke-RestMethod -Uri ($endereco+$rota) -Headers $headers -TimeoutSec 15 }
    Invoke-RestMethod -Uri ($endereco+$rota) -Headers $headers -Method Post -ContentType 'application/json' -Body ($corpo | ConvertTo-Json -Compress) -TimeoutSec 15
}
function Tamanho([string]$arquivo,[long]$bytes) {
    $f = [IO.File]::Open($arquivo,'OpenOrCreate','Write','Read')
    try { $f.SetLength($bytes) } finally { $f.Dispose() }
}
try {
    [void][IO.Directory]::CreateDirectory($temporarios)
    [void][IO.Directory]::CreateDirectory($target)
    [void][IO.Directory]::CreateDirectory((Join-Path $projetoRust 'src'))
    $env:TEMP = $temporarios; $env:TMP = $temporarios
    $env:CARGO_HOME = Join-Path $lab 'cargo'; $env:CARGO_TARGET_DIR = $target
    $toolchain = (Get-Command rustup -ErrorAction Stop).Source
    # Resolve the installed binaries once. Run Cargo directly and entirely offline.
    $cargo = (& $toolchain which cargo --toolchain stable).Trim()
    $env:RUSTC = (& $toolchain which rustc --toolchain stable).Trim()
    $utf8 = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText((Join-Path $projetoRust 'Cargo.toml'), "[package]`nname = 'datfrag_qa'`nversion = '0.1.0'`nedition = '2021'`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $projetoRust 'src\lib.rs'), 'pub static PAYLOAD: &[u8] = include_bytes!("../entrada.bin");', $utf8)
    Tamanho (Join-Path $projetoRust 'entrada.bin') 8MB
    Tamanho (Join-Path $target 'anterior.bin') 2MB
    $fonte = (@('EstratoMonitor.cs','DiscoHistorico.cs','PicosDisco.cs','BandejaDisco.cs') | ForEach-Object {
        [IO.File]::ReadAllText((Join-Path $repo $_))
    }) -join [Environment]::NewLine
    $fonte += @'
namespace Estrato.QaBuild {
    public static class Relogio {
        public static System.Func<System.DateTimeOffset> Ontem() {
            var dia=System.DateTimeOffset.Now.AddDays(-1);
            return () => dia;
        }
    }
}
'@
    Add-Type -TypeDefinition $fonte -Language CSharp -ReferencedAssemblies @('System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll','System.Web.Extensions.dll')
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $store = Join-Path $lab ('dados-locais\'+$sid+'\fotografias')
    $hoje = [datetime]::Now.ToString('yyyy-MM-dd')
    $ontem = [datetime]::Now.AddDays(-1).ToString('yyyy-MM-dd')
    $seed = [Estrato.DiscoHistorico]::new($store,$volume,[Estrato.QaBuild.Relogio]::Ontem())
    $seed.Capturar('teste')
    $null = Esperar { $estado=$seed.Estado().volumes[0]; if ($estado.erro) { throw $estado.erro }; $ontem -in $estado.datas } 'primeira fotografia'
    $seed.Dispose(); $seed=$null
    $log = Join-Path $lab 'app.log'
    $errLog = Join-Path $lab 'app.err'
    IniciarServidor
    $itens = (Api "/api/discos/buscar?volume=teste&data=$ontem&nome=target").itens
    if ($itens.Count -ne 1 -or $itens[0].nome -ne 'target') { throw 'Busca de target falhou.' }
    $id = $itens[0].id
    $estadoPicos = "/api/picos/estado?volume=teste&pasta=$id"
    $null = Api '/api/picos/monitorar' @{volume='teste';pasta=$id;ativo=$true}
    $null = Esperar { $p=Api $estadoPicos; $p.pronto -and $p.atualBytes -eq 2MB } 'medição inicial'
    Push-Location -LiteralPath $projetoRust
    try {
        & $cargo build --offline
        if ($LASTEXITCODE) { throw 'O build Rust falhou.' }
        $null = Esperar { (Api $estadoPicos).atualBytes -gt 10MB } 'pico depois do build'
        # Cargo clean receives only the unique target created by this fixture.
        if ([IO.Path]::GetFullPath($env:CARGO_TARGET_DIR) -ne (Join-Path $lab 'volume\projeto\target')) { throw 'Target de QA inesperado.' }
        & $cargo clean --offline
        if ($LASTEXITCODE) { throw 'A limpeza do build de teste falhou.' }
        [void][IO.Directory]::CreateDirectory($target)
        Tamanho (Join-Path $target 'atual.bin') 5MB
    } finally { Pop-Location }
    $null = Esperar { (Api $estadoPicos).atualBytes -eq 5MB } 'queda depois de cargo clean'
    $null = Api '/api/discos/monitorar' @{volume='teste';ativo=$true}
    $null = Esperar { $v=(Api '/api/discos').volumes[0]; if ($v.erro){throw $v.erro}; $hoje -in $v.datas } 'segunda fotografia diária'
    FecharServidor
    IniciarServidor
    $v = (Api '/api/discos').volumes[0]
    $mapa = Api "/api/discos/comparar?volume=teste&antes=$ontem&depois=$hoje&pasta=$id"
    $serie = Api "/api/discos/serie?volume=teste&pasta=$id"
    $pico = Api "/api/picos/dia?volume=teste&pasta=$id&data=$hoje"
    if (-not $v.monitorado -or $v.datas.Count -ne 2 -or $mapa.inicioBytes -ne 2MB -or $mapa.fimBytes -ne 5MB -or
        $mapa.parcialAntes -or $mapa.parcialDepois -or $serie.pontos.Count -ne 2 -or $pico.picoBytes -le 10MB -or -not $pico.horaPico) {
        throw 'O histórico ou o pico recuperado após reabrir diverge do build.'
    }
    Write-Output ("OK  cargo build e clean, comparação e reinício. Antes={0} Depois={1} Delta={2} Pico={3} Hora={4}" -f
        $mapa.inicioBytes,$mapa.fimBytes,($mapa.fimBytes-$mapa.inicioBytes),$pico.picoBytes,$pico.horaPico)
} finally {
    if ($seed) { $seed.Dispose() }
    FecharServidor
    foreach ($nome in $envAnterior.Keys) { [Environment]::SetEnvironmentVariable($nome,$envAnterior[$nome],'Process') }
    $verificado = [IO.Path]::GetFullPath($lab)
    if ([IO.Path]::GetDirectoryName($verificado) -eq $scratch -and [IO.Path]::GetFileName($verificado) -match '^estrato-teste-[a-f0-9]{32}$' -and [IO.Directory]::Exists($verificado)) {
        Remove-Item -LiteralPath $verificado -Recurse -Force
    }
    if ([IO.Directory]::Exists($scratch) -and -not [IO.Directory]::GetFileSystemEntries($scratch).Count) { [IO.Directory]::Delete($scratch) }
}
