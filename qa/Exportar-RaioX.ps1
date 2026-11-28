# Gera a evidência pública apenas do cenário descartável oficial 7-Zip.
[CmdletBinding()]param([Parameter(Mandatory)][string]$DiretorioDaColeta,[Parameter(Mandatory)][string]$Saida)
$ErrorActionPreference='Stop'
$summary=Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $DiretorioDaColeta 'instalacao.json') | ConvertFrom-Json
if($summary.programa -ne '7z2606-x64.exe' -or [int]$summary.pid -le 0 -or $summary.antesDiretorio -or $summary.antesChave){throw 'A coleta não corresponde ao cenário de referência.'}
$memory=@(Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $DiretorioDaColeta 'memoria.json') | ConvertFrom-Json)
$xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load((Join-Path $DiretorioDaColeta 'captura.xml'))
$matchesRoot=$xml.SelectNodes(('//process[ProcessId="{0}" and ProcessName="7z2606-x64.exe"]' -f [int]$summary.pid))
if($matchesRoot.Count -ne 1){throw 'A instância do instalador precisa estar identificada univocamente na coleta.'}
$root=$matchesRoot[0]
$index=$root.ProcessIndex
$trace=@($xml.SelectNodes(("//event[ProcessIndex='{0}' and Result='SUCCESS']" -f $index)))
$writes=@($trace | Where-Object Operation -in 'RegSetValue','RegDeleteValue','RegDeleteKey','RegRenameKey' | Group-Object Path | Sort-Object Name | ForEach-Object {
    [pscustomobject]@{caminho=$_.Name;operacoes=@($_.Group.Operation | Select-Object -Unique);eventos=$_.Count}
})
$modules=@($root.modulelist.module | ForEach-Object {[pscustomobject]@{caminho=[string]$_.Path;bytes=[long]$_.Size;versao=[string]$_.Version}})
$external=@($trace | Where-Object {
    $p=[string]$_.Path
    $p -match '^[A-Za-z]:\\' -and $p -notmatch '(?i)^C:\\Program Files\\7-Zip(?:\\|$)' -and
      ($_.Operation -in 'WriteFile','SetEndOfFileInformationFile','SetDispositionInformationFile','SetRenameInformationFile' -or
       ($_.Operation -eq 'CreateFile' -and $_.Detail -match 'OpenResult: (Created|Overwritten|Superseded)'))
} | Group-Object Path | Sort-Object Name | ForEach-Object {
    [pscustomobject]@{caminho=$_.Name;operacoes=@($_.Group.Operation | Select-Object -Unique);eventos=$_.Count}
})
$exitInfo=[string]($trace|Where-Object Operation -eq 'Process Exit'|Select-Object -Last 1).Detail
$peak=[long]([regex]::Match($exitInfo,'Peak Working Set:\s*([\d., ]+)').Groups[1].Value -replace '[^\d]','')
$priv=[long]([regex]::Match($exitInfo,'Peak Private Bytes:\s*([\d., ]+)').Groups[1].Value -replace '[^\d]','')
$dataset=[ordered]@{
    cenario='Windows Sandbox · instalação padrão';versao='26.06';sha256='9b697f65ecc2d9b0152f5ee96d72dde522a7827690349d9307935dacf40f42ec'
    instalador=$summary.programa;pid=$summary.pid;exitCode=$summary.codigo;totalArquivos=$summary.arquivos.Count
    bytesArquivos=($summary.arquivos|Measure-Object bytes -Sum).Sum
    arquivos=@($summary.arquivos|Sort-Object caminho);registro=$summary.registro;escritasRegistro=$writes
    arquivosExternos=$external;modulos=$modules;peakWorkingSet=$peak;peakPrivateBytes=$priv;amostras=$memory;eventosTrace=$xml.SelectNodes('//event').Count
}
[IO.File]::WriteAllText($Saida,($dataset|ConvertTo-Json -Depth 7),[Text.UTF8Encoding]::new($false))
