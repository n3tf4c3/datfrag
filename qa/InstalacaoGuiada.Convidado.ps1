#requires -Version 5.1
[CmdletBinding()]param([Parameter(Mandatory)][guid]$Sessao,[switch]$Agendar)
$ErrorActionPreference='Stop'
if($PSScriptRoot -ne 'C:\Entradas' -or !(Test-Path -LiteralPath ('C:\Entradas\sandbox-'+$Sessao)) -or
   !(Test-Path -LiteralPath 'C:\Saidas') -or (Get-CimInstance Win32_ComputerSystem).Model -notmatch 'Virtual'){
    throw 'O roteiro só executa no convidado descartável preparado pelo launcher.'
}
$elevado=([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if($Agendar){
    if(![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem){throw 'Somente o launcher do convidado prepara a tarefa.'}
    $explorer=Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object SessionId -gt 0 | Select-Object -First 1
    if(!$explorer){throw 'Desktop interativo indisponível.'}
    $dono=Invoke-CimMethod -InputObject $explorer -MethodName GetOwner
    $usuario=$dono.Domain+'\'+$dono.User
    $acao=New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument ('-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Sessao '+$Sessao)
    $principal=New-ScheduledTaskPrincipal -UserId $usuario -LogonType Interactive -RunLevel Highest
    $null=Register-ScheduledTask -TaskName DatFragGuiada -Action $acao -Principal $principal -ErrorAction Stop
    Start-ScheduledTask -TaskName DatFragGuiada
    return
}
if(!$elevado){
    [IO.File]::WriteAllText('C:\Saidas\desktop-pronto','Solicitar tarefa interativa elevada')
    return
}
$resultado=[ordered]@{aprovado=$false; etapas=@(); verificacoes=[ordered]@{}}
$script:tarefas=@()

function Etapa([string]$texto){
    $resultado.etapas+=([datetime]::UtcNow.ToString('HH:mm:ss')+' '+$texto)
    [IO.File]::AppendAllText('C:\Saidas\progresso.txt',($resultado.etapas[-1]+[Environment]::NewLine))
}
function Confere([string]$nome,[bool]$ok){
    $resultado.verificacoes[$nome]=$ok
    if(!$ok){throw ('Falhou a verificação: '+$nome)}
}
function Esperar([string]$descricao,[scriptblock]$ler,[int]$segundos=40){
    $ate=[datetime]::UtcNow.AddSeconds($segundos)
    do{
        foreach($t in $script:tarefas){if($t.IsFaulted){throw $t.Exception.GetBaseException()}}
        try{$v=& $ler;if($null -ne $v -and $v){return $v}}
        catch [System.Windows.Automation.ElementNotAvailableException]{}
        Start-Sleep -Milliseconds 300
    }while([datetime]::UtcNow -lt $ate)
    throw ('Tempo esgotado: '+$descricao)
}
function Controle($janela,$tipo,[string]$padrao){
    return [ControlesGuiados]::Controle($janela,$tipo,$padrao)
}
function Clicar($elemento){
    $script:tarefas+=@([ControlesGuiados]::Invocar($elemento))
}
function Botao($janela,[string]$nome){
    $b=Esperar $nome {Controle $janela ([Windows.Automation.ControlType]::Button) $nome}
    Clicar $b
}
function Textos($janela){
    $f=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Text)
    return (@($janela.FindAll('Descendants',$f)|ForEach-Object {$_.Current.Name}) -join ' ')
}
function Janela($pidAlvo,[string]$nome){
    return [ControlesGuiados]::Janela($pidAlvo,$nome)
}
function RemoverNoPainel {
    $painel=Esperar 'Programas e Recursos' {Janela 0 'Programs and Features|Programas e Recursos'}
    $produto=Esperar 'entrada do 7-Zip em Programas e Recursos' {
        foreach($tipoItem in [Windows.Automation.ControlType]::ListItem,[Windows.Automation.ControlType]::DataItem){
            $item=Controle $painel $tipoItem '7-Zip.*26\.06';if($item){return $item}
        }
    }
    [ControlesGuiados]::Selecionar($produto)
    $remover=Controle $painel ([Windows.Automation.ControlType]::Button) '^(Uninstall|Desinstalar)(/Change|/Alterar)?$'
    if(!$remover){$remover=Controle $painel ([Windows.Automation.ControlType]::MenuItem) '^(Uninstall|Desinstalar)(/Change|/Alterar)?$'}
    if($remover){Clicar $remover}
    else{
        # Enter on the selected row invokes the registered default action in appwiz.
        Add-Type -AssemblyName System.Windows.Forms
        $produto.SetFocus()
        [Windows.Forms.SendKeys]::SendWait('{ENTER}')
    }
    $janelaUninstall=Esperar 'desinstalador do fabricante' {Janela 0 '7-Zip.+(Uninstall|Desinstal)'}
    $titulo=$janelaUninstall.Current.Name
    Botao $janelaUninstall '^(&?Uninstall|&?Desinstalar)$'
    Botao $janelaUninstall '^(&?Close|&?Fechar)$'
    return $titulo
}
function AbrirAssistente {
    $path=Join-Path $pasta 'instalador\Assistente.ps1'
    $log=Join-Path $pasta ('assistente-'+[guid]::NewGuid().ToString('N')+'.log')
    $proc=Start-Process powershell.exe -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -File "'+$path+'" -Elevado') -WindowStyle Normal -RedirectStandardError $log -PassThru
    $j=Esperar 'janela principal do DatFrag' {
        if($proc.HasExited){throw ('O assistente encerrou antes de abrir: '+[IO.File]::ReadAllText($log))}
        Janela $proc.Id '^DatFrag .+ monitorada$'
    }
    return [pscustomobject]@{Processo=$proc; Janela=$j}
}
function JanelaDeRevisao($form){
    return Controle $form ([Windows.Automation.ControlType]::Button) '^Abrir sessão$'
}
function ReabrirHistorico($app,$catalogo){
    [ControlesGuiados]::FecharJanela($app.Janela)
    if(!$app.Processo.WaitForExit(15000)){throw 'A primeira janela não encerrou.'}
    $aberto=AbrirAssistente
    $tab=Esperar 'aba Revisar e desfazer' {Controle $aberto.Janela ([Windows.Automation.ControlType]::TabItem) 'Revisar e desfazer'}
    [ControlesGuiados]::Selecionar($tab)
    Botao $aberto.Janela '^Abrir sessão$'
    $null=Esperar 'nome e estado após decifrar a sessão' {
        $rotulo=[ControlesGuiados]::ResumoDaRevisao($aberto.Janela)
        $rotulo -match [regex]::Escape($catalogo.Nome) -and $rotulo -match 'captura (íntegra|incompleta)'
    }
    $resultado.revisaoReaberta=[ControlesGuiados]::ResumoDaRevisao($aberto.Janela)
    $resultado.sessao=$catalogo.Id
    Etapa 'Sessão reaberta em uma nova instância do DatFrag'
    return $aberto
}
function ValorExiste($item){
    if($item.Path -notmatch '^HKLM(32|64)\\(.+)$'){throw 'Vista de Registro inesperada no teste do 7-Zip.'}
    $vista=if($Matches[1] -eq '64'){'Registry64'}else{'Registry32'}
    $sub=$Matches[2]
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine',$vista)
    try{
        $k=$base.OpenSubKey($sub)
        if(!$k){return $false}
        try{return ($k.GetValueNames() -contains $item.Name)}finally{$k.Dispose()}
    }finally{$base.Dispose()}
}
function TestarDatFrag {
    $app=AbrirAssistente
    $form=$app.Janela
    Etapa 'DatFrag aberto; escolha pelo seletor nativo'
    Botao $form '^Escolher'
    $dialogo=Esperar 'seletor de arquivos' {Janela $app.Processo.Id '^(Open|Abrir|Selecionar arquivo)$'}
    [ControlesGuiados]::EscolherNome($dialogo,$exe)
    Botao $dialogo '^(&?Open|&?Abrir)$'
    $null=Esperar 'caminho escolhido visível no formulário' {
        $c=Controle $form ([Windows.Automation.ControlType]::Edit) '.*'
        if($c){[ControlesGuiados]::Valor($c) -eq $exe}
    }
    $aceite=Esperar 'aceite da licença' {Controle $form ([Windows.Automation.ControlType]::CheckBox) '^Aceito a licença'}
    [ControlesGuiados]::Marcar($aceite)
    Botao $form '^Monitorar e instalar$'
    Etapa 'Monitorar e instalar acionado'
    . (Join-Path $pasta 'instalador\Sessao.ps1')
    $setup=Esperar 'janela do instalador gráfico do 7-Zip' {
        $aviso=Janela $app.Processo.Id '^DatFrag$';if($aviso){return $aviso}
        Janela 0 '7-Zip.+(Setup|Instala)'
    } 200
    if($setup.Current.ProcessId -eq $app.Processo.Id){
        $erroDoDatFrag=Textos $setup
        $resultado.avisoAoAbrir=$erroDoDatFrag
        Botao $setup '^OK$'
        $preservados=@(Get-EstratoSavedInstallations)
        $resultado.sessoesAposRecusa=$preservados.Count
        if($preservados.Count -eq 1){
            $anterior=Get-EstratoInstallation -Id $preservados[0].Id
            Confere 'preparacaoDoCofreConcluida' ($anterior.CofreLocal -and !$anterior.BackupAge -and $anterior.Id -eq $preservados[0].Id -and $anterior.Nome -eq [IO.Path]::GetFileName($exe))
            $aberto=ReabrirHistorico $app $anterior
            Confere 'historicoSemMudancas' (@($anterior.Mudancas).Count -eq 0)
            foreach($nome in 'Limpar pelo histórico','Desfazer selecionados'){
                $botao=[ControlesGuiados]::Controle($aberto.Janela,[Windows.Automation.ControlType]::Button,('^'+$nome+'$'),$false)
                Confere ($nome+' desabilitado após reabertura') ($botao -and !$botao.Current.IsEnabled)
            }
            $resultado.avisosPersistidos=@($anterior.Avisos|Where-Object {$_ -is [string]})
            if($erroDoDatFrag -match '4551'){
                $diagnostico=[string]$anterior.ErroAoAbrir
                Confere 'recusaDoWindowsPreservada' ($diagnostico.Contains($anterior.Nome) -and $diagnostico.Contains('Win32 4551'))
                $rotulo=Controle $aberto.Janela ([Windows.Automation.ControlType]::Text) ([regex]::Escape($diagnostico))
                Confere 'recusaVisivelNaRevisao' ($rotulo -and $rotulo.Current.Name.Contains('captura incompleta · limpeza bloqueada'))
            }
        }
        throw $erroDoDatFrag
    }
    $resultado.tituloInstalador=$setup.Current.Name
    $processoSetup=Get-CimInstance Win32_Process -Filter ('ProcessId='+$setup.Current.ProcessId)
    Confere 'mesmoInstaladorSemArgumentos' ($processoSetup.ExecutablePath -eq $exe -and $processoSetup.CommandLine.Trim().Trim('"') -eq $exe)
    Botao $setup '^(&?Install|&?Instalar)$'
    Etapa 'Install no instalador do fabricante'
    $null=Esperar 'conclusão visível no instalador' {(Textos $setup) -match 'is installed|foi instalado|está instalado'} 60
    Botao $setup '^(&?Close|&?Fechar)$'
    Etapa 'Close no instalador do fabricante'
    $null=Esperar 'revisão automática' {
        $aviso=Janela $app.Processo.Id '^DatFrag$';if($aviso){throw (Textos $aviso)}
        JanelaDeRevisao $form
    } 230
    $resultado.revisao=[ControlesGuiados]::ResumoDaRevisao($form)
    Confere 'revisaoComSaidaZero' ($resultado.revisao -match '(saída|sa[ií]da do instalador)\s*:?\s*0\b')
    Etapa 'Revisão automática e resultado do instalador'
    $catalogos=@(Get-EstratoSavedInstallations)
    Confere 'unicaSessao' ($catalogos.Count -eq 1)
    $s=Get-EstratoInstallation -Id $catalogos[0].Id
    Confere 'capturaIntegra' ($s.Integra -and $s.Modo -eq 'Automatico' -and $s.ExitCode -eq 0)
    Confere 'instalado' ((Test-Path -LiteralPath (Join-Path $destino '7z.exe')) -and (Test-Path -LiteralPath $uninstallKey))
    $resultado.arquivosInstalados=@([IO.Directory]::EnumerateFiles($destino,'*','AllDirectories')).Count
    $resultado.diferencas=@($s.Mudancas).Count
    $resultado.operacoes=@($s.Atividade).Count
    $resultado.elegiveis=@($s.Mudancas|Where-Object Eligible).Count
    $resultado.picoResidenteBytes=$s.Memoria.PeakWorkingSetBytes
    $resultado.processos=@($s.Processos|ForEach-Object {[IO.Path]::GetFileName($_.imagem)})
    $resultado.arvoreDeProcessos=@($s.Processos|Select-Object pid,pidPai,@{Name='imagem';Expression={[IO.Path]::GetFileName($_.imagem)}})
    $resultado.ioDoSistema=@($s.Atividade|Where-Object {$_.ioSistema -and $_.caminho.StartsWith($destino+'\',[StringComparison]::OrdinalIgnoreCase)}|Select-Object caminho,ioSistema,conflito,motivo,observacao)
    Confere 'evidenciasDeDiscoRegistroMemoria' ($resultado.picoResidenteBytes -gt 0 -and @($s.Mudancas|Where-Object Kind -like 'Registry*').Count -gt 0 -and @($s.Atividade|Where-Object caminho -eq (Join-Path $destino '7z.exe')).Count -gt 0)
    $app=ReabrirHistorico $app $s
    $form=$app.Janela
    $vizinho=Join-Path $destino ('vizinho-'+$Sessao+'.txt')
    [IO.File]::WriteAllText($vizinho,'conteúdo alheio à instalação')
    $valorVizinho='DatFrag-QA-'+$Sessao
    $null=New-ItemProperty -LiteralPath $uninstallKey -Name $valorVizinho -Value 'valor alheio à instalação' -PropertyType String -ErrorAction Stop
    $criados=@($s.Mudancas|Where-Object {$_.Eligible -and $_.Action -eq 'Created'})
    $arquivos=@($criados|Where-Object {$_.Kind -eq 'File' -and $_.Path.StartsWith($destino+'\',[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($_.Path)})
    $valores=@($criados|Where-Object {$_.Kind -eq 'RegistryValue' -and $_.Path -match '^HKLM(?:32|64)\\SOFTWARE\\(?:7-Zip|Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip)$' -and (ValorExiste $_)})
    Confere 'criacoesDeDiscoERegistroElegiveis' ($arquivos.Count -ge 2 -and $valores.Count -ge 1)
    $edicao=$arquivos|Where-Object {$_.Path -match '\.txt$'}|Select-Object -First 1
    if(!$edicao){throw 'Nenhum arquivo de texto reversível para testar edição posterior.'}
    [IO.File]::AppendAllText($edicao.Path,'Edicao posterior pelo teste')
    $hashEdicao=(Get-FileHash -LiteralPath $edicao.Path).Hash
    Botao $form '^Limpar pelo histórico$'
    $pergunta=Esperar 'confirmação de limpeza' {Janela $app.Processo.Id '^Confirmar no DatFrag$'}
    Botao $pergunta '^(&?Yes|&?Sim)$'
    $resumo=Esperar 'resultado da limpeza' {Janela $app.Processo.Id '^DatFrag$'} 180
    $resultado.limpeza=(Textos $resumo)
    Confere 'limpezaResumida' ($resultado.limpeza -match 'Resultado|Já ausente|Revertido|Bloqueado')
    Botao $resumo '^OK$'
    Confere 'vizinhoPreservado' ([IO.File]::ReadAllText($vizinho) -ceq 'conteúdo alheio à instalação')
    Confere 'valorVizinhoPreservado' ((Get-ItemPropertyValue -LiteralPath $uninstallKey -Name $valorVizinho) -ceq 'valor alheio à instalação')
    Confere 'edicaoPosteriorPreservada' ((Get-FileHash -LiteralPath $edicao.Path).Hash -eq $hashEdicao)
    $resultado.arquivosComRemocaoConferida=@($arquivos|Where-Object {![IO.File]::Exists($_.Path)}).Count
    $resultado.valoresComRemocaoConferida=@($valores|Where-Object {!(ValorExiste $_)}).Count
    $reaberta=Get-EstratoInstallation -Id $s.Id
    $resultado.antesEDepois=@(foreach($item in @($arquivos)+@($valores)){
        $vista=Get-EstratoChangeView $item
        $presente=if($item.Kind -eq 'File'){[IO.File]::Exists($item.Path)}else{ValorExiste $item}
        [pscustomobject]@{
            tipo=$vista.Tipo;caminho=$vista.Caminho;valor=$vista.Valor
            antes=$vista.Antes;depoisDaInstalacao=$vista.Depois
            resultadoNoHistorico=$reaberta.Resultados[$item.Id];presenteDepoisDeDesfazer=$presente
        }
    })
    foreach($tipo in 'File','RegistryValue'){
        $conferidos=@($resultado.antesEDepois|Where-Object {$_.tipo -eq $tipo -and $_.resultadoNoHistorico -match '^Applied\b' -and !$_.presenteDepoisDeDesfazer})
        Confere ('reversaoPersistidaEConferida_'+$tipo) ($conferidos.Count -gt 0)
    }
    Confere 'limpezaDeArquivosERegistroConferida' ($resultado.arquivosComRemocaoConferida -ge 1 -and $resultado.valoresComRemocaoConferida -ge 1)
    Etapa 'Limpeza pelo histórico conferida em disco e no Registro; vizinho e edição posterior preservados'
}
function TestarFornecedor {
    Etapa 'Abrindo diretamente o instalador oficial do 7-Zip'
    $proc=Start-Process -FilePath $exe -PassThru
    $setup=Esperar 'assistente do fabricante' {Janela $proc.Id '7-Zip.+(Setup|Instala)'}
    $resultado.tituloInstalador=$setup.Current.Name
    Botao $setup '^(&?Install|&?Instalar)$'
    Etapa 'Install no instalador do fabricante'
    $null=Esperar 'conclusão visível no instalador' {(Textos $setup) -match 'is installed|foi instalado|está instalado'} 60
    Botao $setup '^(&?Close|&?Fechar)$'
    if(!$proc.WaitForExit(15000)){throw 'O instalador não encerrou.'}
    Confere 'fabricanteInstalou' ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath (Join-Path $destino '7z.exe')) -and (Test-Path -LiteralPath $uninstallKey))
    $resultado.arquivosInstalados=@([IO.Directory]::EnumerateFiles($destino,'*','AllDirectories')).Count
    Etapa 'Close no fabricante; entrada registrada no Windows'
    $null=Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'control.exe') -ArgumentList '/name Microsoft.ProgramsAndFeatures'
    $resultado.tituloDesinstalador=RemoverNoPainel
    Confere 'fabricanteDesinstalou' (!(Test-Path -LiteralPath (Join-Path $destino '7z.exe')) -and !(Test-Path -LiteralPath $uninstallKey))
    Etapa 'Desinstalação pelo Windows concluída fora do DatFrag'
}
function TestarPainelSemSessao {
    $app=AbrirAssistente
    $form=$app.Janela
    $tab=Esperar 'aba Revisar e desfazer' {Controle $form ([Windows.Automation.ControlType]::TabItem) 'Revisar e desfazer'}
    [ControlesGuiados]::Selecionar($tab)
    foreach($nome in '^Limpar pelo histórico$','^Desfazer selecionados$'){
        $b=Esperar $nome {[ControlesGuiados]::Controle($form,[Windows.Automation.ControlType]::Button,$nome,$false)}
        Confere ($b.Current.Name+' desabilitado sem sessão') (!$b.Current.IsEnabled)
    }
    Etapa 'Revisão sem sessão; as duas ações de limpeza estão desabilitadas'
    Botao $form '^Desinstalar pelo Windows'
    $painel=Esperar 'janela oficial de Programas e Recursos' {Janela 0 'Programs and Features|Programas e Recursos'}
    $resultado.tituloPainel=$painel.Current.Name
    $resultado.processoPainel=(Get-Process -Id $painel.Current.ProcessId).ProcessName
    Confere 'painelOficialDoWindowsAbriu' ($resultado.processoPainel -in 'explorer','control')
    Etapa 'Programas e Recursos aberto pelo botão do DatFrag'
}
try{
    Etapa 'Desktop interativo do convidado'
    Confere 'sessaoInterativaElevada' ($elevado -and [Diagnostics.Process]::GetCurrentProcess().SessionId -gt 0)
    if(Test-Path -LiteralPath 'C:\Entradas\rede-padrao'){
        $resultado.rede='Padrão do Windows Sandbox'
        $pedido=[Net.WebRequest]::Create('https://checkappexec.microsoft.com')
        $pedido.Method='HEAD';$pedido.Timeout=8000
        $resp=$null
        try{$resp=$pedido.GetResponse()}
        catch [Net.WebException]{$resp=$_.Exception.Response;$resultado.statusDeRede=$_.Exception.Status.ToString()}
        if($resp){$resultado.httpCheckAppExec=[int]$resp.StatusCode;$resp.Dispose()}
    }else{$resultado.rede='Desativada'}
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase
    $refs=@([Windows.Automation.AutomationElement].Assembly.Location,[Windows.Automation.ControlType].Assembly.Location,[Windows.Rect].Assembly.Location,'System.dll','System.Core.dll')
    Add-Type -ReferencedAssemblies $refs -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'InstalacaoGuiada.Controles.cs')))
    $pasta=Join-Path ([IO.Path]::GetTempPath()) ('estrato-qa-'+$Sessao)
    if(Test-Path -LiteralPath $pasta){throw 'Área de teste já existe.'}
    $null=New-Item -ItemType Directory -Path $pasta
    if(!(Test-Path -LiteralPath 'C:\Entradas\controle-fornecedor')){
        Copy-Item -LiteralPath 'C:\Entradas\instalador','C:\Entradas\docs' -Destination $pasta -Recurse
    }
    $exe=Join-Path $pasta '7z2606-x64.exe'
    if(!(Test-Path -LiteralPath 'C:\Entradas\painel-sem-sessao')){
        Copy-Item -LiteralPath 'C:\Entradas\7z2606-x64.exe' -Destination $exe
    }
    $destino=Join-Path $env:ProgramFiles '7-Zip'
    $uninstallKey='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip'
    Confere 'pastaEEntradaAusentesAntes' (!(Test-Path -LiteralPath $destino) -and !(Test-Path -LiteralPath $uninstallKey))
    if(Test-Path -LiteralPath 'C:\Entradas\painel-sem-sessao'){
        $resultado.caso='Desinstalador do Windows sem sessão no DatFrag'
        TestarPainelSemSessao
    }elseif(Test-Path -LiteralPath 'C:\Entradas\controle-fornecedor'){
        $resultado.caso='Fabricante independente, sem captura do DatFrag'
        TestarFornecedor
    }else{
        $resultado.caso='DatFrag guiado'
        TestarDatFrag
    }
    $resultado.aprovado=$true
}catch{
    $resultado.erro=$_.Exception.GetBaseException().Message
    $resultado.linha=$_.InvocationInfo.ScriptLineNumber
    if($destino -and $uninstallKey){
        $resultado.executavelPresenteAoEncerrar=Test-Path -LiteralPath (Join-Path $destino '7z.exe')
        $resultado.entradaPresenteAoEncerrar=Test-Path -LiteralPath $uninstallKey
    }
    if('ControlesGuiados' -as [type]){
        $resultado.janelas=@([ControlesGuiados]::JanelasNativas()|Where-Object {$_ -notmatch ' \(oculta\) '}|Select-Object -First 12)
    }
    $resultado.areasDoColetor=@(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'estrato-*' | Where-Object Name -NotLike 'estrato-qa-*' | ForEach-Object {
        [pscustomobject]@{nome=$_.Name;itens=@(Get-ChildItem -LiteralPath $_.FullName -Force | Select-Object -First 15 -Expand Name)}
    })
    # Windows publishes the enforcement events asynchronously after CreateProcess fails.
    $filtro=@{LogName='Microsoft-Windows-CodeIntegrity/Operational';Id=3077}
    $eventos=@(Get-WinEvent -FilterHashtable $filtro -MaxEvents 8 -ErrorAction SilentlyContinue)
    if(!$eventos.Count -and $resultado.erro -match 'Controle de Aplicativo|Application Control'){
        Start-Sleep -Seconds 4
        $eventos=@(Get-WinEvent -FilterHashtable $filtro -MaxEvents 8 -ErrorAction SilentlyContinue)
    }
    $resultado.controleDeAplicativos=@($eventos | ForEach-Object {
        $evento=[xml]$_.ToXml()
        $campos=@{};foreach($d in $evento.Event.EventData.Data){$campos[$d.Name]=$d.InnerText}
        $arquivo=if($campos.ContainsKey('File Name')){$campos['File Name']}else{$campos['FileName']}
        $processo=if($campos.ContainsKey('Process Name')){$campos['Process Name']}else{$campos['ProcessName']}
        [pscustomobject]@{evento=$_.Id;arquivo=$arquivo;processo=$processo;status=$campos['Status'];politica=$campos['PolicyName']}
    })
}
$saida=ConvertTo-Json $resultado -Depth 6
[IO.File]::WriteAllText('C:\Saidas\final.tmp',$saida,[Text.UTF8Encoding]::new($true))
[IO.File]::Move('C:\Saidas\final.tmp','C:\Saidas\resultado.json')
