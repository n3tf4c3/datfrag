#requires -Version 5.1
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateSet('Capturar','Limpar')][string]$Etapa,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$Identificador,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{32}$')][string]$SessaoSandbox
)
$ErrorActionPreference='Stop'
$pasta=Join-Path ([IO.Path]::GetTempPath()) ('estrato-qa-'+$Identificador)
$area=Join-Path 'R:\' ('estrato-qa-'+$Identificador)
$instalado=Join-Path ([IO.Path]::GetTempPath()) ('DatFragQA-'+$Identificador)
$registro='HKLM:\SOFTWARE\EstratoQa'+$Identificador
$exe=Join-Path $PSHOME 'powershell.exe'
if([Diagnostics.Process]::GetCurrentProcess().SessionId -le 0 -or $PSScriptRoot -ne 'C:\Entradas' -or
    (Get-CimInstance Win32_ComputerSystem).Model -notmatch 'Virtual' -or
    !(Test-Path -LiteralPath (Join-Path $PSScriptRoot ('sandbox-registro-'+$SessaoSandbox))) -or
    [IO.DriveInfo]::new('R').VolumeLabel -ne 'EstratoQA' -or
    [IO.File]::ReadAllText((Join-Path $area 'criado-pelo-teste.txt')) -cne $Identificador){
    throw 'A prova requer o convidado e o volume descartáveis preparados por Automatico.Sandbox.ps1.'
}
$prova=[ordered]@{aprovado=$false;verificacoes=[ordered]@{}}
function Verificar([string]$nome,[bool]$valor){
    $prova.verificacoes[$nome]=$valor
    if(!$valor){throw ('Verificação reprovada: '+$nome)}
}
function PaginaIgual([string]$nome,[byte]$valor){
    $bytes=[IO.File]::ReadAllBytes((Join-Path $area $nome))
    return $bytes.Length -eq 4096 -and [Array]::TrueForAll([byte[]]$bytes,[Predicate[byte]]{param($b) $b -eq $valor})
}
function BotaoUnico($container,[string]$texto){
    $encontrados=@($container.Controls | Where-Object {$_.Text -eq $texto -and $_ -is [Windows.Forms.Button]})
    if($encontrados.Count -ne 1){throw ('Botão não encontrado: '+$texto)}
    return $encontrados[0]
}
try{
    if($Etapa -eq 'Limpar'){
        . (Join-Path $pasta 'instalador\Assistente.ps1')
        # MessageBox.Show inicia outro loop de mensagens. O timer lê os diálogos da
        # janela do teste e aciona os mesmos botões que uma pessoa usaria.
        Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
public sealed class DialogosDeTeste : IDisposable {
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("kernel32")] static extern uint GetCurrentProcessId();
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p,IntPtr after,string cls,string text);
    [DllImport("user32")] static extern IntPtr GetDlgItem(IntPtr h,int id);
    [DllImport("user32")] static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32")] static extern IntPtr GetWindow(IntPtr h,int which);
    [DllImport("user32")] static extern bool PostMessage(IntPtr h,uint msg,IntPtr wp,IntPtr lp);
    readonly Timer timer;
    readonly IntPtr owner;
    readonly string nome;
    public volatile bool Aceitar=false;
    int ativo;
    public int Sim=0, Nao=0;
    public readonly List<string> Avisos=new List<string>();
    public DialogosDeTeste(IntPtr form,string arquivo) {
        owner=form;nome=arquivo;timer=new Timer(Ler,null,100,150);
    }
    string Texto(IntPtr h){var s=new StringBuilder(4096);GetWindowText(h,s,s.Capacity);return s.ToString();}
    void Ler(object state){
        if(Interlocked.Exchange(ref ativo,1)!=0)return;
        try{
        var h=IntPtr.Zero;
        while((h=FindWindowEx(IntPtr.Zero,h,"#32770",null))!=IntPtr.Zero){
        uint pid;GetWindowThreadProcessId(h,out pid);
        if(pid!=GetCurrentProcessId() || !IsWindowVisible(h) || GetWindow(h,4)!=owner) continue;
        string titulo=Texto(h),mensagem="";
        IntPtr item=IntPtr.Zero;
        while((item=FindWindowEx(h,item,"Static",null))!=IntPtr.Zero) mensagem+=Texto(item);
        int id;
        if(titulo=="Confirmar no DatFrag"){
            id=(Aceitar && mensagem.IndexOf(nome,StringComparison.OrdinalIgnoreCase)>=0)?6:7;
            if(id==6) Sim++; else Nao++;
        }else if(titulo=="DatFrag"){
            var ok=FindWindowEx(h,IntPtr.Zero,"Button","OK");
            if(ok==IntPtr.Zero)continue;
            id=GetDlgCtrlID(ok);Avisos.Add(mensagem);
        }else continue;
        var botao=GetDlgItem(h,id);
        if(botao!=IntPtr.Zero) PostMessage(h,0x111,(IntPtr)id,botao);
        }
        }finally{Interlocked.Exchange(ref ativo,0);}
    }
    public void Dispose(){timer.Dispose();}
}
'@
        $form.Show()
        [Windows.Forms.Application]::DoEvents()
        $dialogos=[DialogosDeTeste]::new($form.Handle,[IO.Path]::GetFileNameWithoutExtension($exe))
    }else{. (Join-Path $pasta 'instalador\Sessao.ps1')}
    if($Etapa -eq 'Capturar'){
        Verificar 'novaPastaAusenteAntes' (!(Test-Path -LiteralPath $instalado))
        $argumentos='-NoProfile -NonInteractive -File "C:\Entradas\Falha.Instalador.ps1" -Identificador '+$Identificador+' -Papel pai -PastaNova'
        $catalogo=New-EstratoInstallation -Installer $exe -Arguments $argumentos -Procmon (Join-Path $pasta 'Procmon64.exe') -AcceptProcmonLicense
        $prova.sessao=$catalogo.Id
        $prova.saida=$catalogo.ExitCode
        $prova.processos=@($catalogo.Processos|Select-Object pid,pidPai,imagem)
        $prova.diferencas=@($catalogo.Mudancas).Count
        $prova.cobertura=$catalogo.CoberturaArquivos
        $prova.volumesVss=@($catalogo.VolumesVSS)
        $prova.bloqueiosDaFixture=@($catalogo.Atividade|Where-Object {$_.motivo -and $_.caminho -like ('*'+$Identificador+'*')}|Group-Object motivo|Select-Object Name,Count)
        $prova.ioDoSistema=@($catalogo.Atividade|Where-Object {$_.ioSistema -and $_.caminho -like ('*'+$Identificador+'*')}|Select-Object caminho,ioSistema,conflito,motivo,observacao)
        Verificar 'codigo23ComCatalogoIntegro' ($catalogo.ExitCode -eq 23 -and $catalogo.Integra -and $catalogo.Modo -eq 'Automatico')
        $powershells=@($prova.processos|Where-Object {[IO.Path]::GetFileName($_.imagem) -eq 'powershell.exe'})
        Verificar 'paiEFilho' ($powershells.Count -eq 2 -and @($powershells|Where-Object pidPai -in $powershells.pid).Count -eq 1)
        foreach($quem in 'pai','filho'){
            Verificar ($quem+'InstalouArquivo') ([IO.File]::Exists((Join-Path $instalado ($quem+'-novo'))))
            Verificar ($quem+'DeixouResiduos') ((PaginaIgual ($quem+'-novo') 71) -and (PaginaIgual ($quem+'-alterado') 72) -and !(Test-Path -LiteralPath (Join-Path $area ($quem+'-apagado'))) -and
                (Get-ItemPropertyValue -LiteralPath $registro -Name ($quem+'-novo')) -eq 'criado')
        }
    }else{
        $anterior=Get-Content -LiteralPath (Join-Path $pasta 'Capturar.json') -Encoding UTF8 -Raw | ConvertFrom-Json
        if(!$anterior.aprovado){throw 'A instalação monitorada precisa estar concluída.'}
        $entrada=@($combo.Items|Where-Object Id -eq $anterior.sessao)
        Verificar 'sessaoListadaEmNovoAssistente' ($entrada.Count -eq 1 -and !$script:sessaoEstratoAberta)
        $prova.rotuloLista=$entrada[0].Rotulo
        $tabs.SelectedTab=$review
        $combo.SelectedItem=$entrada[0]
        (BotaoUnico $top 'Abrir sessão').PerformClick()
        $catalogo=$script:sessaoEstratoAberta
        Verificar 'mesmaSessaoReaberta' ($catalogo.Integra -and $catalogo.Id -eq $anterior.sessao -and $catalogo.ExitCode -eq 23)
        $prova.rotulo=$info.Text
        Verificar 'rotuloDeFalha' ($info.Text -match '23' -and $info.Text -match 'falha')
        $alvos=@($catalogo.Mudancas | Where-Object Eligible)
        $prova.elegiveis=@($alvos | Select-Object Kind,Path,Name,Action)
        # Só o diretório e os valores exclusivos desta fixture podem ser revertidos.
        $alvosEsperados=@('posterior','removido-antes')
        foreach($quem in 'pai','filho'){foreach($acao in 'novo','alterado','apagado'){$alvosEsperados+=($quem+'-'+$acao)}}
        $registroCanonico='HKLM64\SOFTWARE\EstratoQa'+$Identificador
        $seguros=@(foreach($objeto in $alvos){
            $arquivoPermitido=$objeto.Kind -eq 'File' -and [IO.Path]::GetDirectoryName($objeto.Path) -eq $area -and [IO.Path]::GetFileName($objeto.Path) -in $alvosEsperados
            $valorPermitido=$objeto.Kind -eq 'RegistryValue' -and $objeto.Path -eq $registroCanonico -and $objeto.Name -in $alvosEsperados
            $novoPermitido=$objeto.Kind -eq 'File' -and [IO.Path]::GetDirectoryName($objeto.Path) -eq $instalado -and [IO.Path]::GetFileName($objeto.Path) -in 'pai-novo','filho-novo','pai-marca','filho-marca','pai-config.txt','filho-config.txt','posterior'
            if($arquivoPermitido -or $valorPermitido -or $novoPermitido){$objeto}
        })
        Verificar 'gradeAntesDepois' (@($grid.Rows|Where-Object {$_.Tag -and $_.Cells[5].Value -and $_.Cells[6].Value}).Count -ge $seguros.Count)
        Verificar 'itensDaFixtureReversiveis' ($seguros.Count -gt 0)
        $novos=@($seguros|Where-Object {$_.Kind -eq 'File' -and [IO.Path]::GetDirectoryName($_.Path) -eq $instalado})
        foreach($quem in 'pai','filho'){Verificar ($quem+'CriouArquivoReversivel') (@($novos|Where-Object {[IO.Path]::GetFileName($_.Path) -in ($quem+'-novo'),($quem+'-marca'),($quem+'-config.txt')}).Count -gt 0)}
        $prova.arquivosNovosAntesDeLimpar=@($novos|ForEach-Object {[pscustomobject]@{nome=[IO.Path]::GetFileName($_.Path);bytes=[IO.FileInfo]::new($_.Path).Length}})
        $temVss=($catalogo.VolumesVSS -contains 'R:\')
        $prova.vssNoVolumeDaProva=$temVss
        if($alvos.Count -eq $seguros.Count){
            $prova.botao='Limpar pelo histórico'
        }else{
            $prova.botao='Desfazer selecionados'
            $grid.ClearSelection()
            foreach($linha in $grid.Rows){if($linha.Tag -in $seguros.Id){$linha.Selected=$true}}
        }
        [IO.File]::WriteAllBytes((Join-Path $area 'posterior'),[byte[]](,111*4096))
        $posteriorNovo=Join-Path $instalado 'posterior'
        [IO.File]::WriteAllText($posteriorNovo,'edição após a captura')
        $vizinhoNovo=Join-Path $instalado 'vizinho-posterior'
        [IO.File]::WriteAllText($vizinhoNovo,'outro programa')
        Set-ItemProperty -LiteralPath $registro -Name posterior -Value 111
        Remove-ItemProperty -LiteralPath $registro -Name 'removido-antes'
        $limpar=BotaoUnico $bottom $prova.botao
        $limpar.PerformClick()
        Verificar 'cancelarPreserva' ($dialogos.Nao -eq 1 -and (PaginaIgual 'pai-novo' 71) -and (Get-ItemPropertyValue -LiteralPath $registro -Name 'filho-novo') -eq 'criado')
        $dialogos.Aceitar=$true
        $limpar.PerformClick()
        $prova.avisos=@($dialogos.Avisos.ToArray())
        Verificar 'confirmacaoAceita' ($dialogos.Sim -eq 1 -and $dialogos.Avisos.Count -ge 1)
        foreach($quem in 'pai','filho'){
            foreach($item in $novos|Where-Object {[IO.Path]::GetFileName($_.Path) -in ($quem+'-novo'),($quem+'-marca'),($quem+'-config.txt')}){
                Verificar ([IO.Path]::GetFileName($item.Path)+'Removido') (!(Test-Path -LiteralPath $item.Path))
            }
            if($temVss){
                Verificar ($quem+'ArquivoCriadoRemovido') (!(Test-Path -LiteralPath (Join-Path $area ($quem+'-novo'))))
                Verificar ($quem+'ArquivoAlteradoRestaurado') (PaginaIgual ($quem+'-alterado') 41)
                Verificar ($quem+'ArquivoApagadoRestaurado') (PaginaIgual ($quem+'-apagado') 42)
            }else{
                foreach($nome in ($quem+'-alterado'),($quem+'-apagado')){
                    $caminho=Join-Path $area $nome
                    Verificar ($nome+'SemAutorizacao') (!@($seguros|Where-Object Path -eq $caminho).Count -and @($catalogo.Atividade|Where-Object {$_.caminho -eq $caminho -and $_.motivo}).Count -gt 0)
                }
                Verificar ($quem+'ArquivoAlteradoPermaneceSemPreImagem') (PaginaIgual ($quem+'-alterado') 72)
                Verificar ($quem+'ArquivoContinuaApagadoSemPreImagem') (!(Test-Path -LiteralPath (Join-Path $area ($quem+'-apagado'))))
            }
            $chave=Get-Item -LiteralPath $registro
            try{
                Verificar ($quem+'ValorCriadoRemovido') ($null -eq $chave.GetValue(($quem+'-novo')))
                Verificar ($quem+'ValorAlteradoRestaurado') ($chave.GetValue(($quem+'-alterado')) -eq 41 -and $chave.GetValueKind(($quem+'-alterado')) -eq 'DWord')
                Verificar ($quem+'ValorApagadoRestaurado') ([Convert]::ToBase64String($chave.GetValue(($quem+'-apagado'))) -ceq 'CBP9AQ==' -and $chave.GetValueKind(($quem+'-apagado')) -eq 'Binary')
            }finally{$chave.Dispose()}
        }
        Verificar 'edicoesPosterioresPreservadas' ((PaginaIgual 'posterior' 111) -and (Get-ItemPropertyValue -LiteralPath $registro -Name posterior) -eq 111)
        Verificar 'edicaoEVizinhoNaPastaInstaladaPreservados' ([IO.File]::ReadAllText($posteriorNovo) -ceq 'edição após a captura' -and [IO.File]::ReadAllText($vizinhoNovo) -ceq 'outro programa')
        Verificar 'vizinhosPreservados' ((PaginaIgual 'vizinho' 51) -and (Get-ItemPropertyValue -LiteralPath $registro -Name vizinho) -eq 51)
        $reaberto=Get-EstratoInstallation -Id $anterior.sessao
        $ioReaberto=@($reaberto.Atividade|Where-Object {$_.ioSistema -and $_.caminho -like ('*'+$Identificador+'*')}|Select-Object caminho,ioSistema,conflito,motivo,observacao)
        Verificar 'diagnosticoDoSistemaPreservado' ((ConvertTo-Json -InputObject $ioReaberto -Compress) -ceq (ConvertTo-Json -InputObject @($anterior.ioDoSistema) -Compress))
        $prova.revertidos=@($reaberto.Resultados.Values|Where-Object {$_ -like 'Applied*'}).Count
        $prova.bloqueados=@($reaberto.Resultados.Values|Where-Object {$_ -like 'Blocked*'}).Count
        $prova.jaAusentes=@($reaberto.Resultados.Values|Where-Object {$_ -like 'AlreadyAbsent*'}).Count
        $esperados=@($seguros|Where-Object {$_.Name -ne 'posterior' -and $_.Name -ne 'removido-antes' -and [IO.Path]::GetFileName($_.Path) -ne 'posterior'}).Count
        $conflitos=@($seguros|Where-Object {$_.Name -eq 'posterior' -or [IO.Path]::GetFileName($_.Path) -eq 'posterior'}).Count
        Verificar 'resultadoPersistido' ($prova.revertidos -eq $esperados -and $prova.bloqueados -eq $conflitos -and $prova.jaAusentes -eq 1)
        Verificar 'sessaoDecifradaLocalmente' ($reaberto.CofreLocal -and !$reaberto.BackupAge)
        $arquivoLocal=(Resolve-Path -LiteralPath (Join-Path (Get-EstratoLocalVaultDirectory) ($anterior.sessao+'.dpapi'))).Path
        if(!$arquivoLocal.StartsWith(($pasta+'\'),[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($arquivoLocal) -cne ($anterior.sessao+'.dpapi')){throw 'O cofre de teste precisa estar na cópia temporária do convidado.'}
        $bytesOriginais=[IO.File]::ReadAllBytes($arquivoLocal)
        $adulterado=[byte[]]$bytesOriginais.Clone()
        $adulterado[$adulterado.Length-1]=$adulterado[$adulterado.Length-1] -bxor 1
        try{
            [IO.File]::WriteAllBytes($arquivoLocal,$adulterado)
            $recusa=$null
            try{$null=Get-EstratoInstallation -Id $anterior.sessao}catch{$recusa=$_.Exception.GetBaseException().Message}
            Verificar 'cofreAdulteradoRecusado' ($recusa -match 'hash de integridade')
        }finally{[IO.File]::WriteAllBytes($arquivoLocal,$bytesOriginais)}
        Verificar 'cofreReabertoAposRepor' ((Get-EstratoInstallation -Id $anterior.sessao).Id -eq $anterior.sessao)
    }
    $prova.aprovado=$true
}catch{
    $prova.erro=$_.Exception.GetBaseException().Message
    $prova.local=$_.ScriptStackTrace
    if($dialogos){$prova.avisos=@($dialogos.Avisos.ToArray())}
    $prova.controleDeAplicativo=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-CodeIntegrity/Operational';Id=@(3077,3033);StartTime=[datetime]::Now.AddMinutes(-8)} -MaxEvents 6 -ErrorAction SilentlyContinue | ForEach-Object {
        [pscustomobject]@{id=$_.Id;hora=$_.TimeCreated.ToString('o');mensagem=$_.Message}
    })
}finally{
    if($dialogos){$dialogos.Dispose()}
    if($form){$form.Close();$form.Dispose()}
}
[IO.File]::WriteAllText((Join-Path $pasta ($Etapa+'.json')),($prova|ConvertTo-Json -Depth 7),[Text.Encoding]::UTF8)
if(!$prova.aprovado){exit 7}
