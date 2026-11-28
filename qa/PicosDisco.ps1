#requires -Version 5.1
param([switch]$BuildRust)
$ErrorActionPreference = 'Stop'
$raizQa = Join-Path $PSScriptRoot '.temporarios'
$criouRaiz = -not [IO.Directory]::Exists($raizQa)
$nome = 'picos-' + [Guid]::NewGuid().ToString('N')
$laboratorio = [IO.Path]::GetFullPath((Join-Path $raizQa $nome))
$antesTemp = $env:TEMP
$antesTmp = $env:TMP
$servico = $null
$volume = 'volume-de-teste'
$pastaId = 'pasta-target-de-teste'
$hoje = '2037-02-20'
$amanha = '2037-02-21'

function Conferir($ok, [string]$descricao) {
    if (-not $ok) { throw $descricao }
    Write-Output ("OK  " + $descricao)
}
function Tamanho([string]$arquivo, [long]$tamanho) {
    $fluxo = [IO.File]::Open($arquivo, 'OpenOrCreate', 'ReadWrite', 'ReadWrite,Delete')
    try { $fluxo.SetLength($tamanho); $fluxo.Flush($true) } finally { $fluxo.Dispose() }
}
function Esperar([scriptblock]$condicao, [string]$descricao) {
    $prazo = [Diagnostics.Stopwatch]::StartNew()
    do {
        $estado = $servico.Estado($volume, $pastaId)
        if ((& $condicao $estado)) { Write-Output ("OK  " + $descricao); return }
        Start-Sleep -Milliseconds 75
    } while ($prazo.Elapsed.TotalSeconds -lt 35)
    throw ("Prazo excedido em " + $descricao + ". Estado: " + ($estado | ConvertTo-Json -Compress))
}

# Keep compiler scratch and every generated artifact inside this unique project-owned fixture.
[IO.Directory]::CreateDirectory($laboratorio) | Out-Null
try {
    $env:TEMP = $laboratorio
    $env:TMP = $laboratorio
    $codigo = [IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'PicosDisco.cs'))
    $codigo += @'
