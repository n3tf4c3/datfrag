#requires -Version 5.1
# Run inside the disposable guest after collecting a real automatic installation.
[CmdletBinding()]param([Parameter(Mandatory)][string]$Assistente)
$ErrorActionPreference='Stop'
. $Assistente
try {
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    $pickers=@($new.Controls | Where-Object {$_ -is [Windows.Forms.TextBox]})
    if($pickers.Count -ne 1 -or $pickers[0] -ne $setupBox){throw 'A tela de instalação deve pedir só o caminho do instalador.'}
    $qaSession=$null
    foreach($qaEntry in $combo.Items){
        if(!$qaEntry.Completa){continue}
        $candidate=Get-EstratoInstallation -Id $qaEntry.Id
        if($candidate.Modo -eq 'Automatico' -and @($candidate.Mudancas).Count){
            $qaSession=$candidate;$combo.SelectedItem=$qaEntry;break
        }
    }
    if(!$qaSession){throw 'O teste requer uma sessão automática real, completa e já salva no convidado.'}
    $tabs.SelectedTab=$review
    $open=@($top.Controls | Where-Object Text -eq 'Abrir sessão')[0]
    $open.PerformClick()
    [Windows.Forms.Application]::DoEvents()
    if($script:sessaoEstratoAberta.Id -ne $qaSession.Id){throw 'Abrir sessão não carregou a seleção.'}
    if($grid.Rows.Count -lt @($qaSession.Mudancas).Count -or $traceGrid.Rows.Count -ne @($qaSession.Atividade).Count){throw 'Auditoria e grade divergem do cofre.'}
    if(@($grid.Rows | Where-Object {$_.Cells[5].Value -and $_.Cells[6].Value -and $_.Tag}).Count -ne @($qaSession.Mudancas).Count){throw 'Faltam estados na prévia.'}
    foreach($page in $pageChanges,$pageTrace,$pageMemory,$pageNotes){$panels.SelectedTab=$page;[Windows.Forms.Application]::DoEvents()}
    if($notes.Text -notmatch 'Descoberta automática' -or !$processGrid.Rows.Count){throw 'Dados de cobertura ou da árvore ausentes.'}
    [pscustomobject]@{CamposDeCaminho=$pickers.Count;Abas=$panels.TabPages.Count;Diferencas=@($qaSession.Mudancas).Count;LinhasNaRevisao=$grid.Rows.Count;Operacoes=$traceGrid.Rows.Count;Processos=@($qaSession.Processos).Count}
}finally{$form.Close();$form.Dispose()}
