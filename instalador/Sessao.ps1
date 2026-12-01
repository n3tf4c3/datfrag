#requires -Version 5.1
. (Join-Path $PSScriptRoot 'Cofre.ps1')
. (Join-Path $PSScriptRoot 'Evidencia.ps1')
. (Join-Path $PSScriptRoot 'Estados.ps1')

function Enable-EstratoApprovedAudit {
    $audit=Join-Path ([Environment]::SystemDirectory) 'auditpol.exe'
    # Preserve failure auditing and all existing SACL entries.
    foreach($category in '{0CCE921E-69AE-11D9-BED3-505054503030}','{0CCE922F-69AE-11D9-BED3-505054503030}'){
        & $audit /set ("/subcategory:"+$category) /success:enable | Out-Null
        if($LASTEXITCODE){throw 'Falha ao habilitar a auditoria do Registro.'}
    }
    $sid=[Security.Principal.SecurityIdentifier]::new('S-1-1-0')
    $rule=[Security.AccessControl.RegistryAuditRule]::new($sid,'SetValue,Delete,ChangePermissions,TakeOwnership','None','None','Success')
    $probe=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\DatFrag\ApprovedAudit')
    $probe.Dispose()
    foreach($sub in 'SOFTWARE\DatFrag\ApprovedAudit','SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved','SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved'){
        $path="Registry::HKEY_LOCAL_MACHINE\$sub"
        $acl=Get-Acl -Path $path -Audit -ErrorAction Stop
        $existing=@($acl.GetAuditRules($true,$true,$sid.GetType()) | Where-Object {
            $_.IdentityReference -eq $sid -and ($_.AuditFlags -band 1) -and
            ($_.RegistryRights -band $rule.RegistryRights) -eq $rule.RegistryRights -and
            !($_.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)
        })
        if(!$existing.Count){
            $acl.AddAuditRule($rule)
            Set-Acl -Path $path -AclObject $acl -ErrorAction Stop
        }
    }
}

function Enable-EstratoApprovedBootRecorder([string]$Temp) {
    $root=[Estrato.Reversao.ApprovedTrace]::ApprovedRecorderDirectory()
    $taskName='DatFrag-Approved-Recorder'
    $files=@('EstadosNativos.cs','RegistroAuto.cs','ArquivosAuto.cs','ApprovedTrace.cs','ApprovedBoot.cs','ApprovedRecorder.cs' | ForEach-Object {Join-Path $PSScriptRoot $_})
    $revision=[Estrato.Reversao.Native]::Digest(((Get-FileHash -LiteralPath $files -Algorithm SHA256).Hash -join ':'))
    $exe=Join-Path $root ("Recorder-"+$revision+".exe")
    if([IO.File]::Exists($exe) -and ([IO.File]::GetAttributes($exe) -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Executável de rastreamento redirecionado.'
    }
    if(![IO.File]::Exists($exe)){
        $provider=[Microsoft.CSharp.CSharpCodeProvider]::new()
        $compiler=[CodeDom.Compiler.CompilerParameters]::new()
        $compiler.GenerateExecutable=$true
        $compiler.OutputAssembly=Join-Path $Temp 'ApprovedRecorder.exe'
        $compiler.TempFiles=[CodeDom.Compiler.TempFileCollection]::new($Temp,$false)
        $compiler.CompilerOptions='/platform:x64'
        $compiler.ReferencedAssemblies.AddRange([string[]]@('System.dll','System.Core.dll','System.Xml.dll'))
        try{
            $result=$provider.CompileAssemblyFromFile($compiler,[string[]]$files)
            if($result.Errors.HasErrors){throw ('Compilação do rastreador de Approved falhou. '+($result.Errors -join ' / '))}
            [IO.File]::Copy($compiler.OutputAssembly,$exe,$false)
        }finally{
            $provider.Dispose()
            $compiler.TempFiles.Delete()
            [IO.File]::Delete($compiler.OutputAssembly)
        }
    }
    $existing=Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
    if($existing -and $existing.State -ne 'Disabled' -and $existing.Actions.Count -eq 1 -and
       $existing.Actions[0].Execute -eq $exe -and !$existing.Actions[0].Arguments){return}
    $action=New-ScheduledTaskAction -Execute $exe -WorkingDirectory $root
    $trigger=New-ScheduledTaskTrigger -AtStartup
    $principal=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::FromMinutes(1))
    Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

function Get-EstratoProcmon([string]$Caminho) {
    $p=(Get-Item -LiteralPath $Caminho -ErrorAction Stop).FullName
    if([IO.Path]::GetFileName($p) -ne 'Procmon64.exe'){throw 'Selecione o Procmon64.exe oficial da Microsoft Sysinternals.'}
    if((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne 'AA0B10E936FEEA464348695F8A85A2DCAFD2CB3DABD1D47D8A57E7594783B27B'){
        throw 'A versão validada no DatFrag é a 4.13 x64 do Process Monitor. O hash do executável selecionado é diferente.'
    }
    return $p
}

function Invoke-EstratoProcmon([string]$Exe,[string]$ArgsLine,[int]$TimeoutSec,[scriptblock]$Vigia) {
    # $Vigia roda a cada segundo enquanto o processo não termina. Um texto devolvido encerra o processo
    # e vira a mensagem da exceção.
    $pi=[Diagnostics.ProcessStartInfo]::new($Exe,$ArgsLine)
    $pi.UseShellExecute=$false
    $p=[Diagnostics.Process]::Start($pi)
    try {
        $relogio=[Diagnostics.Stopwatch]::StartNew()
        $motivo=$null;$esgotou=$false
        while(-not $p.WaitForExit(1000)){
            if($relogio.Elapsed.TotalSeconds -ge $TimeoutSec){$esgotou=$true;break}
            if($Vigia){$motivo=[string](& $Vigia);if($motivo){break}}
        }
        if($esgotou -or $motivo){
            # Uma instância que continua aberta prende o trace e impede a limpeza da área temporária.
            try{$p.Kill()}catch{Write-Verbose $_.Exception.Message}
            $encerrado=$p.WaitForExit(30000)
            if($esgotou){
                if(-not $encerrado){throw "O Process Monitor excedeu o tempo de espera ($TimeoutSec s) e não pôde ser encerrado."}
                throw "O Process Monitor excedeu o tempo de espera ($TimeoutSec s) e foi encerrado."
            }
            if(-not $encerrado){throw ($motivo+' O Process Monitor não pôde ser encerrado.')}
            throw $motivo
        }
        if($p.ExitCode -ne 0){throw "Process Monitor retornou $($p.ExitCode)."}
    }finally{$p.Dispose()}
}

function Get-EstratoConversionTimeout([long]$Bytes) {
    # A conversão do PML em XML cresce com o trace: 240 s de base e 1 s por MiB, até 2 horas.
    $segundos=240+[Math]::Ceiling([Math]::Max([long]0,$Bytes)/1MB)
    return [int][Math]::Min(7200,$segundos)
}

function Get-EstratoProcmonArguments {
    # A captura e a conversão carregam a mesma configuração do DatFrag (New-EstratoProcmonConfig):
    # a captura descarta as operações que o leitor ignora, e a conversão reaplica o filtro antes de salvar o XML.
    param(
        [Parameter(Mandatory)][ValidateSet('Captura','Conversao')][string]$Etapa,
        [Parameter(Mandatory)][string]$Config,[Parameter(Mandatory)][string]$Pml,[string]$Xml,[switch]$AceitarLicenca
    )
    if($Etapa -eq 'Captura'){
        $linha='/Quiet /Minimized /LoadConfig "'+$Config+'" /BackingFile "'+$Pml+'"'
        if($AceitarLicenca){$linha='/AcceptEula '+$linha}
        return $linha
    }
    if(!$Xml){throw 'A conversão precisa do caminho do XML.'}
    return '/Quiet /LoadConfig "'+$Config+'" /OpenLog "'+$Pml+'" /SaveApplyFilter /SaveAs "'+$Xml+'"'
}

function Start-EstratoProcmonCapture([string]$Exe,[string]$ArgsLine) {
    return [Diagnostics.Process]::Start([Diagnostics.ProcessStartInfo]::new($Exe,$ArgsLine))
}

function Get-EstratoTraceLimits {
    # Aviso e teto valem para a soma dos eventos*.pml; o piso, para o espaço livre do volume da área temporária.
    # Com o filtro na captura, o XML ficou entre 0,85 e 1 vez o PML (qa/trace-filtrado.md): acima de cerca de
    # 1,1 GiB de PML, o XML já passa do limite de leitura. O teto deixa o dobro de margem.
    [pscustomobject]@{AvisoBytes=[long]512MB;TetoBytes=[long]2GB;PisoLivreBytes=[long]4GB}
}

function Format-EstratoBytes([long]$Bytes) {
    if($Bytes -ge 1GB){return ('{0:N1} GiB' -f ($Bytes/1GB))}
    return ('{0:N0} MiB' -f [Math]::Ceiling($Bytes/1MB))
}

function Measure-EstratoTrace([string]$Directory) {
    # O Process Monitor divide o trace em eventos.pml, eventos-1.pml e assim por diante.
    $bytes=[long]0
    foreach($parte in [IO.Directory]::GetFiles($Directory,'eventos*.pml')){$bytes+=([IO.FileInfo]::new($parte)).Length}
    $livre=[IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Directory))).AvailableFreeSpace
    return [pscustomobject]@{TraceBytes=$bytes;LivreBytes=[long]$livre}
}

