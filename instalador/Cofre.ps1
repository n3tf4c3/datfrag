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

function Remove-EstratoPrivateTemp([string]$Directory) {
    $d = [IO.Path]::GetFullPath($Directory)
    if ([IO.Path]::GetDirectoryName($d) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($d) -notmatch '^estrato-sessao-[0-9a-f]{32}$') { throw 'Área temporária inesperada.' }
    if (([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Redirecionamento inesperado na área temporária.'}
    # O assistente só cria arquivos neste diretório. Nunca seguir ou remover subdiretórios.
    foreach($f in [IO.Directory]::GetFiles($d)){ [IO.File]::Delete($f) }
    [IO.Directory]::Delete($d,$false)
}

function Get-EstratoAge([switch]$Keygen) {
    $name='age.exe';$digest='2821A4ED191DA07372ACD302E5F6FEAE7A7985E285E1417765EBE74025AF45F0'
    if($Keygen){$name='age-keygen.exe';$digest='1549C7049BE32695594BEDD09BBD352A94B6013A9D5C43364F3C6CD7A09AB61C'}
    $file = Join-Path (Join-Path $PSScriptRoot 'bin') $name
    if((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -ne $digest){throw 'A verificação do componente age falhou.'}
    return $file
}

function Get-EstratoBackupDirectory([string]$Requested) {
    if(-not $Requested){return [IO.Path]::Combine($env:USERPROFILE,'OneDrive','Projetos','PulsoDisco','backups')}
    $path=[IO.Path]::GetFullPath($Requested).TrimEnd('\')
    $standard=[IO.Path]::Combine($env:USERPROFILE,'OneDrive','Projetos','PulsoDisco','backups')
    if($path -eq $standard){return $standard}
    # O laboratório não tem OneDrive. O override só aceita áreas descartáveis explicitamente nomeadas.
    $tempBase=[IO.Path]::GetTempPath().TrimEnd('\')+'\'
    if (-not $path.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase) -or
        $path.Substring($tempBase.Length) -notmatch '^estrato-(?:qa|lab|teste)-[a-z0-9-]+(?:\\[a-z0-9_.-]+)*$') {
        throw 'O destino do cofre deve ser a pasta de backups do projeto ou uma área de laboratório dedicada em TEMP.'
    }
    return $path
}

function Get-EstratoVaultKey([string]$Id,[switch]$Create){
    $parsed=[guid]::Empty
    if(-not [guid]::TryParseExact($Id,'N',[ref]$parsed)){throw 'Identificador de sessão inválido.'}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
    try{
        $name='SOFTWARE\Estrato\Instalacoes\'+$sid+'\'+$Id
        if($Create){
            $exists=$base.OpenSubKey($name,$false)
            if($exists){$exists.Dispose();throw 'Já existe uma sessão com este identificador.'}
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

function Save-EstratoBundle($Bundle,[string]$Directory,[string]$Stage,[switch]$Initial) {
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
    $keyProcess=[Diagnostics.Process]::Start($startKey)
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
    $key=Get-EstratoVaultKey $Id -Create:$Initial
    try{
        [void][IO.Directory]::CreateDirectory($Directory)
        $out=Join-Path $Directory ($Id+$suffix)
        [IO.File]::Copy($encrypted,$out,$false)
        $digest=(Get-FileHash -LiteralPath $encrypted).Hash
        if((Get-FileHash -LiteralPath $out).Hash -ne $digest){throw 'O arquivo de destino diverge do cofre verificado.'}
        $key.SetValue(($prefix+'Secret'),$secret,[Microsoft.Win32.RegistryValueKind]::Binary)
        $key.SetValue(($prefix+'Arquivo'),$out)
        $key.SetValue(($prefix+'SHA256'),$digest)
        $key.SetValue('Instalador',$Bundle.Nome)
        $key.SetValue('Inicio',$Bundle.Inicio)
        $key.Flush()
    }finally{$key.Dispose()}
    foreach($staged in $plaintext,$encrypted,$verify,$identity){[IO.File]::Delete($staged)}
}

function Read-EstratoBundle([string]$Id,[string]$Directory,[string]$Stage) {
    $key=Get-EstratoVaultKey $Id
    try{
        $prefix=if($key.GetValue('SHA256')){''}else{'Antes'}
        $suffix=if($prefix){'.antes.age'}else{'.age'}
        $saved=[string]$key.GetValue(($prefix+'Arquivo'))
        if(-not $saved -or [IO.Path]::GetFileName($saved) -ne ($Id+$suffix)){throw 'O índice da sessão está incompleto.'}
        if(-not $Directory){$Directory=[IO.Path]::GetDirectoryName($saved)}
        $inputFile=Join-Path (Get-EstratoBackupDirectory $Directory) ($Id+$suffix)
        if($inputFile -ne $saved){throw 'O cofre solicitado diverge do arquivo registrado localmente.'}
        # Verificar a cópia privada e descriptografar esses mesmos bytes.
        $cipher=Join-Path $Stage 'leitura.age'
        [IO.File]::Copy($inputFile,$cipher,$false)
        if((Get-FileHash -LiteralPath $cipher).Hash -ne $key.GetValue(($prefix+'SHA256'))){throw 'O hash de integridade da sessão diverge.'}
        Add-Type -AssemblyName System.Security
        $identity=Join-Path $Stage 'identidade-leitura.txt'
        [IO.File]::WriteAllBytes($identity,[Security.Cryptography.ProtectedData]::Unprotect($key.GetValue(($prefix+'Secret')),[guid]::Parse($Id).ToByteArray(),'CurrentUser'))
        $plain=Join-Path $Stage 'leitura.xml'
        $age=Get-EstratoAge
        & $age -d -i $identity -o $plain $cipher
        if($LASTEXITCODE -ne 0){throw 'A leitura do cofre falhou.'}
        $bundle=[Management.Automation.PSSerializer]::Deserialize([IO.File]::ReadAllText($plain))
        if($bundle.Id -ne $Id -or $bundle.Versao -ne 1){throw 'Sessão incompatível.'}
        $previous=@{}
        foreach($n in $key.GetValueNames()){if($n.StartsWith('Result-')){$previous[$n.Substring(7)]=[string]$key.GetValue($n)}}
        $bundle | Add-Member -NotePropertyName Resultados -NotePropertyValue $previous -Force
        return $bundle
    }finally{$key.Dispose()}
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
            try{if($s.GetValue('SHA256') -or $s.GetValue('AntesSHA256')){[pscustomobject]@{Id=$id;Nome=$s.GetValue('Instalador');Inicio=$s.GetValue('Inicio');Completa=[bool]$s.GetValue('SHA256')}}}
            finally{$s.Dispose()}
        }}finally{$key.Dispose()}
    }finally{$base.Dispose()}
}
