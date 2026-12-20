#requires -Version 5.1
# Exercita DPAPI real com um substituto em memória para a chave administrativa do Registro.
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Cofre.ps1')
$raiz=Join-Path (Resolve-Path (Join-Path $PSScriptRoot '../../qa')).ProviderPath '.temporarios'
if([IO.Directory]::Exists($raiz) -and ([IO.File]::GetAttributes($raiz) -band [IO.FileAttributes]::ReparsePoint)){throw 'A raiz de QA está redirecionada.'}
$nome='cofre-local-'+[guid]::NewGuid().ToString('N')
$area=Join-Path $raiz $nome
if(Test-Path -LiteralPath $area){throw 'A área de teste já existe.'}
[void][IO.Directory]::CreateDirectory($area)
$tempAnterior=$env:TEMP
$tmpAnterior=$env:TMP
$backupEnvAnterior=$env:DATFRAG_BACKUP_DIR
$legacyEnvAnterior=$env:DATFRAG_LEGACY_BACKUP_DIRS
try{
    $env:TEMP=$area
    $env:TMP=$area
    $id=[guid]::NewGuid().ToString('N')
    $backup=Join-Path $area ('estrato-lab-'+$id)
    [void][IO.Directory]::CreateDirectory($backup)
    $indice=[pscustomobject]@{Valores=@{}}
    $indice | Add-Member ScriptMethod GetValue {param($nome) $this.Valores[$nome]}
    $indice | Add-Member ScriptMethod SetValue {param($nome,$valor,$tipo) $this.Valores[$nome]=$valor}
    $indice | Add-Member ScriptMethod GetValueNames {$this.Valores.Keys}
    $indice | Add-Member ScriptMethod DeleteValue {param($nome,$obrigatorio) $this.Valores.Remove($nome)}
    $indice | Add-Member ScriptMethod Dispose {}
    $indice | Add-Member ScriptMethod Flush {}
    function Get-EstratoVaultKey {param($Id,[switch]$Create,[switch]$ResumeLocal) return $indice}
    function Get-EstratoLocalVaultDirectory {param([switch]$Create) return $area}
    function Get-EstratoAge {throw 'O teste alcançou a etapa de decifragem age.'}
    function Conferir([bool]$ok,[string]$mensagem){if(!$ok){throw $mensagem}}
    function Ler {
        $stage=Join-Path $area ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($stage)
        Read-EstratoBundle $id $null $stage
    }

    $segredo='pre-imagem privada de teste.'
    $sessao=[pscustomobject]@{Id=$id;Versao=1;Nome='teste.exe';Inicio='hora';ExitCode=$null;Integra=$false;Avisos=@();Carga=$segredo*95000}
    Save-EstratoBundle $sessao $backup $area -Initial
    $indice.Valores.ErroAoAbrir='Diagnóstico do instalador'
    $lida=Ler
    Conferir ($lida.Carga -ceq $sessao.Carga -and $lida.CofreLocal -and !$lida.BackupAge -and $lida.Avisos -contains $indice.Valores.ErroAoAbrir) 'Falha na leitura do marcador multibloco.'
    $antes=$indice.Valores.AntesLocalArquivo
    Conferir (![Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($antes)).Contains($segredo)) 'Pré-imagem exposta em disco.'
    $token=[guid]::NewGuid().ToString('N')
    $indice.Valores.AntesLocalParte=$token
    [IO.File]::Move($antes,($antes+'.'+$token+'.tmp'))
    Conferir ((Ler).Carga -ceq $sessao.Carga -and [IO.File]::Exists($antes) -and !$indice.Valores.AntesLocalParte) 'A publicação local não retomou antes da renomeação.'
    $indice.Valores.AntesLocalParte=$token
    Conferir ((Ler).CofreLocal -and !$indice.Valores.AntesLocalParte) 'A publicação local não retomou após a renomeação.'
    $original=$indice.Valores.AntesLocalSecret
    $indice.Valores.AntesLocalSecret=[byte[]]::new(32)
    $recusado=$false
    try{$null=Ler}catch{$recusado=$_.Exception.GetBaseException() -is [Security.Cryptography.CryptographicException]}
    Conferir $recusado 'O histórico abriu com outra chave adicional.'
    $indice.Valores.AntesLocalSecret=$original
    $sessao.Integra=$true
    $sessao.ExitCode=23
    Save-EstratoBundle $sessao $backup $area
    $lida=Ler
    Conferir ($lida.Integra -and $lida.ExitCode -eq 23 -and $lida.Carga -ceq $sessao.Carga) 'Falha na leitura do catálogo final.'

    # O conteúdo abaixo é uma amostra para a publicação. Nenhum executável age é chamado.
    $arquivo=Join-Path $backup ($id+'.age')
    $amostra=[Text.Encoding]::UTF8.GetBytes('amostra artificial de arquivo já verificado')
    [IO.File]::WriteAllBytes($arquivo,$amostra)
    $hash=(Get-FileHash -LiteralPath $arquivo).Hash
    $indice.Valores.Arquivo=$arquivo
    $indice.Valores.AgePendenteSHA256=$hash
    $indice.Valores.AgePendenteSecret=[Security.Cryptography.ProtectedData]::Protect($amostra,[guid]::Parse($id).ToByteArray(),'CurrentUser')
    [IO.File]::Move($arquivo,($arquivo+'.'+$hash+'.tmp'))
    Conferir (Test-EstratoAgePublication $indice '' $arquivo) 'A publicação age não retomou antes da renomeação.'
    Conferir (Test-EstratoAgePublication $indice '' $arquivo) 'A exportação já verificada não foi reconhecida.'
    $indice.Valores.AgePendenteSecret=$indice.Valores.Secret
    $indice.Valores.AgePendenteSHA256=$hash
    $indice.Valores.Remove('SHA256')
    Conferir (Test-EstratoAgePublication $indice '' $arquivo) 'A publicação age não retomou após a renomeação.'

    $local=$indice.Valores.LocalArquivo
    $dados=[IO.File]::ReadAllBytes($local)
    $dados[40]=$dados[40] -bxor 1
    [IO.File]::WriteAllBytes($local,$dados)
    try{$null=Ler;throw 'Aceitou adulteração do histórico local.'}catch{if($_.Exception.Message -notmatch 'integridade do histórico local'){throw}}
    [IO.File]::Delete($local)
    try{$null=Ler;throw 'Cópia age ignorada após remoção do histórico.'}catch{if($_.Exception.Message -ne 'O teste alcançou a etapa de decifragem age.'){throw}}
    [IO.File]::WriteAllText($arquivo,'outro conteúdo')
    try{$null=Ler;throw 'A cópia adulterada chegou à decifragem.'}catch{if($_.Exception.Message -notmatch 'integridade da sessão'){throw}}

    $env:DATFRAG_BACKUP_DIR=$null
    $env:DATFRAG_LEGACY_BACKUP_DIRS=$null
    Conferir ((Get-EstratoBackupDirectory) -eq [IO.Path]::Combine($env:LOCALAPPDATA,'DatFrag','backups')) 'Padrão de backup inesperado sem DATFRAG_BACKUP_DIR.'
    $customDir=Join-Path $area 'custom-backup'
    $legacyDir=Join-Path $area 'legacy-backup'
    $env:DATFRAG_BACKUP_DIR=$customDir
    $env:DATFRAG_LEGACY_BACKUP_DIRS=$legacyDir
    Conferir ((Get-EstratoBackupDirectory) -eq $customDir) 'DATFRAG_BACKUP_DIR não foi aplicado.'
    Conferir ((Get-EstratoBackupDirectory $legacyDir -Leitura) -eq $legacyDir) 'DATFRAG_LEGACY_BACKUP_DIRS não foi aceito em leitura.'
    $recusouEscrita=$false
    try{$null=Get-EstratoBackupDirectory $legacyDir}catch{$recusouEscrita=$true}
    Conferir $recusouEscrita 'Escrita em diretório legado deveria ser recusada.'

    'PASS: DPAPI, entropia administrativa, reabertura multibloco, publicação interrompida, integridade e seleção de backup.'
}finally{
    $env:TEMP=$tempAnterior
    $env:TMP=$tmpAnterior
    $env:DATFRAG_BACKUP_DIR=$backupEnvAnterior
    $env:DATFRAG_LEGACY_BACKUP_DIRS=$legacyEnvAnterior
    $real=(Resolve-Path -LiteralPath $area).ProviderPath
    if([IO.Path]::GetDirectoryName($real) -ne $raiz -or [IO.Path]::GetFileName($real) -ne $nome){throw 'Área de teste fora da raiz esperada.'}
    Remove-Item -LiteralPath $real -Recurse -Force
}