function Get-EstratoTraceGuard([long]$TraceBytes,[long]$LivreBytes,$Limites) {
    # Continuar, Avisar (uma vez, pela etapa) ou Parar a captura.
    if($LivreBytes -lt $Limites.PisoLivreBytes){
        return [pscustomobject]@{Acao='Parar';Motivo=('O disco da área temporária ficou com {0} livres, abaixo do mínimo de {1}. A captura foi interrompida para proteger o Windows.' -f (Format-EstratoBytes $LivreBytes),(Format-EstratoBytes $Limites.PisoLivreBytes))}
    }
    if($TraceBytes -ge $Limites.TetoBytes){
        return [pscustomobject]@{Acao='Parar';Motivo=('O registro do Process Monitor chegou a {0}, acima do limite de {1}, e não caberia na leitura do DatFrag. A captura foi interrompida.' -f (Format-EstratoBytes $TraceBytes),(Format-EstratoBytes $Limites.TetoBytes))}
    }
    if($TraceBytes -ge $Limites.AvisoBytes){
        return [pscustomobject]@{Acao='Avisar';Motivo=('O registro do Process Monitor já ocupa {0}. Feche os programas abertos pelo instalador para concluir a sessão. Com {1}, a captura será interrompida.' -f (Format-EstratoBytes $TraceBytes),(Format-EstratoBytes $Limites.TetoBytes))}
    }
    return [pscustomobject]@{Acao='Continuar';Motivo=''}
}

function Wait-EstratoTree {
    # Espera a árvore medindo o trace a cada intervalo. Devolve $null ou a decisão que exige parar a captura.
    param([Parameter(Mandatory)]$Tree,[Parameter(Mandatory)][scriptblock]$Medir,[Parameter(Mandatory)]$Limites,[scriptblock]$Avisar,[int]$IntervaloMs=2000)
    $avisado=$false
    while(-not $Tree.AguardarPor($IntervaloMs)){
        $m=& $Medir
        $decisao=Get-EstratoTraceGuard $m.TraceBytes $m.LivreBytes $Limites
        if($decisao.Acao -eq 'Parar'){return $decisao}
        if($decisao.Acao -eq 'Avisar' -and -not $avisado){
            $avisado=$true
            if($Avisar){& $Avisar $decisao.Motivo}
        }
    }
    return $null
}

