#requires -Version 5.1
# Testes locais de NTFS. Todos os caminhos nascem na subpasta temporária criada aqui.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'instalador\Estados.ps1')

$temp = [IO.Path]::GetTempPath().TrimEnd('\')
$area = [IO.Directory]::CreateDirectory((Join-Path $temp ('estrato-estados-' + [guid]::NewGuid().ToString('N')))).FullName
$root = [IO.Directory]::CreateDirectory((Join-Path $area 'raiz')).FullName
$antiga = Join-Path $root 'pasta-removida'
$nova = Join-Path $root 'pasta-nova'
$removido = Join-Path $antiga 'conteudo.txt'
$estranho = Join-Path $nova 'do-usuario.txt'
$alterado = Join-Path $root 'modificado.txt'
$conflito = Join-Path $root 'conflito.txt'
$criado = Join-Path $root 'novo.txt'
$mudouIndice = Join-Path $root 'indexacao.txt'
$naoIndexar = [IO.FileAttributes]::NotContentIndexed
$oculto = Join-Path $root 'oculto.txt'
$streams = Join-Path $root 'fluxos.txt'
$original = Join-Path $root 'com-links.txt'
$link = Join-Path $root 'link.txt'
$journal = Join-Path $area 'journal.txt'

function Confirmar([bool]$Condicao, [string]$Mensagem) {
    if (!$Condicao) { throw $Mensagem }
}
function VerificarReversao([string]$Caminho, [string]$Esperado) {
    $item = @($carga.Mudancas | Where-Object Path -EQ $Caminho)
    Confirmar ($item.Count -eq 1) "Inventário sem um item único para $Caminho."
    $resultado = Undo-EstratoChange -Change $item[0] -State $carga.Antes -JournalPath $journal
    Confirmar ($resultado.Status -eq $Esperado) "$Caminho retornou $($resultado.Status), esperado $Esperado. $($resultado.Message)"
}
try {
    [void][IO.Directory]::CreateDirectory($antiga)
    [IO.File]::WriteAllText($removido, 'restaurar conteúdo')
    [IO.File]::SetAttributes($removido, ([IO.File]::GetAttributes($removido) -bor $naoIndexar))
    [IO.File]::WriteAllText($alterado, 'config inicial')
    [IO.File]::WriteAllText($conflito, 'original')
    [IO.File]::WriteAllText($streams, 'normal')
    Set-Content -LiteralPath $streams -Stream extra -Value 'outro fluxo'
    [IO.File]::WriteAllText($original, 'links múltiplos')
    New-Item -ItemType HardLink -Path $link -Target $original | Out-Null
    [IO.File]::WriteAllText($oculto, 'protegido')
    [IO.File]::SetAttributes($oculto, ([IO.FileAttributes]::Hidden -bor $naoIndexar))

    $before = New-EstratoState -FileRoots @($root)
    Confirmar ($before.Issues.Count -eq 4) 'ADS, os dois caminhos com hardlinks e o arquivo oculto devem ficar fora da reversão.'
    $recusa = $before.Issues | Where-Object Path -eq $oculto
    Confirmar ($recusa.Reason -like '*0x00000002*' -and !$before.Files.ContainsKey($oculto)) 'O atributo Hidden deve continuar bloqueado ao lado de NotContentIndexed.'

    [IO.File]::Delete($removido)
    [IO.Directory]::Delete($antiga, $false)
    [void][IO.Directory]::CreateDirectory($nova)
    [IO.File]::WriteAllText($alterado, 'config instalada')
    [IO.File]::WriteAllText($conflito, 'estado do instalador')
    [IO.File]::WriteAllText($criado, 'novo')
    [IO.File]::SetAttributes($criado, ([IO.File]::GetAttributes($criado) -bor $naoIndexar))
    [IO.File]::WriteAllText($mudouIndice, 'mesmos bytes')
    [IO.File]::SetAttributes($mudouIndice, ([IO.File]::GetAttributes($mudouIndice) -bor $naoIndexar))

    $after = New-EstratoState -FileRoots @($root) -SkipFileContent
    Confirmar ($null -eq $after.Files[$alterado].Data -and $after.Files[$alterado].Hash.Length -eq 64) 'A fotografia final deve guardar o hash sem duplicar o arquivo.'
    $proof = @{}
    foreach ($p in @($antiga,$nova,$removido,$alterado,$conflito,$criado,$mudouIndice)) { $proof['F|' + $p] = $true }
    $delta = @(Get-EstratoChanges $before $after $proof)
    $texto = [Management.Automation.PSSerializer]::Serialize(@{Antes=$before;Mudancas=$delta},20)
    $carga = [Management.Automation.PSSerializer]::Deserialize($texto)

    [IO.File]::WriteAllText($conflito, 'alteração posterior')
    [IO.File]::WriteAllText($estranho, 'filho de terceiro')
    [IO.File]::SetAttributes($mudouIndice, ([IO.File]::GetAttributes($mudouIndice) -band (-bnot $naoIndexar)))
    VerificarReversao $antiga 'Applied'
    VerificarReversao $removido 'Applied'
    VerificarReversao $removido 'AlreadyApplied'
    VerificarReversao $alterado 'Applied'
    VerificarReversao $criado 'Applied'
    VerificarReversao $mudouIndice 'Blocked'
    VerificarReversao $conflito 'Blocked'
    VerificarReversao $nova 'Blocked'

    Confirmar ([IO.File]::ReadAllText($removido) -eq 'restaurar conteúdo') 'Conteúdo anterior divergente.'
    Confirmar ([bool]([IO.File]::GetAttributes($removido) -band $naoIndexar)) 'A restauração perdeu o atributo de indexação.'
    Confirmar (([IO.File]::ReadAllText($mudouIndice) -eq 'mesmos bytes') -and !([IO.File]::GetAttributes($mudouIndice) -band $naoIndexar)) 'A reversão perdeu a mudança de indexação.'
    Confirmar ([IO.File]::ReadAllText($alterado) -eq 'config inicial') 'Alteração anterior não foi recuperada.'
    Confirmar ([IO.File]::ReadAllText($estranho) -eq 'filho de terceiro') 'O filho de terceiro precisa permanecer intacto.'
    Confirmar ([IO.File]::ReadAllText($conflito) -eq 'alteração posterior') 'A alteração posterior precisa permanecer intacta.'
    Confirmar (![IO.File]::Exists($criado)) 'O arquivo criado pela instalação deveria ter sido removido.'
    'Validados criação, modificação, exclusão, preservação de terceiros, atributos de indexação, ADS, hardlinks e idempotência.'
}
finally {
    $full = [IO.Path]::GetFullPath($area)
    if ([IO.Path]::GetDirectoryName($full) -ne $temp -or
        [IO.Path]::GetFileName($full) -notmatch '^estrato-estados-[a-f0-9]{32}$') { throw 'Área temporária inesperada.' }
    foreach ($p in @($removido,$estranho,$alterado,$conflito,$criado,$mudouIndice,$oculto,$streams,$link,$original,$journal)) {
        if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
    }
    foreach ($p in @($antiga,$nova,$root,$area)) {
        if ([IO.Directory]::Exists($p)) { [IO.Directory]::Delete($p,$false) }
    }
}
