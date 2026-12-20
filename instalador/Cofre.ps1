# Persistência das sessões privadas. Apenas o assistente nativo elevado abre o cofre.
function Assert-EstratoAdministrator {
    $p = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Abra o assistente do DatFrag como administrador para capturar uma instalação.' }
}

function New-EstratoPrivateTemp {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('estrato-sessao-' + [guid]::NewGuid().ToString('N'))
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in 'S-1-5-32-544','S-1-5-18') {
        $acct = [Security.Principal.SecurityIdentifier]::new($sid)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($acct,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    [void][IO.Directory]::CreateDirectory($dir,$acl)
    return $dir
}

function Remove-EstratoPrivateTemp([string]$Directory,[int]$EsperaSegundos=15) {
    $d = [IO.Path]::GetFullPath($Directory)
    if ([IO.Path]::GetDirectoryName($d) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($d) -notmatch '^estrato-sessao-[0-9a-f]{32}$') { throw 'Área temporária inesperada.' }
    if (([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Redirecionamento inesperado na área temporária.'}
    # O assistente só cria arquivos neste diretório. Nunca seguir ou remover subdiretórios.
    # Um processo recém-encerrado ou o antivírus podem segurar um arquivo por alguns instantes.
    $limite = [DateTime]::UtcNow.AddSeconds($EsperaSegundos)
    while ($true) {
        try {
            foreach($f in [IO.Directory]::GetFiles($d)){ [IO.File]::Delete($f) }
            [IO.Directory]::Delete($d,$false)
            return
        } catch [IO.IOException],[UnauthorizedAccessException] {
            if ([DateTime]::UtcNow -ge $limite) { throw }
            Start-Sleep -Milliseconds 250
        }
    }
}

function Get-EstratoAge([switch]$Keygen) {
    $name='age.exe';$digest='2821A4ED191DA07372ACD302E5F6FEAE7A7985E285E1417765EBE74025AF45F0'
    if($Keygen){$name='age-keygen.exe';$digest='1549C7049BE32695594BEDD09BBD352A94B6013A9D5C43364F3C6CD7A09AB61C'}
    $file = Join-Path (Join-Path $PSScriptRoot 'bin') $name
    if((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -ne $digest){throw ('A verificação SHA-256 de '+$name+' falhou.')}
    return $file
}

function Get-EstratoErrorDetail([Exception]$Exception) {
    $causa=$Exception.GetBaseException()
    if($causa -is [ComponentModel.Win32Exception]){
        return ($causa.Message+' (Win32 '+$causa.NativeErrorCode+')')
    }
    return $causa.Message
}

function Get-EstratoBackupDirectory([string]$Requested,[switch]$Leitura) {
    # Destino configurável via DATFRAG_BACKUP_DIR; padrão local em %LOCALAPPDATA%\DatFrag\backups.
    $envBackup = if ($env:DATFRAG_BACKUP_DIR) { $env:DATFRAG_BACKUP_DIR.Trim() } else { '' }
    if ($envBackup) {
        if (-not [IO.Path]::IsPathRooted($envBackup)) { throw 'DATFRAG_BACKUP_DIR deve ser um caminho absoluto.' }
        $standard = [IO.Path]::GetFullPath($envBackup).TrimEnd('\')
    } else {
        $standard = [IO.Path]::Combine($env:LOCALAPPDATA,'DatFrag','backups')
    }
    if(-not $Requested){return $standard}
    $path=[IO.Path]::GetFullPath($Requested).TrimEnd('\')
    if($path -eq $standard){return $standard}
    # Leitura opcional de cópias antigas configuradas em DATFRAG_LEGACY_BACKUP_DIRS (separadas por ';').
    $antigos=@()
    if($env:DATFRAG_LEGACY_BACKUP_DIRS){
        foreach($item in ($env:DATFRAG_LEGACY_BACKUP_DIRS -split ';')){
            $trimmed=$item.Trim()
            if($trimmed -and [IO.Path]::IsPathRooted($trimmed)){
                $antigos+=[IO.Path]::GetFullPath($trimmed).TrimEnd('\')
            }
        }
    }
    if($Leitura -and $antigos -contains $path){return $path}
    # O override só aceita áreas descartáveis explicitamente nomeadas em TEMP.
    $tempBase=[IO.Path]::GetTempPath().TrimEnd('\')+'\'
    if (-not $path.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase) -or
        $path.Substring($tempBase.Length) -notmatch '^estrato-(?:qa|lab|teste)-[a-z0-9-]+(?:\\[a-z0-9_.-]+)*$') {
        throw 'O destino do cofre deve ser a pasta de backups do projeto ou uma área de laboratório dedicada em TEMP.'
    }
    return $path
}

function Get-EstratoVaultKey([string]$Id,[switch]$Create,[switch]$ResumeLocal){
    $parsed=[guid]::Empty
    if(-not [guid]::TryParseExact($Id,'N',[ref]$parsed)){throw 'Identificador de sessão inválido.'}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
    try{
        $name='SOFTWARE\Estrato\Instalacoes\'+$sid+'\'+$Id
        if($Create){
            $exists=$base.OpenSubKey($name,$false)
            if($exists){
                $canResume=$ResumeLocal -and $exists.GetValue('AntesLocalParte') -match '^[0-9a-f]{32}$'
                $exists.Dispose()
                if($canResume){return $base.OpenSubKey($name,$true)}
                throw 'Já existe uma sessão com este identificador.'
            }
            $acl=[Security.AccessControl.RegistrySecurity]::new()
            $acl.SetAccessRuleProtection($true,$false)
            foreach($trust in 'S-1-5-32-544','S-1-5-18'){
                $owner=[Security.Principal.SecurityIdentifier]::new($trust)
                $acl.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new($owner,'FullControl','ContainerInherit','None','Allow'))
            }
            return $base.CreateSubKey($name,[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Microsoft.Win32.RegistryOptions]::None,$acl)
        }
        $key=$base.OpenSubKey($name,$true)
        if(-not $key){throw 'Esta sessão não foi criada pelo assistente desta conta nesta máquina.'}
        return $key
    }finally{$base.Dispose()}
}

function Get-EstratoLocalVaultDirectory([switch]$Create) {
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $base=Join-Path (Split-Path -Parent $PSScriptRoot) 'dados-locais'
    $perfil=Join-Path $base $sid.Value
    $cofre=Join-Path $perfil 'instalacoes'
    foreach($dir in $base,$perfil,$cofre){
        if([IO.Directory]::Exists($dir)){
            if(([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'A pasta de histórico local está redirecionada.'}
        }elseif($Create){
            if($dir -eq $base){[void][IO.Directory]::CreateDirectory($dir);continue}
            $acl=[Security.AccessControl.DirectorySecurity]::new()
            $acl.SetAccessRuleProtection($true,$false)
            $principals=@('S-1-5-32-544','S-1-5-18')
            if($dir -eq $perfil){$principals+=@($sid.Value)}
            else{$acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))}
            foreach($trust in $principals){
                $principal=[Security.Principal.SecurityIdentifier]::new($trust)
                $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($principal,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
            }
            [void][IO.Directory]::CreateDirectory($dir,$acl)
        }
    }
    if([IO.Directory]::Exists($cofre)){
        $acl=[IO.Directory]::GetAccessControl($cofre)
        $trusted=@('S-1-5-32-544','S-1-5-18')
        $unexpected=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object {
            $_.AccessControlType -eq 'Allow' -and $_.IdentityReference.Value -notin $trusted
        })
        if(!$acl.AreAccessRulesProtected -or $unexpected.Count -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted){
            throw 'O diretório do histórico requer proprietário e permissões reservados a Administradores e SYSTEM.'
        }
    }
    return $cofre
}

# Each DPAPI packet is bound to the account, session, phase and sequence number.
# The protected registry index authenticates the complete file, including its length.
function Copy-EstratoVaultData([string]$Source,[string]$Destination,[string]$Id,[string]$Phase,[byte[]]$Secret,[switch]$Decrypt,[switch]$SourceHash) {
    if($Secret.Length -ne 32){throw 'A chave adicional do histórico está ausente no índice protegido.'}
    Add-Type -AssemblyName System.Security
    $inputStream=[IO.File]::OpenRead($Source)
    try{
        if($SourceHash){
            $sha=[Security.Cryptography.SHA256]::Create()
            try{$digest=[BitConverter]::ToString($sha.ComputeHash($inputStream)).Replace('-','')}finally{$sha.Dispose()}
            $inputStream.Position=0
        }
        $reader=[IO.BinaryReader]::new($inputStream)
        $out=[IO.FileStream]::new($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{
            $writer=[IO.BinaryWriter]::new($out)
            $index=0
            while($inputStream.Position -lt $inputStream.Length){
                [byte[]]$entropy=$Secret+[Text.Encoding]::UTF8.GetBytes(('DatFrag/local/v1/'+$Id+'/'+$Phase+'/'+$index))
                if($Decrypt){
                    $length=$reader.ReadInt32()
                    if($length -lt 1 -or $length -gt (1MB+64KB) -or $length -gt ($inputStream.Length-$inputStream.Position)){
                        throw 'Bloco do histórico local inválido.'
                    }
                    $clear=[Security.Cryptography.ProtectedData]::Unprotect($reader.ReadBytes($length),$entropy,'CurrentUser')
                    try{$writer.Write($clear)}finally{[Array]::Clear($clear,0,$clear.Length)}
                }else{
                    $clear=$reader.ReadBytes(1MB)
                    try{$cipher=[Security.Cryptography.ProtectedData]::Protect($clear,$entropy,'CurrentUser')}
                    finally{[Array]::Clear($clear,0,$clear.Length)}
                    $writer.Write([int]$cipher.Length)
                    $writer.Write($cipher)
                }
                $index++
            }
            if(!$index){throw 'O histórico local está vazio.'}
            $writer.Flush();$out.Flush($true)
        }finally{$out.Dispose()}
        if($SourceHash){return $digest}
    }finally{$inputStream.Dispose()}
}

# LocalSHA256 is published only after the staged file and its decryption have
# been verified and flushed. A reader can finish the same-directory rename if
# the collector exited between committing the index and renaming the file.
function Complete-EstratoLocalPublication($Key,[string]$Phase,[string]$Path) {
    $token=$Key.GetValue($Phase+'LocalParte')
    if(!$token){return}
    if($token -notmatch '^[0-9a-f]{32}$' -or $Path -ne $Key.GetValue($Phase+'LocalArquivo')){throw 'O índice da publicação local está inválido.'}
    $digest=$Key.GetValue($Phase+'LocalSHA256')
    if(!$digest){return}
    $part=$Path+'.'+$token+'.tmp'
    if(![IO.File]::Exists($Path)){
        if(![IO.File]::Exists($part)){return}
        try{
            if((Get-FileHash -LiteralPath $part -ErrorAction Stop).Hash -ne $digest){throw 'O histórico local em publicação diverge do hash verificado.'}
            [IO.File]::Move($part,$Path)
        }catch{if(![IO.File]::Exists($Path)){throw}}
    }
    if((Get-FileHash -LiteralPath $Path -ErrorAction Stop).Hash -ne $digest){throw 'O arquivo publicado diverge do histórico local verificado.'}
    $Key.DeleteValue(($Phase+'LocalParte'),$false)
    $Key.Flush()
}

function Save-EstratoBundle($Bundle,[string]$Directory,[string]$Stage,[switch]$Initial) {
    $id=[guid]::ParseExact($Bundle.Id,'N').ToString('N')
    $prefix=if($Initial){'Antes'}else{''}
    $nome=if($Initial){$id+'.antes.dpapi'}else{$id+'.dpapi'}
    $plain=Join-Path $Stage ($prefix+'local.xml')
    $verify=Join-Path $Stage ($prefix+'local-verificado.xml')
    $local=Get-EstratoLocalVaultDirectory -Create
    $out=Join-Path $local $nome
    $pending=$null;$indexed=$false
    $key=Get-EstratoVaultKey $id -Create:$Initial -ResumeLocal
    try{
        $prior=$key.GetValue($prefix+'LocalParte')
        if($key.GetValue($prefix+'LocalSHA256')){
            Complete-EstratoLocalPublication $key $prefix $out
            if(!$prior){throw 'Esta fotografia já foi gravada.'}
            if(![IO.File]::Exists($out)){throw 'O arquivo de uma publicação anterior está ausente.'}
            return
        }
        if($prior){
            if($prior -notmatch '^[0-9a-f]{32}$' -or $out -ne $key.GetValue($prefix+'LocalArquivo')){throw 'A tentativa anterior tem um destino local inesperado.'}
            [IO.File]::Delete($out+'.'+$prior+'.tmp')
        }
        if([IO.File]::Exists($out)){throw 'Um arquivo sem vínculo confirmado com esta sessão já ocupa o destino do histórico.'}
        $token=[guid]::NewGuid().ToString('N')
        $pending=$out+'.'+$token+'.tmp'
        $secret=[byte[]]::new(32)
        $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
        try{$rng.GetBytes($secret)}finally{$rng.Dispose()}
        $key.SetValue(($prefix+'LocalArquivo'),$out)
        $key.SetValue(($prefix+'LocalParte'),$token)
        $key.SetValue(($prefix+'LocalSecret'),$secret,[Microsoft.Win32.RegistryValueKind]::Binary)
        $key.Flush()
        [IO.File]::WriteAllText($plain,[Management.Automation.PSSerializer]::Serialize($Bundle,22),[Text.UTF8Encoding]::new($false))
        Copy-EstratoVaultData $plain $pending $id $prefix $secret
        $digest=Copy-EstratoVaultData $pending $verify $id $prefix $secret -Decrypt -SourceHash
        if((Get-FileHash -LiteralPath $plain).Hash -ne (Get-FileHash -LiteralPath $verify).Hash){throw 'A conferência do histórico local por decifragem falhou.'}
        $key.SetValue('DestinoBackup',(Get-EstratoBackupDirectory $Directory))
        $key.SetValue('Instalador',$Bundle.Nome)
        $key.SetValue('Inicio',$Bundle.Inicio)
        if(!$Initial){$key.SetValue('CapturaIntegra',[int]$Bundle.Integra,[Microsoft.Win32.RegistryValueKind]::DWord)}
        $key.SetValue(($prefix+'LocalSHA256'),$digest)
        $indexed=$true
        $key.Flush()
        Complete-EstratoLocalPublication $key $prefix $out
        $Bundle | Add-Member NoteProperty CofreLocal $true -Force
        $Bundle | Add-Member NoteProperty BackupAge $false -Force
    }finally{
        $key.Dispose()
        if($pending -and !$indexed){[IO.File]::Delete($pending)}
        foreach($file in $plain,$verify){[IO.File]::Delete($file)}
    }
}

function Write-EstratoAgeBackup($Bundle,[string]$Directory,[string]$Stage,[switch]$Initial) {
    $Id=$Bundle.Id
    $Directory=Get-EstratoBackupDirectory $Directory
    $prefix=if($Initial){'Antes'}else{''}
    $suffix=if($Initial){'.antes.age'}else{'.age'}
    $plaintext=Join-Path $Stage ($prefix+'estado.xml')
    $encrypted=Join-Path $Stage ($prefix+'estado.age')
    $verify=Join-Path $Stage ($prefix+'verificacao.xml')
    $identity=Join-Path $Stage ($prefix+'identidade.txt')
    $age=Get-EstratoAge
    $keygen=Get-EstratoAge -Keygen
    $startKey=[Diagnostics.ProcessStartInfo]::new($keygen,('-o "'+$identity+'"'))
    $startKey.UseShellExecute=$false
    $startKey.CreateNoWindow=$true
    $startKey.RedirectStandardError=$true
    try{$keyProcess=[Diagnostics.Process]::Start($startKey)}
    catch{throw ('Falha ao iniciar age-keygen.exe. '+(Get-EstratoErrorDetail $_.Exception))}
    try{
        $null=$keyProcess.StandardError.ReadToEnd();$keyProcess.WaitForExit()
        if($keyProcess.ExitCode -ne 0 -or -not [IO.File]::Exists($identity)){throw 'Falha ao gerar a identidade de recuperação.'}
    }finally{$keyProcess.Dispose()}
    $pub=(& $keygen -y $identity | Out-String).Trim()
    if($LASTEXITCODE -ne 0 -or $pub -notmatch '^age1[a-z0-9]+$'){throw 'Destinatário age inválido.'}
    [IO.File]::WriteAllText($plaintext,[Management.Automation.PSSerializer]::Serialize($Bundle,22),[Text.UTF8Encoding]::new($false))
    & $age -r $pub -o $encrypted $plaintext
    if($LASTEXITCODE -ne 0){throw 'Falha ao cifrar as pré-imagens.'}
    & $age -d -i $identity -o $verify $encrypted
    if($LASTEXITCODE -ne 0 -or (Get-FileHash -LiteralPath $verify).Hash -ne (Get-FileHash -LiteralPath $plaintext).Hash){throw 'A conferência por decifragem falhou.'}
    Add-Type -AssemblyName System.Security
    $secret=[Security.Cryptography.ProtectedData]::Protect([IO.File]::ReadAllBytes($identity),[guid]::Parse($Id).ToByteArray(),'CurrentUser')
    $key=Get-EstratoVaultKey $Id
    try{
        [void][IO.Directory]::CreateDirectory($Directory)
        $out=Join-Path $Directory ($Id+$suffix)
        $digest=(Get-FileHash -LiteralPath $encrypted).Hash
        # Persist the recovery identity before publishing. A retry can finish a
        # verified partial publication using the digest recorded in this index.
        $key.SetValue(($prefix+'AgePendenteSecret'),$secret,[Microsoft.Win32.RegistryValueKind]::Binary)
        $key.SetValue(($prefix+'Arquivo'),$out)
        $key.SetValue(($prefix+'AgePendenteSHA256'),$digest)
        $key.Flush()
        $part=$out+'.'+$digest+'.tmp'
        try{
            [IO.File]::Copy($encrypted,$part,$false)
            if((Get-FileHash -LiteralPath $part).Hash -ne $digest){throw 'O arquivo de destino diverge do cofre verificado.'}
            if(!(Test-EstratoAgePublication $key $prefix $out)){throw 'A publicação do backup age não foi concluída.'}
        }finally{[IO.File]::Delete($part)}
    }finally{$key.Dispose()}
    foreach($staged in $plaintext,$encrypted,$verify,$identity){[IO.File]::Delete($staged)}
}

function Read-EstratoBundle([string]$Id,[string]$Directory,[string]$Stage,[switch]$Initial) {
    $key=Get-EstratoVaultKey $Id
    try{
        $prefix=if(!$Initial -and ($key.GetValue('LocalSHA256') -or $key.GetValue('SHA256'))){''}else{'Antes'}
        $localDigest=$key.GetValue($prefix+'LocalSHA256')
        $ageDigest=$key.GetValue($prefix+'SHA256')
        $plain=Join-Path $Stage ($prefix+'leitura.xml')
        $useLocal=[bool]$localDigest
        if($useLocal){
            if($Directory -and (Get-EstratoBackupDirectory $Directory -Leitura) -ne $key.GetValue('DestinoBackup')){
                throw 'O destino de backup solicitado diverge da sessão.'
            }
            $nome=if($prefix){$Id+'.antes.dpapi'}else{$Id+'.dpapi'}
            $local=Join-Path (Get-EstratoLocalVaultDirectory) $nome
            if($local -ne $key.GetValue($prefix+'LocalArquivo')){throw 'O histórico local não pertence a esta pasta do DatFrag.'}
            Complete-EstratoLocalPublication $key $prefix $local
            # Acesso negado e adulteração são erros. Só ausência confirmada permite recorrer à cópia age.
            try{[void][IO.File]::GetAttributes($local)}
            catch [IO.FileNotFoundException]{if(!$ageDigest){throw};$useLocal=$false}
            catch [IO.DirectoryNotFoundException]{if(!$ageDigest){throw};$useLocal=$false}
        }
        if($useLocal){
            $copy=Join-Path $Stage ($prefix+'leitura.dpapi')
            [IO.File]::Copy($local,$copy,$false)
            if((Get-FileHash -LiteralPath $copy).Hash -ne $localDigest){throw 'O hash de integridade do histórico local diverge.'}
            Copy-EstratoVaultData $copy $plain $Id $prefix ($key.GetValue($prefix+'LocalSecret')) -Decrypt
        }else{
            $suffix=if($prefix){'.antes.age'}else{'.age'}
            $saved=[string]$key.GetValue(($prefix+'Arquivo'))
            if(-not $ageDigest -or !$saved -or [IO.Path]::GetFileName($saved) -ne ($Id+$suffix)){throw 'O índice da sessão está incompleto.'}
            if(-not $Directory){$Directory=[IO.Path]::GetDirectoryName($saved)}
            $inputFile=Join-Path (Get-EstratoBackupDirectory $Directory -Leitura) ($Id+$suffix)
            if($inputFile -ne $saved){throw 'O cofre solicitado diverge do arquivo registrado localmente.'}
            # Verificar a cópia privada e descriptografar esses mesmos bytes.
            $cipher=Join-Path $Stage 'leitura.age'
            [IO.File]::Copy($inputFile,$cipher,$false)
            if((Get-FileHash -LiteralPath $cipher).Hash -ne $ageDigest){throw 'O hash de integridade da sessão diverge.'}
            Add-Type -AssemblyName System.Security
            $identity=Join-Path $Stage 'identidade-leitura.txt'
            [IO.File]::WriteAllBytes($identity,[Security.Cryptography.ProtectedData]::Unprotect($key.GetValue(($prefix+'Secret')),[guid]::Parse($Id).ToByteArray(),'CurrentUser'))
            $age=Get-EstratoAge
            & $age -d -i $identity -o $plain $cipher
            if($LASTEXITCODE -ne 0){throw 'A leitura do cofre falhou.'}
        }
        $bundle=[Management.Automation.PSSerializer]::Deserialize([IO.File]::ReadAllText($plain))
        if($bundle.Id -ne $Id -or $bundle.Versao -ne 1){throw 'Sessão incompatível.'}
        $bundle | Add-Member NoteProperty CofreLocal $useLocal -Force
        $bundle | Add-Member NoteProperty BackupAge ([bool]$ageDigest) -Force
        if($prefix){
            $bundle.ExitCode=$key.GetValue('SaidaInstalador')
            $launchError=$key.GetValue('ErroAoAbrir')
            if($launchError){
                $bundle | Add-Member NoteProperty ErroAoAbrir ([string]$launchError) -Force
                if($bundle.Avisos -notcontains $launchError){$bundle.Avisos=@($bundle.Avisos)+@([string]$launchError)}
            }
            # Captura interrompida pela proteção de disco (New-EstratoInstallation).
            $interruption=$key.GetValue('Interrupcao')
            if($interruption){
                $bundle | Add-Member NoteProperty Interrupcao ([string]$interruption) -Force
                if($bundle.Avisos -notcontains $interruption){$bundle.Avisos=@($bundle.Avisos)+@([string]$interruption)}
            }
        }
        $previous=@{}
        foreach($n in $key.GetValueNames()){if($n.StartsWith('Result-')){$previous[$n.Substring(7)]=[string]$key.GetValue($n)}}
        $bundle | Add-Member -NotePropertyName Resultados -NotePropertyValue $previous -Force
        return $bundle
    }finally{$key.Dispose()}
}

# Complete a previously interrupted export, or report whether the verified archive already exists.
function Test-EstratoAgePublication($Key,[string]$Phase,[string]$Path) {
    $published=$Key.GetValue($Phase+'SHA256')
    $pending=$Key.GetValue($Phase+'AgePendenteSHA256')
    if(($published -or $pending) -and $Key.GetValue($Phase+'Arquivo') -ne $Path){throw 'A cópia age pertence a outro destino.'}
    if($pending -and $pending -notmatch '^[0-9a-f]{64}$'){throw 'O índice de exportação está inválido.'}
    if([IO.File]::Exists($Path)){
        $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
        if($published -and $hash -eq $published -and $pending -ne $hash){
            if($pending){
                [IO.File]::Delete($Path+'.'+$pending+'.tmp')
                $Key.DeleteValue(($Phase+'AgePendenteSHA256'),$false)
                $Key.DeleteValue(($Phase+'AgePendenteSecret'),$false)
                $Key.Flush()
            }
            return $true
        }
        if(!$pending -or $hash -ne $pending){throw 'A cópia age existente não corresponde à exportação registrada.'}
    }elseif($pending){
        $part=$Path+'.'+$pending+'.tmp'
        if(![IO.File]::Exists($part) -or (Get-FileHash -LiteralPath $part -ErrorAction Stop).Hash -ne $pending){
            [IO.File]::Delete($part)
            $Key.DeleteValue(($Phase+'AgePendenteSHA256'),$false)
            $Key.DeleteValue(($Phase+'AgePendenteSecret'),$false)
            return $false
        }
        [IO.File]::Move($part,$Path)
    }else{return $false}
    $secret=$Key.GetValue($Phase+'AgePendenteSecret')
    if($null -eq $secret){throw 'A chave de recuperação da exportação pendente está ausente.'}
    $Key.SetValue(($Phase+'Secret'),$secret,[Microsoft.Win32.RegistryValueKind]::Binary)
    $Key.SetValue(($Phase+'SHA256'),$pending)
    $Key.Flush()
    $Key.DeleteValue(($Phase+'AgePendenteSHA256'),$false)
    $Key.DeleteValue(($Phase+'AgePendenteSecret'),$false)
    $Key.Flush()
    return $true
}

function Export-EstratoInstallationBackup([string]$Id) {
    Assert-EstratoAdministrator
    $id=[guid]::ParseExact($Id,'N').ToString('N')
    $guard=[Threading.Mutex]::new($false,('Global\Estrato.Backup.'+$id))
    $locked=$false;$stage=$null;$key=$null
    try{
        try{$locked=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$locked=$true}
        if(!$locked){throw 'Uma exportação desta sessão já está em andamento.'}
        $key=Get-EstratoVaultKey $id
        if(!$key.GetValue('AntesLocalSHA256')){throw 'Esta sessão não tem histórico local para exportar.'}
        $destination=Get-EstratoBackupDirectory ($key.GetValue('DestinoBackup'))
        foreach($phase in 'Antes',''){
            if(!$key.GetValue($phase+'LocalSHA256')){continue}
            $name=if($phase){$id+'.antes.age'}else{$id+'.age'}
            if(Test-EstratoAgePublication $key $phase (Join-Path $destination $name)){continue}
            $stage=New-EstratoPrivateTemp
            try{
                $initial=$phase -eq 'Antes'
                $bundle=Read-EstratoBundle $id $null $stage -Initial:$initial
                Write-EstratoAgeBackup $bundle $destination $stage -Initial:$initial
            }finally{Remove-EstratoPrivateTemp $stage}
        }
        return $destination
    }finally{
        if($key){$key.Dispose()}
        if($locked){$guard.ReleaseMutex()}
        $guard.Dispose()
    }
}

function Get-EstratoSavedInstallations {
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
    try{
        $key=$base.OpenSubKey('SOFTWARE\Estrato\Instalacoes\'+$sid)
        if(-not $key){return}
        try{foreach($id in $key.GetSubKeyNames()){
            if($id -notmatch '^[0-9a-f]{32}$'){continue}
            $s=$key.OpenSubKey($id)
            try{
                $completa=[bool]($s.GetValue('LocalSHA256') -or $s.GetValue('SHA256'))
                if($completa -or $s.GetValue('AntesLocalSHA256') -or $s.GetValue('AntesSHA256')){
                    [pscustomobject]@{
                        Id=$id;Nome=$s.GetValue('Instalador');Inicio=$s.GetValue('Inicio');Completa=$completa
                        Integra=$s.GetValue('CapturaIntegra');ExitCode=$s.GetValue('SaidaInstalador')
                    }
                }
            }
            finally{$s.Dispose()}
        }}finally{$key.Dispose()}
    }finally{$base.Dispose()}
}