function Convert-EstratoProcmonTrace {
    # Converte o PML em XML com o filtro do DatFrag. Um XML acima do limite do LeitorXml encerra a conversão
    # e a sessão segue incompleta, com aviso. Um disco abaixo do piso encerra a conversão e a sessão falha.
    param(
        [Parameter(Mandatory)][string]$Exe,[Parameter(Mandatory)][string]$Directory,[Parameter(Mandatory)][string]$Config,
        [Parameter(Mandatory)][string]$Pml,[Parameter(Mandatory)][string]$Xml,[Parameter(Mandatory)]$Limites,
        [scriptblock]$Informar,[long]$MaxXmlBytes=-1
    )
    if($MaxXmlBytes -lt 0){
        if(-not ('Estrato.Captura.LeitorXml' -as [type])){Initialize-EstratoLeitorXml}
        $MaxXmlBytes=[Estrato.Captura.LeitorXml]::MaxBytes
    }
    $medida=Measure-EstratoTrace $Directory
    $tempo=Get-EstratoConversionTimeout $medida.TraceBytes
    if($Informar){& $Informar ('Convertendo o registro do Process Monitor ({0} MB). Pode levar até {1} min.' -f [Math]::Ceiling($medida.TraceBytes/1MB),[Math]::Ceiling($tempo/60))}
    $estado=@{Excedeu=$false}
    # Invoke-EstratoProcmon roda a vigia no escopo dele, abaixo deste: $Xml, $MaxXmlBytes, $Limites e $estado vêm daqui.
    $vigia={
        $tamanho=if([IO.File]::Exists($Xml)){([IO.FileInfo]::new($Xml)).Length}else{[long]0}
        if($tamanho -gt $MaxXmlBytes){
            $estado.Excedeu=$true
            return ('O XML do Process Monitor passou de {0} durante a conversão, acima do limite de leitura. A conversão foi encerrada, e a sessão ficou sem itens aplicáveis.' -f (Format-EstratoBytes $MaxXmlBytes))
        }
        $livre=(Measure-EstratoTrace $Directory).LivreBytes
        if($livre -lt $Limites.PisoLivreBytes){
            return ('O disco da área temporária ficou com {0} livres durante a conversão, abaixo do mínimo de {1}. A conversão foi encerrada para proteger o Windows.' -f (Format-EstratoBytes $livre),(Format-EstratoBytes $Limites.PisoLivreBytes))
        }
    }
    try{
        Invoke-EstratoProcmon $Exe (Get-EstratoProcmonArguments -Etapa Conversao -Config $Config -Pml $Pml -Xml $Xml) $tempo $vigia
    }catch{
        if($estado.Excedeu){return [pscustomobject]@{Concluida=$false;Aviso=$_.Exception.Message}}
        throw
    }
    return [pscustomobject]@{Concluida=$true;Aviso=''}
}

function Save-EstratoProcmonSettings([string]$Chave='Software\Sysinternals\Process Monitor') {
    # O Process Monitor grava em HKCU a configuração que carregou. A sessão devolve ao usuário a configuração anterior.
    $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Chave)
    if(!$k){return [pscustomobject]@{Chave=$Chave;Existia=$false;Valores=@()}}
    try{
        $valores=@(foreach($n in $k.GetValueNames()){
            [pscustomobject]@{Nome=$n;Tipo=$k.GetValueKind($n);Dados=$k.GetValue($n,$null,'DoNotExpandEnvironmentNames')}
        })
        return [pscustomobject]@{Chave=$Chave;Existia=$true;Valores=$valores}
    }finally{$k.Dispose()}
}

function Restore-EstratoProcmonSettings($Anterior) {
    # Valores criados pela sessão saem e os anteriores voltam. A aceitação da licença, pedida pelo usuário, permanece.
    if(!$Anterior){return}
    $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Anterior.Chave,$true)
    if(!$k){
        if(!$Anterior.Existia){return}
        $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($Anterior.Chave)
    }
    try{
        $antes=@{};foreach($v in $Anterior.Valores){$antes[$v.Nome]=$v}
        foreach($n in $k.GetValueNames()){
            if($n -eq 'EulaAccepted' -or $antes.ContainsKey($n)){continue}
            $k.DeleteValue($n,$false)
        }
        foreach($v in $Anterior.Valores){$k.SetValue($v.Nome,$v.Dados,$v.Tipo)}
    }finally{$k.Dispose()}
}

function New-EstratoProcmonConfig {
    # Configuração própria do Process Monitor (.pmc), carregada com /LoadConfig na captura e na conversão.
    # Colunas fixas, sem Sequence (o filtro abre lacunas nela de propósito), modo básico, sem eventos de perfil,
    # descarte dos eventos filtrados e só regras "Operation is <nome>" com exclusão.
    # Formato (engenharia reversa da biblioteca procmon-parser): registros concatenados, inteiros little-endian.
    # Cada registro: u32 tamanho total, u32 0x10, u32 0x10 + bytes do nome, u32 bytes dos dados,
    # nome em UTF-16LE terminado em NUL e os dados.
    [CmdletBinding()]param([Parameter(Mandatory)][string]$Path,[string[]]$Excluir)
    if(-not $PSBoundParameters.ContainsKey('Excluir')){
        if(-not ('Estrato.Captura.LeitorXml' -as [type])){Initialize-EstratoLeitorXml}
        $Excluir=[Estrato.Captura.LeitorXml]::OperacoesIgnoradas()
    }
    $u32={param([long]$v)[BitConverter]::GetBytes([uint32]$v)}
    $registro={
        param([string]$nome,[byte[]]$dados)
        $n=[Text.Encoding]::Unicode.GetBytes($nome+[char]0)
        [byte[]]((& $u32 (16+$n.Length+$dados.Length))+(& $u32 16)+(& $u32 (16+$n.Length))+(& $u32 $dados.Length)+$n+$dados)
    }
    # Time of Day, Process Name, PID, Operation, Path, Result e Detail, os campos do LeitorXml.
    $colunas=@(40078,40053,40054,40055,40071,40056,40057)
    $larguras=@(90,120,60,150,350,110,350)
    $regras=[Collections.Generic.List[byte]]::new()
    $regras.Add(1)
    $regras.AddRange([byte[]](& $u32 $Excluir.Count))
    foreach($op in $Excluir){
        if([string]::IsNullOrEmpty($op)){throw 'Operação vazia no filtro do Process Monitor.'}
        $valor=[Text.Encoding]::Unicode.GetBytes($op+[char]0)
        # Coluna Operation, relação "is", ação Exclude, valor, inteiro derivado (0) e reservado.
        $regras.AddRange([byte[]]((& $u32 40055)+(& $u32 0)+[byte[]]@(0)+(& $u32 $valor.Length)+$valor+(& $u32 0)+(& $u32 0)))
    }
    $bytes=[Collections.Generic.List[byte]]::new()
    $bytes.AddRange([byte[]](& $registro 'Columns' ([byte[]]@(foreach($l in $larguras){[BitConverter]::GetBytes([uint16]$l)}))))
    $bytes.AddRange([byte[]](& $registro 'ColumnCount' (& $u32 $colunas.Count)))
    $bytes.AddRange([byte[]](& $registro 'ColumnMap' ([byte[]]@(foreach($c in $colunas){& $u32 $c}))))
    $bytes.AddRange([byte[]](& $registro 'AdvancedMode' (& $u32 0)))
    $bytes.AddRange([byte[]](& $registro 'Profiling' (& $u32 0)))
    $bytes.AddRange([byte[]](& $registro 'DestructiveFilter' (& $u32 1)))
    $bytes.AddRange([byte[]](& $registro 'FilterRules' $regras.ToArray()))
    [IO.File]::WriteAllBytes($Path,$bytes.ToArray())
    return $Path
}