namespace Estrato.TestePicos {
    using System;
    using System.Threading;
    public static class Relogio {
        static long deslocamento;
        static DateTimeOffset Agora() {
            return DateTimeOffset.UtcNow.AddTicks(Interlocked.Read(ref deslocamento)).ToOffset(TimeSpan.FromHours(-4));
        }
        public static void Hora(DateTimeOffset valor) {
            Interlocked.Exchange(ref deslocamento, (valor-DateTimeOffset.UtcNow).Ticks);
        }
        public static Estrato.PicosDisco Abrir(string local) {
            return new Estrato.PicosDisco(local,Agora);
        }
    }
}
'@
    if (-not ('Estrato.TestePicos.Relogio' -as [type])) {
        Add-Type -TypeDefinition $codigo -ReferencedAssemblies 'System.dll','System.Core.dll','System.Web.Extensions.dll'
    }
    [Estrato.TestePicos.Relogio]::Hora([DateTimeOffset]::Parse('2037-02-20T23:45:00-04:00'))
    $dados = Join-Path $laboratorio 'historico'
    $alvo = Join-Path $laboratorio 'target'
    $debug = Join-Path $alvo 'debug'
    [IO.Directory]::CreateDirectory($debug) | Out-Null
    $base = Join-Path $debug 'base.rlib'
    Tamanho $base 4096
    $servico = [Estrato.TestePicos.Relogio]::Abrir($dados)
    $servico.Ativar($volume,$pastaId,$alvo) | Out-Null
    Esperar { param($e) $e.pronto -and $e.atualBytes -eq 4096 } 'baseline mede o target que já existia'
    $comMaiusculas = Join-Path $debug 'BASE.rlib'
    [IO.File]::Move($base, $comMaiusculas)
    Tamanho $comMaiusculas 4100
    Esperar { param($e) $e.atualBytes -eq 4100 } 'renomeação que altera apenas as maiúsculas mantém uma entrada'
    [IO.File]::Move($comMaiusculas, $base)
    Tamanho $base 4096
    Esperar { param($e) $e.atualBytes -eq 4096 } 'nome original volta a receber alterações'
    $obj = Join-Path $debug 'intermediario.o'
    Tamanho $obj (8MB)
    Esperar { param($e) $e.atualBytes -eq (8MB + 4096) } 'criação de artefato aumenta o total'
    Tamanho $obj (12MB)
    $pico = 12MB + 4096
    Esperar { param($e) $e.picoBytes -eq $pico -and $e.atualBytes -eq $pico } 'expansão do mesmo arquivo registra o pico'
    Tamanho $obj 1024
    Esperar { param($e) $e.atualBytes -eq 5120 } 'truncamento atualiza o total'
    [IO.File]::Move($obj, (Join-Path $debug 'renomeado.o'))
    $release = Join-Path $alvo 'release'
    [IO.Directory]::Move($debug,$release)
    Tamanho (Join-Path $release 'renomeado.o') 9216
    Esperar { param($e) $e.atualBytes -eq 13312 } 'renomeação de arquivo e pasta preserva seu tamanho e recebe escritas no novo nome'
    [IO.File]::Delete((Join-Path $release 'renomeado.o'))
    Esperar { param($e) $e.atualBytes -eq 4096 } 'limpeza do build volta ao tamanho anterior'
    $d = $servico.Dia($volume,$pastaId,$hoje)
    Conferir ($d.ultimoBytes -eq 4096 -and $d.picoBytes -eq $pico -and ($d.pontos.bytes -contains $pico)) 'pico transitório e tamanho pós-build permanecem no mesmo minuto'
    Conferir ($d.horaPico.EndsWith('-04:00') -and $d.dias -contains $hoje) 'data e hora incluem o fuso local'

    $rajada = Join-Path $release 'incremental'
    [IO.Directory]::CreateDirectory($rajada) | Out-Null
    $buffer = New-Object byte[] 37
    for ($i=0; $i -lt 1100; $i++) { [IO.File]::WriteAllBytes((Join-Path $rajada ("unidade-{0}.o" -f $i)), $buffer) }
    Esperar { param($e) $e.atualBytes -eq (4096 + 1100*37) } 'rajada de 1.100 arquivos converge para o total exato'
    # Rename inside the fixture instead of recursive deletion. The old tree stays there for cleanup.
    [IO.Directory]::Move($alvo,(Join-Path $laboratorio 'target-antigo'))
    [IO.Directory]::CreateDirectory($alvo) | Out-Null
    Tamanho (Join-Path $alvo 'novo.o') 4567
    Esperar { param($e) $e.atualBytes -eq 4567 } 'cargo clean que substitui a própria pasta target é detectado'
    Tamanho (Join-Path $alvo 'novo.o') 6789
    Esperar { param($e) $e.atualBytes -eq 6789 } 'a nova pasta permanece em observação'
    $servico.Dispose()
    $servico = [Estrato.TestePicos.Relogio]::Abrir($dados)
    Esperar { param($e) $e.pronto -and $e.atualBytes -eq 6789 -and $e.picoBytes -eq $pico } 'reinício recupera assinatura de volume, seleção e pico'
    $d = $servico.Dia($volume,$pastaId,$hoje)
    Conferir ($d.intervalos.Count -ge 2 -and $d.parcial) 'a retomada abre outro intervalo e preserva a lacuna'
    [Estrato.TestePicos.Relogio]::Hora([DateTimeOffset]::Parse('2037-02-21T00:06:00-04:00'))
    Tamanho (Join-Path $alvo 'novo.o') 7890
    Esperar { param($e) $e.picoBytes -eq 7890 -and $e.atualBytes -eq 7890 } 'novo dia local começa com seu próprio pico'
    $d = $servico.Dia($volume,$pastaId,$amanha)
    Conferir ($d.dias.Count -eq 2 -and $d.picoBytes -eq 7890 -and $d.pontos.Count -gt 0) 'dois dias disponíveis após a meia-noite local'
    $servico.Desativar($volume,$pastaId) | Out-Null
    Tamanho (Join-Path $alvo 'novo.o') 98765
    $servico.Dispose()
    $servico = [Estrato.TestePicos.Relogio]::Abrir($dados)
    $d = $servico.Dia($volume,$pastaId,$amanha)
    Conferir (-not $servico.Estado($volume,$pastaId).ativo -and $d.ultimoBytes -eq 7890) 'pausa persiste e deixa de observar escritas'
    Conferir ($servico.Dia($volume,$pastaId,$hoje).picoBytes -eq $pico) 'histórico comprimido dos dias anteriores reabre'
    $vazio = $servico.Dia($volume,$pastaId,'2037-02-23')
    Conferir ($null -eq $vazio.picoBytes -and $vazio.intervalos.Count -eq 0 -and $vazio.pontos.Count -eq 0) 'dia sem coleta retorna vazio'

    if ($BuildRust) {
        $pastaId = 'build-real'
        $crate = Join-Path $laboratorio 'crate'
        $src = Join-Path $crate 'src'
        $targetRust = Join-Path $crate 'target'
        [IO.Directory]::CreateDirectory($targetRust) | Out-Null
        [IO.Directory]::CreateDirectory($src) | Out-Null
        $manifesto = Join-Path $crate 'Cargo.toml'
        [IO.File]::WriteAllText($manifesto, "[package]`nname = 'datfrag_qa'`nversion = '0.1.0'`nedition = '2021'`n")
        [IO.File]::WriteAllText((Join-Path $src 'lib.rs'), 'pub fn soma(v: &[u64]) -> u64 { v.iter().sum() }')
        $servico.Ativar($volume,$pastaId,$targetRust) | Out-Null
        Esperar { param($e) $e.pronto -and $e.atualBytes -eq 0 } 'target real está vazio antes do Cargo'
        $rustup = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.rustup' }
        $bin = Get-ChildItem -LiteralPath (Join-Path $rustup 'toolchains') -Directory |
            Where-Object Name -Like 'stable-*-pc-windows-*' | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName 'bin' }
        if (-not $bin) { throw 'Para -BuildRust é necessário um toolchain estável de Rust já instalado.' }
        $cargo = Join-Path $bin 'cargo.exe'
        $antigoCargo = $env:CARGO_HOME
        $antigoTarget = $env:CARGO_TARGET_DIR
        $antigoRustc = $env:RUSTC
        try {
            $env:RUSTC = Join-Path $bin 'rustc.exe'
            $env:CARGO_HOME = Join-Path $crate '.cargo-home'
            $env:CARGO_TARGET_DIR = $targetRust
            # Isolate discovery of .cargo/config and use only the installed compiler and standard library.
            Push-Location -LiteralPath $crate
            try {
                $metadados = & $cargo metadata --offline --no-deps --format-version 1 --manifest-path $manifesto | ConvertFrom-Json
                if ($LASTEXITCODE -ne 0 -or $metadados.target_directory -ne $targetRust -or $metadados.workspace_root -ne $crate) {
                    throw 'Cargo resolveu um diretório diferente do esperado para a fixture.'
                }
                & $cargo build --offline --manifest-path $manifesto
                if ($LASTEXITCODE -ne 0) { throw 'Falha no build da fixture Cargo.' }
                $tamanhoRust = [long](Get-ChildItem -LiteralPath $targetRust -Recurse -Force -File | Measure-Object -Property Length -Sum).Sum
                Conferir ($tamanhoRust -gt 0) 'rustc criou artefatos no diretório isolado'
                Esperar { param($e) $e.atualBytes -eq $tamanhoRust } ("monitor mediu os " + $tamanhoRust + " bytes do cargo build")
                & $cargo clean --offline --manifest-path $manifesto
                if ($LASTEXITCODE -ne 0) { throw 'Falha na limpeza da fixture Cargo.' }
                Esperar { param($e) $e.pronto -and $e.atualBytes -eq 0 -and $e.picoBytes -ge $tamanhoRust } 'cargo clean devolve o total a zero e preserva o pico'
            } finally { Pop-Location }
        } finally {
            $env:RUSTC = $antigoRustc
            $env:CARGO_HOME = $antigoCargo
            $env:CARGO_TARGET_DIR = $antigoTarget
        }
    }
}
finally {
    if ($servico) { $servico.Dispose() }
    $env:TEMP = $antesTemp
    $env:TMP = $antesTmp
    $prefixo = [IO.Path]::GetFullPath($raizQa).TrimEnd('\') + '\'
    if (-not $laboratorio.Equals(($prefixo + $nome),[StringComparison]::OrdinalIgnoreCase) -or $nome -notmatch '^picos-[0-9a-f]{32}$') {
        throw 'Destino de limpeza inesperado.'
    }
    if ([IO.Directory]::Exists($laboratorio)) { Remove-Item -LiteralPath $laboratorio -Recurse -Force }
    if ($criouRaiz -and [IO.Directory]::Exists($raizQa) -and @(Get-ChildItem -LiteralPath $raizQa -Force).Count -eq 0) {
        [IO.Directory]::Delete($raizQa)
    }
}
