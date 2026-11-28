#requires -Version 5.1
param([switch]$Elevado)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    if($Elevado){throw 'O assistente requer elevação para iniciar a captura.'}
    $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try{[void](Start-Process -FilePath $ps -ArgumentList ('-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Elevado') -Verb RunAs -WindowStyle Hidden)}
    catch{[void][Windows.Forms.MessageBox]::Show('A elevação foi cancelada. A coleta permaneceu desligada.','DatFrag')}
    return
}
. (Join-Path $PSScriptRoot 'Sessao.ps1')

function Texto($parent,$text,$x,$y,$w,$h){
    $a=[Windows.Forms.Label]::new();$a.Text=$text;$a.SetBounds($x,$y,$w,$h);$parent.Controls.Add($a);return $a
}
function Botao($parent,$text,$x,$y,$w,$action){
    $b=[Windows.Forms.Button]::new()
    $b.FlatStyle='Flat'
    $b.BackColor=[Drawing.ColorTranslator]::FromHtml('#101820')
    $b.ForeColor=[Drawing.Color]::White
    $b.FlatAppearance.BorderColor=[Drawing.ColorTranslator]::FromHtml('#A5B4C3')
    $b.Text=$text;$b.SetBounds($x,$y,$w,30);$parent.Controls.Add($b);$b.Add_Click($action);return $b
}
function Campo($parent,$x,$y,$w,$h,[bool]$multi=$false){
    $b=[Windows.Forms.TextBox]::new();$b.Multiline=$multi;if($multi){$b.ScrollBars='Vertical'}
    $b.SetBounds($x,$y,$w,$h);$parent.Controls.Add($b);return $b
}
function Aviso([string]$s){[void][Windows.Forms.MessageBox]::Show($form,$s,'DatFrag','OK','Information')}
function Confirmar([string]$s){return ([Windows.Forms.MessageBox]::Show($form,$s,'Confirmar no DatFrag','YesNo','Question','Button2') -eq 'Yes')}
function Definir-Ativo([string]$t){$status.Text=$t;$status.Refresh();$form.Refresh()}
function InstalarComProgresso([string]$setup,[string]$procmon,$point){
    $stageText=[hashtable]::Synchronized(@{Text='Preparando a captura.'})
    $worker=[PowerShell]::Create()
    try{
        $null=$worker.AddScript({
            param($source,$exe,$captureTool,$restorePoint,$progressText)
            $ErrorActionPreference='Stop'
            . $source
            New-EstratoInstallation -Installer $exe -Procmon $captureTool -PontoWindows $restorePoint -AcceptProcmonLicense -OnStage { param($label) $progressText.Text=$label }
        }).AddArgument((Join-Path $PSScriptRoot 'Sessao.ps1')).AddArgument($setup).AddArgument($procmon).AddArgument($point).AddArgument($stageText)
        $running=$worker.BeginInvoke()
        while(!$running.IsCompleted){
            if($status.Text -ne $stageText.Text){Definir-Ativo $stageText.Text}
            [Windows.Forms.Application]::DoEvents()
            [void]$running.AsyncWaitHandle.WaitOne(120)
        }
        $output=@($worker.EndInvoke($running))
        if($worker.Streams.Error.Count -or $output.Count -ne 1){
            if($worker.Streams.Error.Count){throw $worker.Streams.Error[0]}
            throw 'O coletor não devolveu um catálogo de sessão.'
        }
        return $output[0]
    }finally{$worker.Dispose()}
}
function EscolherArquivo($filter){
    $picker=[Windows.Forms.OpenFileDialog]::new();$picker.Filter=$filter
    try{if($picker.ShowDialog($form) -eq 'OK'){return $picker.FileName}}finally{$picker.Dispose()}
}
function NomeDoEstado([string]$state){
    switch -Exact ($state){'Applied'{'Revertido'} 'AlreadyApplied'{'Já revertido'} 'Blocked'{'Bloqueado'} default{$state}}
}
function Grade($parent,$headers){
    $g=[Windows.Forms.DataGridView]::new();$g.Dock='Fill';$g.ReadOnly=$true;$g.AllowUserToAddRows=$false;$g.AllowUserToDeleteRows=$false
    $g.SelectionMode='FullRowSelect';$g.RowHeadersVisible=$false;$g.AutoSizeColumnsMode='DisplayedCells';$g.BackgroundColor=[Drawing.Color]::White
    foreach($h in $headers){[void]$g.Columns.Add($h,$h)}
    $parent.Controls.Add($g);return $g
}