function Write-EstratoProbe([string]$Directory,[string]$Id,[string]$Label) {
    [IO.File]::WriteAllText((Join-Path $Directory ($Label+'.probe')),$Id,[Text.Encoding]::ASCII)
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Estrato\Sondas\'+$Id)
    try{$key.SetValue($Label,$Id,[Microsoft.Win32.RegistryValueKind]::String)}finally{$key.Dispose()}
}

function Test-EstratoProbes {
    # $true só com as quatro sondas no XML. Um XML que o LeitorXml recusaria ou que não pode ser lido
    # resulta em $false e num aviso próprio, nunca em exceção, para que a sessão seja gravada como incompleta.
    [CmdletBinding()]param([string]$Xml,[string]$Directory,[string]$Id)
    if(-not ('Estrato.Captura.LeitorXml' -as [type])){Initialize-EstratoLeitorXml}
    $limit=[Estrato.Captura.LeitorXml]::MaxBytes
    $bytes=[IO.FileInfo]::new($Xml).Length
    if($bytes -gt $limit){
        Write-Warning ('O XML do Process Monitor tem {0:N0} bytes e excede o limite de leitura de {1} GiB. As sondas de início e fim não foram conferidas e a reversão foi bloqueada.' -f $bytes,($limit/1GB))
        return $false
    }
    $expected=@{}
    foreach($tag in 'inicio','fim'){
        $expected['F'+(Join-Path $Directory ($tag+'.probe'))]=$false
        $expected['R\Software\Estrato\Sondas\'+$Id+'\'+$tag]=$false
    }
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing='Prohibit'
    $settings.XmlResolver=$null
    # Caracteres nunca superam bytes em UTF-8 ou UTF-16: todo arquivo dentro do limite é lido até o fim.
    $settings.MaxCharactersInDocument=$limit
    try{
        $reader=[Xml.XmlReader]::Create($Xml,$settings)
        try{
            while($reader.Read()){
                if($reader.NodeType -ne 'Element' -or $reader.LocalName -ne 'event'){continue}
                $sub=$reader.ReadSubtree()
                try{
                    $doc=[xml]::new();$doc.XmlResolver=$null;$doc.Load($sub)
                    $evt=$doc.DocumentElement
                    $result=[string]$evt.Result
                    if($result -ne 'SUCCESS' -or [string]$evt.PID -ne [string]$PID){continue}
                    $op=[string]$evt.Operation;$path=[string]$evt.Path
                    if($op -eq 'WriteFile' -and $expected.ContainsKey('F'+$path)){$expected['F'+$path]=$true}
                    if($op -eq 'RegSetValue'){
                        foreach($tag in 'inicio','fim'){
                            $suffix='\Software\Estrato\Sondas\'+$Id+'\'+$tag
                            if($path.EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)){$expected['R'+$suffix]=$true}
                        }
                    }
                }finally{$sub.Dispose()}
                if(-not $expected.ContainsValue($false)){return $true}
            }
        }finally{$reader.Dispose()}
    }catch [Xml.XmlException]{
        Write-Warning ('O XML do Process Monitor não pôde ser lido até as sondas de início e fim, e a reversão foi bloqueada. '+$_.Exception.GetBaseException().Message)
        return $false
    }
    return $false
}

function Get-EstratoChangeView($c) {
    # A prévia jamais inclui o conteúdo base64 dos arquivos.
    function Vista($s){
        if($null -eq $s){return 'Ausente'}
        if($s.Kind -eq 'RegistryValue'){
            $types=@{0='REG_NONE';1='REG_SZ';2='REG_EXPAND_SZ';3='REG_BINARY';4='REG_DWORD';7='REG_MULTI_SZ';11='REG_QWORD'}
            $type=$types[[int]$s.Type];if(-not $type){$type='REG_'+$s.Type}
            if($null -ne $s.Data){
                $bytes=[Convert]::FromBase64String($s.Data)
                if($s.Type -in 1,2,7){$v=[Text.Encoding]::Unicode.GetString($bytes).TrimEnd([char]0).Replace([char]0,' ');return ($type+' · '+$v.Substring(0,[Math]::Min(240,$v.Length)))}
                if($s.Type -eq 4 -and $bytes.Length -eq 4){return ($type+' · '+[BitConverter]::ToUInt32($bytes,0))}
                if($s.Type -eq 11 -and $bytes.Length -eq 8){return ($type+' · '+[BitConverter]::ToUInt64($bytes,0))}
            }
            return ($type+' · '+$s.Size+' bytes · SHA-256 '+$s.Hash)
        }
        if($s.Kind -eq 'File'){return ('{0} bytes · SHA-256 {1}' -f $s.Size,$s.Hash)}
        return [string]$s.Fingerprint
    }
    [pscustomobject]@{ Id=$c.Id;Tipo=$c.Kind;Acao=$c.Action;Caminho=$c.Path;Valor=$c.Name;Antes=(Vista $c.Before);Depois=(Vista $c.After);Elegivel=$c.Eligible;Motivo=$c.Reason }
}

