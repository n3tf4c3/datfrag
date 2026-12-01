#requires -Version 5.1
$ErrorActionPreference = 'Stop'

$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$roteirosPowerShell = @(
    'instalador\tests\Test-Evidencia.ps1'
    'instalador\tests\Test-CofreLocal.ps1'
    'instalador\tests\Test-Pacote7Zip.ps1'
    'instalador\tests\Test-ApprovedReversao.ps1'
    'instalador\tests\Test-ConversaoProcmon.ps1'
    'instalador\tests\Test-FiltroProcmon.ps1'
    'instalador\tests\Test-VolumesSemLetra.ps1'
    'qa\Estados.Arquivos.ps1'
    'qa\DiscoHistorico.ps1'
    'qa\PicosDisco.ps1'
    'qa\BuildReal.ps1'
)
$roteirosNode = @(
    'qa\scan-local.test.cjs'
    'qa\MapaBlocos.cjs'
    'qa\HistoricoPainel.cjs'
)

$falhas = [Collections.Generic.List[string]]::new()
foreach ($roteiro in $roteirosPowerShell + $roteirosNode) {
    $arquivo = Join-Path $PSScriptRoot $roteiro
    Write-Host "`n=== $roteiro ==="
    if ($roteiro -in $roteirosPowerShell) {
        & $powershell -NoProfile -NonInteractive -File $arquivo
    } elseif ($roteiro -like '*.test.cjs') {
        & node.exe --test $arquivo
    } else {
        & node.exe $arquivo
    }
    $codigo = $LASTEXITCODE
    if ($codigo -ne 0) {
        Write-Host "FALHOU ($codigo)"
        $falhas.Add($roteiro)
    }
}

$total = $roteirosPowerShell.Count + $roteirosNode.Count
Write-Host "`nSuíte DatFrag — $($total - $falhas.Count)/$total roteiros aprovados."
if ($falhas.Count) {
    Write-Host ("Falhas em " + ($falhas -join ', '))
    exit 1
}
exit 0