$form=[Windows.Forms.Form]::new()
$form.Text='DatFrag · Instalação monitorada';$form.ClientSize=[Drawing.Size]::new(970,670)
$form.BackColor=[Drawing.ColorTranslator]::FromHtml('#101820')
$form.MinimumSize=[Drawing.Size]::new(920,680);$form.StartPosition='CenterScreen'
$form.Icon=[Drawing.Icon]::new((Join-Path $PSScriptRoot '..\docs\branding\datfrag.ico'))
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$script:instalando=$false
$form.Add_FormClosing({param($sender,$eventArgs)
    if($script:instalando -and $eventArgs.CloseReason -eq 'UserClosing'){
        $eventArgs.Cancel=$true;$form.WindowState='Minimized'
    }
})
$tabs=[Windows.Forms.TabControl]::new();$tabs.Dock='Fill';$form.Controls.Add($tabs)
$new=[Windows.Forms.TabPage]::new('Nova instalação');$review=[Windows.Forms.TabPage]::new('Revisar e desfazer')
foreach ($page in @($new,$review)) {
    $page.UseVisualStyleBackColor=$false
    $page.BackColor=[Drawing.Color]::White
    $page.ForeColor=[Drawing.ColorTranslator]::FromHtml('#101820')
}
$tabs.TabPages.Add($new);$tabs.TabPages.Add($review)
[void](Texto $new 'Instalador do programa' 20 20 300 23)
$setupBox=Campo $new 20 46 725 27
$browse=Botao $new 'Escolher…' 756 44 130 {
    $s=EscolherArquivo 'Instaladores (*.exe;*.msi)|*.exe;*.msi';if(-not $s){return}
    $setupBox.Text=$s
}
[void](Texto $new 'O que será acompanhado' 20 102 865 28)
[void](Texto $new 'O DatFrag registra as gravações do instalador e dos processos que ele abrir. Ao terminar, você poderá comparar o estado anterior com o final e selecionar o que quer desfazer.' 20 138 850 60)
[void](Texto $new 'Se o instalador abrir o programa ao terminar, feche-o quando quiser concluir a sessão. Você verá na revisão quais itens têm uma cópia anterior e quais ficaram bloqueados.' 20 209 850 65)
$license=[Windows.Forms.CheckBox]::new();$license.SetBounds(20,309,723,42)
$license.Text='Aceito a licença do Microsoft Sysinternals Process Monitor para acompanhar a instalação.'
$license.Checked=((Get-ItemProperty -LiteralPath 'HKCU:\Software\Sysinternals\Process Monitor' -Name EulaAccepted -ErrorAction SilentlyContinue).EulaAccepted -eq 1)
$new.Controls.Add($license)
[void](Botao $new 'Ver licença' 754 314 132 {Start-Process 'https://learn.microsoft.com/sysinternals/license-terms'})
$recovery=[Windows.Forms.CheckBox]::new();$recovery.SetBounds(20,381,865,30)
$recovery.Text='Também criar um ponto de Restauração do Sistema antes de instalar (opcional).';$new.Controls.Add($recovery)
[void](Texto $new 'O ponto do Windows cobre configurações, programas e drivers. A reversão por item fica disponível na aba de revisão.' 20 417 865 48)
[void](Texto $new 'Cofre cifrado · OneDrive\Projetos\PulsoDisco\backups' 20 461 865 27)
$launch=Botao $new 'Monitorar e instalar' 20 495 209 {
    if(-not $license.Checked){Aviso 'Leia e aceite a licença da ferramenta de captura para prosseguir.';return}
    if(-not [IO.File]::Exists($setupBox.Text)){Aviso 'Escolha um instalador existente.';return}
    $script:instalando=$true;$launch.Enabled=$false;$review.Enabled=$false;$browse.Enabled=$false;$setupBox.ReadOnly=$true;$stage=$null
    try{
        $p=Join-Path $PSScriptRoot 'bin\Procmon64.exe'
        if(-not [IO.File]::Exists($p)){Definir-Ativo 'Buscando a cópia assinada do Process Monitor…';$stage=New-EstratoPrivateTemp;$p=Join-Path $stage 'Procmon64.exe'
            [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
            (New-Object Net.WebClient).DownloadFile('https://live.sysinternals.com/Procmon64.exe',$p)
        }
        $null=Get-EstratoProcmon $p
        $ponto=$null
        if($recovery.Checked){
            Definir-Ativo 'Solicitando o ponto de restauração ao Windows…'
            $label=[IO.Path]::GetFileNameWithoutExtension($setupBox.Text)
            $description='DatFrag '+$label.Substring(0,[Math]::Min(48,$label.Length))+' '+[datetime]::Now.ToString('yyyy-MM-dd HHmm')+' '+[guid]::NewGuid().ToString('N').Substring(0,8)
            Checkpoint-Computer -Description $description -RestorePointType APPLICATION_INSTALL -ErrorAction Stop | Out-Null
            $native=Get-ComputerRestorePoint | Where-Object Description -eq $description | Select-Object -First 1
            if(-not $native){throw 'O Windows não confirmou a criação de um novo ponto. A instalação não foi iniciada.'}
            $ponto=[pscustomobject]@{Descricao=$description;Numero=[int]$native.SequenceNumber}
        }
        Definir-Ativo 'Preparando o estado anterior. Depois de instalar, feche também os programas que o instalador abriu para concluir a revisão.'
        $store=InstalarComProgresso $setupBox.Text $p $ponto
        AtualizarSessoes $store.Id;MostrarSessao $store;$tabs.SelectedTab=$review
        Definir-Ativo 'Captura encerrada. Cofre cifrado e verificado.'
    }catch{Aviso $_.Exception.GetBaseException().Message;AtualizarSessoes '';Definir-Ativo 'A captura não foi concluída. Consulte as sessões preservadas na revisão.'}
    finally{$script:instalando=$false;$review.Enabled=$true;$browse.Enabled=$true;$setupBox.ReadOnly=$false;$launch.Enabled=$true;if($stage){Remove-EstratoPrivateTemp $stage}}
}
$launch.BackColor=[Drawing.ColorTranslator]::FromHtml('#24CDB4')
$launch.ForeColor=[Drawing.ColorTranslator]::FromHtml('#101820')
$status=Texto $new 'Coleta desligada.' 245 496 642 76

$top=[Windows.Forms.Panel]::new();$top.Dock='Top';$top.Height=91
$bottom=[Windows.Forms.Panel]::new();$bottom.Dock='Bottom';$bottom.Height=65
$panels=[Windows.Forms.TabControl]::new();$panels.Dock='Fill'
$review.Controls.Add($panels);$review.Controls.Add($bottom);$review.Controls.Add($top)
$combo=[Windows.Forms.ComboBox]::new();$combo.DropDownStyle='DropDownList';$combo.SetBounds(12,11,602,29);$top.Controls.Add($combo)
[void](Botao $top 'Abrir sessão' 625 9 132 {try{if($combo.SelectedItem){MostrarSessao (Get-EstratoInstallation -Id $combo.SelectedItem.Id)}}catch{Aviso $_.Exception.GetBaseException().Message}})
$info=Texto $top '' 12 51 922 37
$pageChanges=[Windows.Forms.TabPage]::new('Antes e depois')
$pageTrace=[Windows.Forms.TabPage]::new('Operações observadas')
$pageMemory=[Windows.Forms.TabPage]::new('Processos e memória')
$pageNotes=[Windows.Forms.TabPage]::new('Cobertura')
foreach($tab in $pageChanges,$pageTrace,$pageMemory,$pageNotes){$panels.TabPages.Add($tab)}
$grid=Grade $pageChanges @('Estado','Objeto','Ação','Caminho','Nome do valor','Antes','Depois','Motivo')
$traceGrid=Grade $pageTrace @('Objeto','Operação','Caminho','Processos','Observação')
$processGrid=Grade $pageMemory @('Registro','Processo / imagem','PID','Informação')
$notes=Campo $pageNotes 0 0 400 200 $true;$notes.ReadOnly=$true;$notes.Dock='Fill'
$script:sessaoEstratoAberta=$null
function AtualizarSessoes([string]$Id){
    $combo.Items.Clear()
    foreach($s in @(Get-EstratoSavedInstallations | Sort-Object Inicio -Descending)){
        $fase=if($s.Completa){''}else{' · captura incompleta'}
        $s | Add-Member NoteProperty Rotulo ($s.Nome+' · '+$s.Inicio.Substring(0,16).Replace('T',' ')+$fase)
        $combo.DisplayMember='Rotulo';$i=$combo.Items.Add($s);if($s.Id -eq $Id){$combo.SelectedIndex=$i}
    }
    if($combo.Items.Count -and $combo.SelectedIndex -lt 0){$combo.SelectedIndex=0}
}
function MostrarSessao($s){
    $script:sessaoEstratoAberta=$s
    $grid.Rows.Clear();$traceGrid.Rows.Clear();$processGrid.Rows.Clear()
    $tipo=@{File='Arquivo';Directory='Pasta';RegistryKey='Chave';RegistryValue='Valor'}
    $acao=@{Created='Criado';Modified='Alterado';Deleted='Removido'}
    $catalogo=@{}
    foreach($v in $s.Mudancas){
        $d=Get-EstratoChangeView $v;$ok=if($v.Eligible){'Reversível'}else{'Bloqueado'}
        if($s.Resultados -and $s.Resultados.ContainsKey($v.Id)){$ok=NomeDoEstado (($s.Resultados[$v.Id] -split ' · ',2)[0])}
        $i=$grid.Rows.Add([object[]]@($ok,$tipo[$v.Kind],$acao[$v.Action],$v.Path,$v.Name,$d.Antes,$d.Depois,$v.Reason))
        $grid.Rows[$i].Tag=$v.Id
        $chave=if($v.Kind -eq 'RegistryValue'){'R|'+$v.Path+'|'+$v.Name}elseif($v.Kind -eq 'RegistryKey'){'K|'+$v.Path}else{'F|'+$v.Path}
        $catalogo[$chave]=$ok
    }
    foreach($v in $s.Atividade){
        if($s.Modo -eq 'Automatico' -and $v.motivo -and (!$v.chaveEstado -or !$catalogo.ContainsKey($v.chaveEstado))){
            [void]$grid.Rows.Add([object[]]@('Bloqueado',$v.alvo,$v.acao,$v.caminho,$v.nomeValor,'—','—',$v.motivo))
        }
        $nota=if($v.motivo){$v.motivo}elseif($v.observacao){$v.observacao}elseif($v.chaveEstado -and $catalogo.ContainsKey($v.chaveEstado)){$catalogo[$v.chaveEstado]}else{'Sem diferença de estado comprovada'}
        [void]$traceGrid.Rows.Add([object[]]@($v.alvo,$v.acao,$v.caminho,($v.processos -join ', '),$nota))
    }
    foreach($p in $s.Processos){
        $pinfo='PID pai '+$p.pidPai
        if($p.peakWorkingSet){$pinfo+=' · pico residente '+$p.peakWorkingSet+' bytes'}
        if($p.peakPrivateBytes){$pinfo+=' · pico privado '+$p.peakPrivateBytes+' bytes'}
        [void]$processGrid.Rows.Add([object[]]@('Processo',$p.imagem,$p.pid,$pinfo))
    }
    foreach($m in $s.Modulos){[void]$processGrid.Rows.Add([object[]]@('Módulo',$m,'','Imagem carregada'))}
    if($s.Memoria){[void]$processGrid.Rows.Add([object[]]@('Memória residente','Pico observado',$s.Memoria.Pid,('{0:N2} MiB · {1} amostras' -f ($s.Memoria.PeakWorkingSetBytes/1MB),$s.Memoria.Amostras)))}
    $info.Text=($s.Nome+' · '+@($s.Mudancas).Count+' diferenças confirmadas · '+@($s.Atividade).Count+' itens observados · saída '+$s.ExitCode)
    $coverage=if($s.Modo -eq 'Automatico'){
        @('Descoberta automática pela árvore de processos.', ('Arquivos · '+$s.CoberturaArquivos), ('Volumes com duas cópias VSS · '+($s.VolumesVSS -join ', ')), 'O motivo de cada bloqueio aparece em Antes e depois. Uma sessão interrompida antes do catálogo final fica disponível apenas para diagnóstico.')
    }else{@(('Pastas registradas nesta sessão · '+($s.FileRoots -join ', ')), ('Registro · '+($s.RegistryRoots -join ', ')))}
    $notes.Text=(@($coverage)+@('SHA-256 do instalador · '+$s.SHA256)+@($s.Avisos | ForEach-Object {if($_ -is [string]){$_}else{$_.Path+' · '+$_.Reason}})) -join [Environment]::NewLine
    $grid.ClearSelection()
}
function Aplicar([bool]$Tudo){
    $s=$script:sessaoEstratoAberta
    if(-not $s){Aviso 'Abra uma sessão para revisar.';return}
    $ids=@($grid.SelectedRows | Where-Object {$_.Tag -and $_.Cells[0].Value -eq 'Reversível'} | ForEach-Object {[string]$_.Tag})
    if(-not $Tudo -and -not $ids.Count){Aviso 'Selecione as linhas marcadas como Reversível na aba Antes e depois.';return}
    $n=if($Tudo){@($s.Mudancas | Where-Object Eligible).Count}else{$ids.Count}
    if(-not $s.Integra){Aviso 'A captura ficou incompleta. Consulte a aba Cobertura.';return}
    if(-not (Confirmar ('Reverter '+$n+' item(ns) de '+$s.Nome+'? O DatFrag confere cada estado atual. Se outro processo alterou um item, você verá o motivo do bloqueio.'))){return}
    try{
        if($Tudo){$result=@(Undo-EstratoInstallation -Id $s.Id -All)}else{$result=@(Undo-EstratoInstallation -Id $s.Id -ItemIds $ids)}
        $lookup=@{};foreach($r in $result){$lookup[$r.Id]=$r}
        foreach($row in $grid.Rows){$r=$lookup[[string]$row.Tag];if($r){$row.Cells[0].Value=NomeDoEstado $r.Status;$row.Cells[7].Value=$r.Message}}
        $summary=($result|Group-Object Status|ForEach-Object {(NomeDoEstado $_.Name)+': '+$_.Count}) -join ' · '
        Aviso ('Resultado: '+$summary)
    }catch{Aviso $_.Exception.GetBaseException().Message}
}
[void](Botao $bottom 'Desfazer selecionados' 12 14 187 {Aplicar $false})
[void](Botao $bottom 'Desfazer instalação' 207 14 170 {Aplicar $true})
[void](Botao $bottom 'Assistente de restauração do Windows…' 485 14 330 {
    $point=$script:sessaoEstratoAberta.PontoWindows
    $hint=if($point){'Ponto desta instalação: '+$point.Descricao+' (#'+$point.Numero+'). '}else{'Esta sessão não tem um ponto do Windows registrado pelo DatFrag. '}
    if(Confirmar ($hint+'Abrir a Restauração do Sistema? Ela pode afetar outros programas e drivers. O ponto e a confirmação final são escolhidos no assistente do Windows.')) {Start-Process (Join-Path $env:SystemRoot 'System32\rstrui.exe')}
})
AtualizarSessoes ''
if ($MyInvocation.InvocationName -ne '.') {
    try{[void]$form.ShowDialog()}finally{$form.Dispose()}
}