function Get-EstratoInstallerOutcome([string]$Nome,$ExitCode) {
    if($null -eq $ExitCode){return 'Resultado do instalador indisponível'}
    $prefixo='Código de saída '+$ExitCode+' · '
    if($ExitCode -eq 0){return ($prefixo+'o instalador informou sucesso')}
    if([IO.Path]::GetExtension($Nome) -eq '.msi'){
        switch($ExitCode){
            1602 {return ($prefixo+'instalação cancelada')}
            1641 {return ($prefixo+'sucesso, reinicialização iniciada')}
            3010 {return ($prefixo+'sucesso, reinicialização necessária')}
            default {return ($prefixo+'o Windows Installer informou erro')}
        }
    }
    return ($prefixo+'possível falha, consulte a mensagem do instalador')
}

function New-EstratoInstallation {
    [CmdletBinding()]param(
        [Parameter(Mandatory)][string]$Installer,
        [string]$Arguments='',
        [Parameter(Mandatory)][string]$Procmon,
        [string[]]$FileRoots=@(),[string[]]$RegistryRoots=@(),
        [string]$BackupDirectory,
        [psobject]$PontoWindows,
        [switch]$AcceptProcmonLicense,
        [scriptblock]$BeforeFinish,
        [scriptblock]$OnStage,
        # Só para QA: limites da proteção de disco no formato de Get-EstratoTraceLimits.
        [psobject]$LimitesTrace
    )
    $ErrorActionPreference='Stop'
    # Existing callbacks that take only the text keep their original contract.
    # The optional second argument marks when the installer process actually starts.
    function InformarEtapa([string]$Texto,[string]$Inicio){
        if($OnStage){& $OnStage $Texto $Inicio | Out-Null}
    }
    Assert-EstratoAdministrator
    if(-not [Environment]::Is64BitProcess){throw 'Use o Windows PowerShell x64.'}
    $automatic=($FileRoots.Count+$RegistryRoots.Count -eq 0)
    if($automatic){. (Join-Path $PSScriptRoot 'Automatico.ps1')}
    InformarEtapa 'Preparando o leitor de eventos do DatFrag.'
    if(-not ('Estrato.Captura.LeitorXml' -as [type])){Initialize-EstratoLeitorXml}
    $exe=Get-EstratoProcmon $Procmon
    $setup=(Get-Item -LiteralPath $Installer -ErrorAction Stop).FullName
    $ext=[IO.Path]::GetExtension($setup)
    if($ext -notin '.exe','.msi'){throw 'Selecione um instalador EXE ou MSI.'}
    $backup=Get-EstratoBackupDirectory $BackupDirectory
    # Uma instância externa nunca pode ser encerrada pelo DatFrag.
    if(Get-Process -Name Procmon,Procmon64,Procmon64a -ErrorAction SilentlyContinue){throw 'Há uma captura do Process Monitor aberta. Finalize-a antes de iniciar uma sessão do Estrato.'}
    $guard=[Threading.Mutex]::new($false,'Global\Estrato.Instalacao.Captura.v1')
    $locked=$false;$temp=$null;$started=$false;$capture=$null;$tree=$null
    $files=$null;$registry=$null;$fence=$null;$pacote=$null;$atalhos=$null;$sondasAtalhos=$null
    $configuracaoProcmon=$null
    $limites=if($LimitesTrace){$LimitesTrace}else{Get-EstratoTraceLimits}
    $id=[guid]::NewGuid().ToString('N')
    try{
        try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'Já existe uma instalação monitorada.'}
        $temp=New-EstratoPrivateTemp
        $livre=(Measure-EstratoTrace $temp).LivreBytes
        if($livre -lt $limites.PisoLivreBytes+$limites.AvisoBytes){
            throw ('O disco da área temporária tem {0} livres. A instalação monitorada precisa de pelo menos {1} para o registro do Process Monitor.' -f (Format-EstratoBytes $livre),(Format-EstratoBytes ($limites.PisoLivreBytes+$limites.AvisoBytes)))
        }
        $watchApproved=$automatic -or @($RegistryRoots | Where-Object {
            (Test-EstratoDentro 'HKLM64\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved' $_) -or
            (Test-EstratoDentro 'HKLM32\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved' $_)
        }).Count
        $durable=$false
        if($watchApproved){
            # The collector's own SACL setup must precede the installer's baseline.
            try{Enable-EstratoApprovedAudit;$durable=$true}catch{Write-Verbose $_.Exception.GetBaseException().Message}
            if($durable){
                try{Enable-EstratoApprovedBootRecorder $temp}catch{Write-Verbose $_.Exception.GetBaseException().Message}
            }
        }
        InformarEtapa 'Iniciando o Process Monitor (Procmon64.exe).'
        $pml=Join-Path $temp 'eventos.pml';$xml=Join-Path $temp 'eventos.xml'
        $pmc=New-EstratoProcmonConfig -Path (Join-Path $temp 'estrato.pmc')
        $filtroProcmon=(Get-FileHash -LiteralPath $pmc -Algorithm SHA256).Hash
        # Toda instância do Process Monitor desta sessão grava a configuração carregada no perfil do usuário.
        $configuracaoProcmon=Save-EstratoProcmonSettings
        # Volumes sem letra (EFI, recuperação) chegam ao trace como caminho de dispositivo.
        $volumesInicio=Get-EstratoVolumes
        $capture=Start-EstratoProcmonCapture $exe (Get-EstratoProcmonArguments -Etapa Captura -Config $pmc -Pml $pml -AceitarLicenca:$AcceptProcmonLicense)
        $started=$true
        Invoke-EstratoProcmon $exe '/WaitForIdle' 25
        if($capture.HasExited -or -not [IO.File]::Exists($pml)){throw 'O Process Monitor não iniciou a captura.'}
        Write-EstratoProbe $temp $id 'inicio'
        InformarEtapa 'Guardando o estado anterior dos volumes e das configurações de aplicativos.'
        if($automatic){
            $files=New-EstratoFileBaseline -SessionId $id
            $registry=New-EstratoRegistryBaseline
            $before=New-EstratoAutomaticState $id
        }else{$before=New-EstratoState -FileRoots $FileRoots -RegistryRoots $RegistryRoots}
        if(@($before.Issues).Count -gt 0){Write-Verbose 'Há cobertura parcial. Os objetos correspondentes serão bloqueados.'}
        $startedAt=[DateTimeOffset]::Now
        $setupHash=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
        if($automatic -and $setupHash -eq $hash7Zip2606){
            try{
                $pacote=[IO.File]::Open($setup,'Open','Read','Read')
                if((Get-FileHash -InputStream $pacote -Algorithm SHA256).Hash -ne $setupHash){throw 'O instalador mudou durante a preparação.'}
            }catch [IO.IOException]{
                # O fluxo habitual continua, sem a referência adicional do pacote.
                if($pacote){$pacote.Dispose()}
                $pacote=$null
            }
        }
        $initial=[pscustomobject]@{
            Versao=1;Id=$id;Nome=[IO.Path]::GetFileName($setup);SHA256=$setupHash;Inicio=$startedAt.ToString('o')
            Fim=$null;ExitCode=$null;Integra=$false;FileRoots=$FileRoots;RegistryRoots=$RegistryRoots
            Processos=@();Modulos=@();Atividade=@();Memoria=$null;Mudancas=@();Antes=$before;PontoWindows=$PontoWindows
            Avisos=@('Fotografia anterior preservada. Falta uma captura final verificada para desfazer itens.')
        }
        if($automatic){
            $initial | Add-Member NoteProperty Modo 'Automatico'
            $initial.Avisos=@('Sessão iniciada. A gravação definitiva dos itens atribuídos depende da conclusão da captura.')
        }
        InformarEtapa 'Protegendo o histórico local anterior à instalação com a conta do Windows.'
        Save-EstratoBundle $initial $backup $temp -Initial
        if($pacote){
            try{$atalhos=[Estrato.Reversao.Native+SevenZipShortcuts]::new($temp)}
            catch{Write-Verbose $_.Exception.GetBaseException().Message}
        }
        if($ext -eq '.msi'){$launcher=Join-Path $env:SystemRoot 'System32\msiexec.exe';$argsLine='/i "'+$setup+'" '+$Arguments}else{$launcher=$setup;$argsLine=$Arguments}
        InformarEtapa ('Abrindo o instalador '+[IO.Path]::GetFileName($setup)+'.') 'Solicitado'
        try{
            $tree=[Estrato.Captura.Arvore]::Iniciar($launcher,$argsLine,[IO.Path]::GetDirectoryName($setup))
        }catch{
            $falhaAoAbrir=$_
            try{
                $key=Get-EstratoVaultKey $id
                try{
                    $key.SetValue('ErroAoAbrir',('Falha na abertura de '+[IO.Path]::GetFileName($setup)+'. '+(Get-EstratoErrorDetail $falhaAoAbrir.Exception)))
                    $key.Flush()
                }finally{$key.Dispose()}
            }catch{Write-Warning ('O histórico não conseguiu guardar o motivo da falha. '+$_.Exception.Message)}
            throw $falhaAoAbrir
        }
        InformarEtapa 'Instalador e processos filhos em acompanhamento. Feche os programas que ele abriu para concluir a sessão.' 'Aberto'
        $rootPid=$tree.Pid;$rootTime=$tree.Inicio
        $parada=Wait-EstratoTree -Tree $tree -Limites $limites -Medir {Measure-EstratoTrace $temp} -Avisar {param($texto) InformarEtapa $texto}
        if($parada){
            # A sessão fica só com a fotografia anterior, para diagnóstico.
            try{Invoke-EstratoProcmon $exe '/Terminate /Quiet' 30}catch{Write-Warning $_.Exception.Message}
            $interrupcao=$parada.Motivo+' Os programas abertos pelo instalador continuam em execução, sem acompanhamento.'
            try{
                $key=Get-EstratoVaultKey $id
                try{$key.SetValue('Interrupcao',$interrupcao);$key.Flush()}finally{$key.Dispose()}
            }catch{Write-Warning ('O histórico não conseguiu guardar o motivo da interrupção. '+$_.Exception.Message)}
            throw $interrupcao
        }
        if($atalhos){$sondasAtalhos=$atalhos.Finish()}
        $code=$tree.Saida;$samples=$tree.Amostras;$peak=$tree.PicoResidente;$priv=$tree.MaxPrivado
        # Preserve the root's exit code even if the post-install capture fails.
        $key=Get-EstratoVaultKey $id
        try{$key.SetValue('SaidaInstalador',$code,[Microsoft.Win32.RegistryValueKind]::DWord)}finally{$key.Dispose()}
        if($BeforeFinish){& $BeforeFinish | Out-Null}
        InformarEtapa 'A árvore terminou. Registrando o estado final.'
        $approvedMarker=$null
        if($watchApproved){
            try{$approvedMarker=[Estrato.Reversao.ApprovedTrace]::Begin($durable)}catch{Write-Verbose $_.Exception.GetBaseException().Message}
        }
        $finalStarted=[DateTime]::UtcNow.ToFileTimeUtc()
        if($automatic){
            $files.FreezeNewBranches()
            $fence=Join-Path $temp 'inventario.probe'
            [IO.File]::WriteAllText($fence,$id,[Text.Encoding]::ASCII)
            Complete-EstratoFileBaseline -Baseline $files
            Complete-EstratoRegistryBaseline -Baseline $registry
        }else{$after=New-EstratoState -FileRoots $FileRoots -RegistryRoots $RegistryRoots -SkipFileContent}
        Write-EstratoProbe $temp $id 'fim'
        # O driver pode entregar o último buffer depois da escrita da sonda.
        Start-Sleep -Seconds 4
        if($capture.HasExited){throw 'A captura terminou antes da fotografia final. Nenhuma reversão autorizada.'}
        Invoke-EstratoProcmon $exe '/Terminate /Quiet' 30
        if(-not $capture.WaitForExit(30000)){throw 'A captura não foi finalizada.'}
        $started=$false
        $volumes=[Estrato.Captura.LeitorXml]::VolumesEstaveis($volumesInicio,(Get-EstratoVolumes))
        $conversao=Convert-EstratoProcmonTrace -Exe $exe -Directory $temp -Config $pmc -Pml $pml -Xml $xml -Limites $limites -Informar {param($texto) InformarEtapa $texto}
        InformarEtapa 'Conferindo autoria e comparando os itens observados.'
        $complete=Test-EstratoProbes $xml $temp $id -WarningVariable probeWarnings -WarningAction SilentlyContinue
        $e=Get-EstratoEvidencia -Xml $xml -RaizPid $rootPid -RaizNome ([IO.Path]::GetFileName($launcher)) -RaizInicio $rootTime -CapturaIntegral:$complete -FimInventario $fence -SondasAtalhos $sondasAtalhos -Volumes $volumes
        if(@($e.processos | Where-Object {$_.fimFileTime -gt $finalStarted}).Count){
            $e.integra=$false
            $e.avisos+=@('Um processo atribuído ainda estava em execução quando a fotografia final começou.')
        }
        if($automatic){
            $msi=$null
            if(@($e.servicoMsi).Count){
                $transacoes=@();$erroLog=''
                try{$transacoes=@(Get-EstratoMsiTransactions $startedAt.UtcDateTime)}catch{$erroLog=$_.Exception.GetBaseException().Message}
                $msi=Resolve-EstratoMsiLink $transacoes $e.processos $e.servicoMsi $erroLog
            }
            $comparison=Get-EstratoAutomaticComparison $e $files $registry $id -Pacote7Zip:($null -ne $pacote -and $code -eq 0) -Atalhos $atalhos -ApprovedMarker $approvedMarker -Msi $msi
            $changes=$comparison.Changes;$authority=$comparison.Authority;$activity=$comparison.Items
            $warnings=@($e.avisos)+@($comparison.Warnings)
        }else{
            $map=if($e.integra){$e.mapa}else{@{}}
            $changes=@(Get-EstratoChanges -Before $before -After $after -Evidence $map)
            $warnings=@($e.avisos)+@($before.Issues)+@($after.Issues)
            $authority=[pscustomobject]@{Id=$before.Id;FileRoots=$before.FileRoots;RegistryRoots=$before.RegistryRoots}
            $activity=@($e.itens)
        }
        if($approvedMarker){$authority | Add-Member NoteProperty ApprovedMarker $approvedMarker}
        if($approvedMarker -and $approvedMarker -notlike 'AB2|*' -and @($changes | Where-Object {$_.Path -like '*\Shell Extensions\Approved'}).Count){
            $warnings+='A auditoria persistente de Approved está indisponível. Esta captura permite revisão de Approved somente no boot atual.'
        }
        if(-not $conversao.Concluida){$warnings+=$conversao.Aviso}
        if(-not $complete){
            $probeMessages=@(foreach($w in $probeWarnings){$w.Message})
            if(!$probeMessages.Count){$probeMessages=@('Eventos de controle de início/fim ausentes no arquivo ou Registro. A reversão foi bloqueada.')}
            $warnings+=$probeMessages
        }
        if($ext -eq '.msi' -and !($automatic -and $comparison.Msi)){$warnings+='Ações executadas por um serviço MSI preexistente podem ficar sem vínculo com a árvore iniciada.'}
        $bundle=[pscustomobject]@{
            Versao=1;Id=$id;Nome=[IO.Path]::GetFileName($setup);SHA256=$setupHash
            Inicio=$startedAt.ToString('o');Fim=[DateTimeOffset]::Now.ToString('o');ExitCode=$code
            Integra=[bool]$e.integra;FileRoots=$FileRoots;RegistryRoots=$RegistryRoots
            Processos=@($e.processos);Modulos=@($e.modulos);Atividade=$activity;PontoWindows=$PontoWindows
            Memoria=[pscustomobject]@{Pid=$rootPid;Amostras=$samples;PeakWorkingSetBytes=$peak;MaiorPrivateBytesObservado=$priv}
            Avisos=$warnings;Antes=$authority;Mudancas=$changes;TraceBytes=(Get-Item -LiteralPath $xml).Length
            FiltroProcmon=$filtroProcmon
        }
        if($automatic){
            $bundle | Add-Member NoteProperty Modo 'Automatico'
            $bundle | Add-Member NoteProperty CoberturaArquivos ([string]$files.Mode)
            $bundle | Add-Member NoteProperty VolumesVSS (@($files.Volumes))
            if($comparison.Msi){$bundle | Add-Member NoteProperty Msi $comparison.Msi}
            Close-EstratoRegistryBaseline -Baseline $registry
            $registry=$null
            Close-EstratoFileBaseline -Baseline $files
            $files=$null
        }
        InformarEtapa 'Cifrando e verificando o histórico local desta instalação.'
        Save-EstratoBundle $bundle $backup $temp
        if($BackupDirectory){
            try{
                $null=Export-EstratoInstallationBackup $id
                $bundle.BackupAge=$true
            }catch{Write-Warning ('Histórico local salvo. Não foi possível exportar a cópia age solicitada. '+$_.Exception.Message)}
        }
        Update-EstratoApprovedView $bundle $temp
        return $bundle
    }finally{
        if($atalhos){$atalhos.Dispose()}
        if($pacote){$pacote.Dispose()}
        if($started -and $capture -and -not $capture.HasExited){try{Invoke-EstratoProcmon $exe '/Terminate /Quiet' 30}catch{Write-Warning $_.Exception.Message}}
        if($registry){Close-EstratoRegistryBaseline -Baseline $registry}
        if($files){Close-EstratoFileBaseline -Baseline $files}
        if($tree){$tree.Dispose()};if($capture){$capture.Dispose()}
        if($configuracaoProcmon){
            try{Restore-EstratoProcmonSettings $configuracaoProcmon}
            catch{Write-Warning ('Não foi possível devolver a configuração anterior do Process Monitor. '+$_.Exception.Message)}
        }
        $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Estrato\Sondas',$true)
        if($k){try{$k.DeleteSubKey($id,$false)}finally{$k.Dispose()}}
        if($locked){$guard.ReleaseMutex()};$guard.Dispose()
        if($temp){
            # Uma falha na limpeza não pode substituir o erro da sessão.
            try{Remove-EstratoPrivateTemp $temp}
            catch{Write-Warning ('Não foi possível apagar a área temporária da sessão ('+$temp+'). Apague-a manualmente. '+$_.Exception.Message)}
        }
    }
}

