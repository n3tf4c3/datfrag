#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$baseQa = Join-Path $PSScriptRoot '.temporarios'
$criouBase = -not [IO.Directory]::Exists($baseQa)
$area = [IO.Path]::GetFullPath((Join-Path $baseQa ('estrato-teste-' + [Guid]::NewGuid().ToString('N'))))
$volume = Join-Path $area 'volume'
$deposito = Join-Path $area 'estado'
$antigoTemp, $antigoTmp = $env:TEMP, $env:TMP
$servico = $null
$atalho = Join-Path $volume 'substituida'
function Pasta([string]$caminho) { [void][IO.Directory]::CreateDirectory($caminho) }
function Tamanho([string]$nome, [long]$bytes) {
    $file = Join-Path $volume $nome
    Pasta ([IO.Path]::GetDirectoryName($file))
    $f = [IO.File]::Open($file,'OpenOrCreate','Write','Read')
    try { $f.SetLength($bytes) } finally { $f.Dispose() }
}
function EsperarData([string]$data) {
    $prazo = [Diagnostics.Stopwatch]::StartNew()
    do {
        $estado = $servico.Estado()
        if ($estado.volumes[0].erro) { throw $estado.volumes[0].erro }
        if ($data -in $estado.volumes[0].datas) { return }
        Start-Sleep -Milliseconds 30
    } while ($prazo.Elapsed.TotalSeconds -lt 40)
    throw "Ausente a fotografia de $data."
}
function Conferir($ok, [string]$msg) {
    if (-not $ok) { throw $msg }
    Write-Output ("OK  " + $msg)
}
function ErroEsperado([int]$codigo, [scriptblock]$operacao) {
    try { & $operacao | Out-Null }
    catch { if ($_.Exception.GetBaseException().Codigo -eq $codigo) { return }; throw }
    throw "Deveria ter retornado $codigo."
}
try {
    Pasta $area
    $env:TEMP = $area
    $env:TMP = $area
    # Compile the same sources loaded by the tray. The delegate runs inside
    # the C# worker without requiring a PowerShell runspace.
    $codigo = (@('EstratoMonitor.cs','DiscoHistorico.cs','PicosDisco.cs','BandejaDisco.cs') | ForEach-Object {
        [IO.File]::ReadAllText((Join-Path $repo $_))
    }) -join [Environment]::NewLine
    $codigo += @'
namespace Estrato.TesteDisco {
    public static class Relogio {
        public static volatile int Dia;
        public static System.Func<System.DateTimeOffset> Mutavel() {
            return () => new System.DateTimeOffset(2037,2,Dia,12,0,0,System.TimeSpan.FromHours(-4));
        }
        public static System.Func<System.DateTimeOffset> Data(int dia) {
            return () => new System.DateTimeOffset(2037,2,dia,12,0,0,System.TimeSpan.FromHours(-4));
        }
        public static void Adiar(string deposito,System.DateTime ate) {
            using(var db=new BancoDisco(System.IO.Path.Combine(deposito,"volumes.sqlite3")))
            using(var q=db.Sql("UPDATE adiamentos SET ate=?"))
                q.Executar(ate.ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture));
        }
        public static long Intervalos(string deposito,string id) {
            using(var db=new BancoDisco(System.IO.Path.Combine(deposito,"teste.sqlite3")))
            using(var q=db.Sql("SELECT COUNT(*) FROM medidas WHERE pasta=?",System.Int64.Parse(id))) {
                q.Proximo();
                return q.Numero(0);
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $codigo -Language CSharp -ReferencedAssemblies @(
        'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll','System.Web.Extensions.dll'
    )
    $inventario = [Estrato.DiscoHistorico]::new((Join-Path $area 'somente-inventario'),$null)
    try {
        $discos = $inventario.Estado()
        $sistema = @($discos.volumes | Where-Object raiz -eq ([IO.Path]::GetPathRoot([Environment]::SystemDirectory)))
        Conferir ($sistema.Count -eq 1 -and $sistema[0].id -match '^vol-[0-9a-f]{32}$' -and $sistema[0].capacidade -gt 0 -and
            !$sistema[0].monitorado -and !$sistema[0].datas.Count -and $null -eq $discos.captura) 'Inventário identifica o GUID e a capacidade do volume físico sem iniciar varredura'
    } finally { $inventario.Dispose() }
    Pasta $volume
    Tamanho 'projeto\target\deps\bin' 1024
    Tamanho 'projeto\target\log' 128
    Tamanho 'projeto\src\main.rs' 96
    Tamanho 'substituida\filha\original' 70
    Tamanho 'removida\antes' 17
    Tamanho 'target-extra\grande' 16384
    Tamanho 'arquivo-solto' 30
    Pasta (Join-Path $volume 'vazia')
    $d1 = '2037-02-20'
    $d3 = '2037-02-22'
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Data(20))
    Conferir (($servico.Estado().volumes[0].datas.Count -eq 0) -and !$servico.Estado().volumes[0].monitorado) 'Volume disponível sem fotografia até a escolha explícita'
    $servico.Monitorar('teste',$true)
    EsperarData $d1
    $foto = $servico.Comparar('teste',$d1,$d1,'raiz',0,100,'tamanho')
    Conferir ($foto.fimBytes -eq 17749 -and !$foto.parcialDepois) 'Primeira fotografia mede bytes lógicos reais, incluindo arquivo solto'
    $busca = $servico.Buscar('teste',$d1,'target',1)
    $idTarget = $busca.itens[0].id
    Conferir ($busca.itens[0].nome -eq 'target' -and $busca.mais) 'Pesquisa prioriza nome exato aninhado mesmo quando outra pasta é maior'
    Conferir ($servico.Localizar('teste',$idTarget) -eq (Join-Path $volume 'projeto\target')) 'ID estável resolve para a pasta existente no volume escolhido'
    $idParcial = $servico.Buscar('teste',$d1,'substituida',1).itens[0].id
    $idSrc = $servico.Buscar('teste',$d1,'src',1).itens[0].id
    Conferir ((Get-Acl -LiteralPath $deposito).AreAccessRulesProtected) 'Depósito local recebe ACL privada'
    Tamanho 'projeto\target\deps\bin' 8192
    Tamanho 'projeto\target\novos\obj' 2048
    $servico.Capturar('teste')
    $servico.Dispose()
    $servico = $null
    $fora = Join-Path $area 'fora'
    Pasta $fora
    [IO.File]::WriteAllBytes((Join-Path $fora 'nao-deve-ser-somado'),(New-Object byte[] 8192))
    [IO.Directory]::Move($atalho,(Join-Path $area 'antiga'))
    [void](New-Item -ItemType Junction -Path $atalho -Target $fora)
    [IO.Directory]::Move((Join-Path $volume 'removida'),(Join-Path $area 'apenas-teste'))
    # No fake sample for the missed day. Restart picks up the persisted selection.
    [Estrato.TesteDisco.Relogio]::Dia = 22
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Mutavel())
    EsperarData $d3
    $estado = $servico.Estado().volumes[0]
    Conferir (($estado.datas -join ',') -eq "$d1,$d3" -and $estado.monitorado) 'Reinício captura o dia presente e mantém o dia perdido sem medição'
    $comp = $servico.Comparar('teste',$d1,$d3,$idTarget,0,100,'variacao')
    Conferir ($comp.inicioBytes -eq 1152 -and $comp.fimBytes -eq 10368 -and $comp.pesoTotalVariacao -eq 9216) 'Crescimento de target e pesos por filho coincidem com os arquivos'
    Conferir ($comp.itens[0].nome -eq 'deps' -and $comp.itens[0].delta -eq 7168 -and $comp.itens[1].delta -eq 2048) 'Mapa ordena a variação e conta pasta recém-criada a partir de zero'
    $page = $servico.Comparar('teste',$d1,$d3,$idTarget,1,1,'variacao')
    Conferir ($page.total -eq 3 -and $page.itens.Count -eq 1 -and $page.itens[0].nome -eq 'novos' -and $page.pesoTotalTamanho -eq 10368) 'Paginação preserva denominador de toda a pasta'
    $diario = $servico.Serie('teste',$idTarget)
    Conferir (($diario.pontos.data -join ',') -eq "$d1,$d3" -and ($diario.pontos.bytes -join ',') -eq '1152,10368') 'Série retorna apenas as leituras de cada dia'
    $raiz = $servico.Comparar('teste',$d1,$d3,'raiz',0,100,'variacao')
    $removida = @($raiz.itens | Where-Object nome -eq 'removida')[0]
    Conferir ($removida.depois -eq 0 -and $removida.delta -eq -17 -and $raiz.parcialDepois) 'Remoção confirmada tem delta negativo mesmo com outra pasta parcial no volume'
    $p = $servico.Comparar('teste',$d1,$d3,$idParcial,0,100,'tamanho')
    Conferir ($p.parcialDepois -and $p.fimBytes -eq 0 -and $null -eq $p.itens[0].depois -and $null -eq $p.itens[0].delta) 'Junção fica sem travessia e descendente inacessível tem tamanho indeterminado'
    ErroEsperado 409 { $servico.Localizar('teste',$idParcial) }
    ErroEsperado 400 { $servico.Localizar('teste','..\fora') }
    ErroEsperado 404 { $servico.Comparar('teste',$d1,'2037-02-21','raiz',0,100,'tamanho') }
    Tamanho 'projeto\target\log' 256
    Tamanho 'removida\novo' 51
    [Estrato.TesteDisco.Relogio]::Dia = 23
    EsperarData '2037-02-23'
    $tres = $servico.Serie('teste',$idTarget)
    Conferir (($tres.pontos.bytes -join ',') -eq '1152,10368,10496') 'Fotografia diária seguinte aparece com o processo aberto sem comando de captura'
    $voltou = $servico.Buscar('teste','2037-02-23','removida',1).itens[0]
    Conferir ($voltou.id -eq $removida.id -and (($servico.Serie('teste',$voltou.id).pontos.bytes -join ',') -eq '17,0,51')) 'Pasta recriada no mesmo caminho conserva o ID e o dia em que esteve ausente'
    Conferir ([Estrato.TesteDisco.Relogio]::Intervalos($deposito,$idSrc) -eq 1 -and [Estrato.TesteDisco.Relogio]::Intervalos($deposito,$idTarget) -eq 3) 'SQLite conserva uma única medida para pasta estável ao longo das três fotografias'
    $servico.Interromper('teste')
    [Estrato.TesteDisco.Relogio]::Dia = 24
    Start-Sleep -Seconds 2
    Conferir ('2037-02-24' -notin $servico.Estado().volumes[0].datas) 'Interromper adia a fotografia diária para o dia seguinte'
    $servico.Dispose()
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Mutavel())
    Start-Sleep -Seconds 2
    Conferir ('2037-02-24' -notin $servico.Estado().volumes[0].datas -and $servico.Estado().volumes[0].monitorado) 'Reiniciar a bandeja no mesmo dia mantém o adiamento e a coleta diária'
    $servico.Capturar('teste')
    EsperarData '2037-02-24'
    Conferir ($servico.Estado().volumes[0].monitorado) 'Fotografar agora retoma depois de interromper sem desligar a coleta diária'
    ErroEsperado 400 { $servico.Interromper('..\fora') }
    $servico.Dispose()
    [Estrato.TesteDisco.Relogio]::Dia = 25
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Mutavel())
    EsperarData '2037-02-25'
    Conferir $true 'Fotografar agora também desfaz o adiamento guardado'
    $servico.Interromper('teste')
    $servico.Dispose()
    [Estrato.TesteDisco.Relogio]::Adiar($deposito,[DateTime]::Today.AddDays(2))
    [Estrato.TesteDisco.Relogio]::Dia = 26
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Mutavel())
    EsperarData '2037-02-26'
    Conferir $true 'Adiamento além de amanhã, deixado por um relógio atrasado, não segura a coleta'
    $servico.Monitorar('teste',$false)
    $servico.Dispose()
    $servico = $null
    [IO.Directory]::Delete($atalho,$false)
    [IO.Directory]::Move($volume,(Join-Path $area 'desconectado'))
    $servico = [Estrato.DiscoHistorico]::new($deposito,$volume,[Estrato.TesteDisco.Relogio]::Data(23))
    $offline = $servico.Estado().volumes[0]
    Conferir (!$offline.disponivel -and !$offline.monitorado -and $servico.Serie('teste',$idTarget).pontos.Count -eq 6) 'Volume desconectado conserva histórico e seleção desativada ao reiniciar'
    ErroEsperado 409 { $servico.Localizar('teste',$idTarget) }
} finally {
    if ($null -ne $servico) { $servico.Dispose() }
    $env:TEMP = $antigoTemp
    $env:TMP = $antigoTmp
    if ([IO.Path]::GetDirectoryName($area) -eq [IO.Path]::GetFullPath($baseQa) -and
        [IO.Path]::GetFileName($area) -match '^estrato-teste-[a-f0-9]{32}$' -and [IO.Directory]::Exists($area)) {
        if ([IO.Directory]::Exists($atalho) -and ([IO.File]::GetAttributes($atalho) -band [IO.FileAttributes]::ReparsePoint)) {
            [IO.Directory]::Delete($atalho,$false)
        }
        Remove-Item -LiteralPath $area -Recurse -Force
    }
    if ($criouBase -and [IO.Directory]::Exists($baseQa) -and ![IO.Directory]::GetFileSystemEntries($baseQa).Count) {
        [IO.Directory]::Delete($baseQa,$false)
    }
}