function Update-EstratoApprovedView($Bundle,[string]$Directory){
    $items=@($Bundle.Mudancas | Where-Object {$_.Eligible -and [Estrato.Reversao.Native]::IsApprovedExtensionList($_.Path)})
    if(!$items.Count){return}
    $errorMessage=$null
    try{$conflicts=[Estrato.Reversao.ApprovedTrace]::Review($Bundle.Antes.ApprovedMarker,[string[]]$items.Path,[string[]]$items.Name,$Directory)}
    catch{$errorMessage=$_.Exception.GetBaseException().Message}
    $key=Get-EstratoVaultKey $Bundle.Id
    try{
        foreach($c in $items){
            if($key.GetValue('Done-'+$c.Id)){continue}
            $entry='ApprovedConflict-'+$c.Id
            $reason=$key.GetValue($entry)
            if(!$reason){
                if($c.Kind -ne 'RegistryValue' -or $c.Action -ne 'Created'){$reason='A revisão de Approved exige um valor criado pela instalação.'}
                elseif($errorMessage){$reason=$errorMessage}
                else{
                    $reason=$conflicts[$c.Path+'|'+$c.Name]
                    if($reason){$key.SetValue($entry,$reason)}
                }
            }
            if($reason){$c.Eligible=$false;$c.Reason=$reason}
        }
    }finally{$key.Dispose()}
}

function Get-EstratoInstallation([string]$Id,[string]$BackupDirectory){
    Assert-EstratoAdministrator
    $dir=New-EstratoPrivateTemp
    try{
        $bundle=Read-EstratoBundle $Id $BackupDirectory $dir
        Update-EstratoApprovedView $bundle $dir
        return $bundle
    }finally{Remove-EstratoPrivateTemp $dir}
}

function Undo-EstratoInstallation {
    [CmdletBinding(DefaultParameterSetName='selection')]param(
        [Parameter(Mandatory)][string]$Id,[string]$BackupDirectory,
        [Parameter(Mandatory,ParameterSetName='selection')][string[]]$ItemIds,
        [Parameter(Mandatory,ParameterSetName='all')][switch]$All
    )
    $ErrorActionPreference='Stop'
    Assert-EstratoAdministrator
    $bundle=Get-EstratoInstallation $Id $BackupDirectory
    if(-not $bundle.Integra){throw 'A sessão não tem evidência suficiente para aplicar a reversão.'}
    $known=@{};foreach($c in $bundle.Mudancas){$known[$c.Id]=$c}
    if(-not $All){foreach($item in $ItemIds){if(-not $known.ContainsKey($item)){throw 'Um dos itens não pertence a esta sessão.'}}}
    $selected=@($bundle.Mudancas | Where-Object {$All -or $ItemIds -contains $_.Id})
    $guard=[Threading.Mutex]::new($false,('Global\Estrato.Reverter.'+$Id))
    $locked=$false;$tmp=$null;$key=$null
    try{
        try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(-not $locked){throw 'Já há uma revisão desta sessão sendo aplicada.'}
        $key=Get-EstratoVaultKey $Id
        $tmp=New-EstratoPrivateTemp
        $journal=Join-Path $tmp 'journal.ndjson'
        $prior=$key.GetValue('Journal')
        if($prior){[IO.File]::WriteAllText($journal,[string]$prior,[Text.UTF8Encoding]::new($false))}
        $selected=@($selected | Sort-Object @{Expression={if($_.Action -eq 'Deleted' -and $_.Kind -in 'RegistryKey','Directory'){0}elseif($_.Action -eq 'Created' -and $_.Kind -in 'RegistryKey','Directory'){2}else{1}}},@{Expression={if($_.Action -eq 'Created'){-$_.Path.Length}else{$_.Path.Length}}})
        foreach($c in $selected){
            if(-not $c.Eligible){[pscustomobject]@{Id=$c.Id;Status='Blocked';Message=$c.Reason};continue}
            $done=$key.GetValue('Done-'+$c.Id)
            if($done){[pscustomobject]@{Id=$c.Id;Status='AlreadyApplied';Message='Item já conferido em uma limpeza anterior. Alterações posteriores são preservadas.'};continue}
            $intent=$key.GetValue('Pending-'+$c.Id)
            if($intent){[pscustomobject]@{Id=$c.Id;Status='Blocked';Message='Interrupção durante uma aplicação anterior. Requer revisão manual.'};continue}
            $key.SetValue('Pending-'+$c.Id,[datetime]::UtcNow.ToString('o'));$key.Flush()
            $result=Undo-EstratoChange -Change $c -State $bundle.Antes -JournalPath $journal
            $key.SetValue(('Result-'+$c.Id),($result.Status+' · '+$result.Message))
            if($result.Status -in 'Applied','Reverted','AlreadyApplied','AlreadyReverted','AlreadyAbsent'){$key.SetValue('Done-'+$c.Id,[datetime]::UtcNow.ToString('o'))}
            $key.DeleteValue('Pending-'+$c.Id,$false);$key.Flush()
            $result
        }
    }finally{
        if($key){$key.Dispose()};if($locked){$guard.ReleaseMutex()};$guard.Dispose()
        if($tmp){Remove-EstratoPrivateTemp $tmp}
    }
}
