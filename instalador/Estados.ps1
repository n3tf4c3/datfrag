#requires -Version 5.1
# Dot-source these functions in the trusted local collector process.
if (-not ('Estrato.Reversao.Native' -as [type])) {
    $estratoTempCompiler = [IO.Directory]::CreateDirectory([IO.Path]::Combine([IO.Path]::GetTempPath(), 'estrato-compilacao-' + [Guid]::NewGuid().ToString('N')))
    try {
        $compiler = New-Object CodeDom.Compiler.CompilerParameters
        $compiler.GenerateInMemory = $true
        $compiler.TempFiles = New-Object CodeDom.Compiler.TempFileCollection($estratoTempCompiler.FullName, $false)
        [void]$compiler.ReferencedAssemblies.Add('System.dll')
        [void]$compiler.ReferencedAssemblies.Add('System.Core.dll')
        [void]$compiler.ReferencedAssemblies.Add('System.Xml.dll')
        $codigo = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'EstadosNativos.cs'))
        foreach ($parte in 'RegistroAuto.cs','ArquivosAuto.cs','ApprovedTrace.cs','ApprovedBoot.cs') {
            $origem = Join-Path $PSScriptRoot $parte
            if ([IO.File]::Exists($origem)) { $codigo += [Environment]::NewLine + [IO.File]::ReadAllText($origem) }
        }
        Add-Type -TypeDefinition $codigo -CompilerParameters $compiler -ErrorAction Stop
    } finally {
        if ($null -ne $compiler) { $compiler.TempFiles.Delete() }
        # Nonrecursive: never delete an unexpected entry in the compiler directory.
        if ($null -ne $estratoTempCompiler -and -not $estratoTempCompiler.GetFileSystemInfos().Count) {
            $estratoTempCompiler.Delete($false)
        }
    }
}

function Test-EstratoDentro {
    param([string]$Path, [string]$Root)
    $p = $Path.TrimEnd('\')
    $r = $Root.TrimEnd('\')
    return $p.Equals($r, [StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-EstratoFileRoot {
    param([string]$Root)
    if ($Root -notmatch '^[A-Za-z]:\\[^\\]' -or $Root.Substring(3) -match '(^|\\)\.{1,2}(\\|$)|[:*?"<>|]') { throw "Selecione uma pasta local específica: $Root" }
    $path = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($path -notlike '*:\*' -or $path.Length -lt 4 -or $path -ne $Root.TrimEnd('\')) { throw "Diretório não canônico: $Root" }
    return $path
}

function ConvertTo-EstratoRegRoot {
    param([string]$Root)
    if ($Root -notmatch '^(HKLM64|HKLM32|HKCU64|HKCU32)\\([^\\|]+\\[^|]+)$' -or $Root -match '(^|\\)\.{1,2}(\\|$)|\\\\') { throw "Selecione uma subchave específica com hive e vista: $Root" }
    return $Root.Substring(0,6).ToUpperInvariant() + $Root.Substring(6).TrimEnd('\')
}

function New-EstratoState {
    [CmdletBinding()]param(
        [string[]]$FileRoots = @(),
        [string[]]$RegistryRoots = @(),
        [switch]$MetadataOnly,
        [switch]$SkipFileContent
    )
    $filePaths = @($FileRoots | ForEach-Object { ConvertTo-EstratoFileRoot $_ } | Select-Object -Unique)
    $regPaths = @($RegistryRoots | ForEach-Object { ConvertTo-EstratoRegRoot $_ } | Select-Object -Unique)
    if ($filePaths.Count + $regPaths.Count -eq 0) { throw 'Selecione ao menos uma pasta ou subchave.' }
    $files = @{}
    $values = @{}
    $keys = @{}
    $issues = [Collections.Generic.List[object]]::new()
    $retained = 0L
    $count = 0
    $fileQueue = [Collections.Generic.Stack[string]]::new()
    $keyQueue = [Collections.Generic.Stack[string]]::new()
    foreach ($p in $filePaths) { $fileQueue.Push($p) }
    foreach ($p in $regPaths) { $keyQueue.Push($p) }
    while ($fileQueue.Count) {
        $path = $fileQueue.Pop()
        if ($files.ContainsKey($path)) { continue }
        try {
            $keepFile = !$MetadataOnly -and !$SkipFileContent
            $item = [Estrato.Reversao.Native]::ReadFile($path, $keepFile)
            if ($null -eq $item) { continue }
            $files[$path] = $item
            if ($item.Kind -eq 'Directory') {
                foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($path)) { $fileQueue.Push($child) }
            }
            if ($keepFile) { $retained += $item.Size }
        } catch {
            $issues.Add([pscustomobject]@{Kind='File'; Path=$path; Reason=$_.Exception.GetBaseException().Message})
        }
        $count++
        if ($count -gt 100000 -or (!$MetadataOnly -and $retained -gt 512MB)) { throw 'Escopo excedeu o orçamento de 512 MiB ou 100.000 itens. Reduza o escopo antes de instalar.' }
    }
    while ($keyQueue.Count) {
        $path = $keyQueue.Pop()
        if ($keys.ContainsKey($path)) { continue }
        try {
            [string[]]$children = @()
            $items = [Estrato.Reversao.Native]::ReadKey($path, !$MetadataOnly, [ref]$children)
            foreach ($item in $items) {
                if ($item.Kind -eq 'RegistryKey') { $keys[$item.Path] = $item }
                else {
                    $values[$item.Path + '|' + $item.Name] = $item
                    if (!$MetadataOnly) { $retained += $item.Size }
                }
            }
            foreach ($child in $children) { $keyQueue.Push($path + '\' + $child) }
        } catch {
            $issues.Add([pscustomobject]@{Kind='Registry'; Path=$path; Reason=$_.Exception.GetBaseException().Message})
        }
        $count += 1 + @($items | Where-Object {$_}).Count
        if ($count -gt 100000 -or (!$MetadataOnly -and $retained -gt 512MB)) { throw 'Escopo excedeu o orçamento de 512 MiB ou 100.000 itens. Reduza o escopo antes de instalar.' }
    }
    [pscustomobject]@{Version=1;Id=[Guid]::NewGuid().ToString('N');FileRoots=$filePaths;RegistryRoots=$regPaths;Files=$files;Values=$values;Keys=$keys;Issues=$issues.ToArray();MetadataOnly=[bool]$MetadataOnly;SkipFileContent=[bool]$SkipFileContent}
}

function Get-EstratoChanges {
    [CmdletBinding()]param([Parameter(Mandatory)]$Before,[Parameter(Mandatory)]$After,[Parameter(Mandatory)][Collections.IDictionary]$Evidence)
    $beforeRoots = @($Before.FileRoots) + @($Before.RegistryRoots)
    $afterRoots = @($After.FileRoots) + @($After.RegistryRoots)
    if (($beforeRoots -join '|') -ne ($afterRoots -join '|')) { throw 'As raízes das duas capturas divergem.' }
    $issues = @($Before.Issues) + @($After.Issues)
    foreach ($scope in 'Files','Values','Keys') {
        $a = $Before.$scope
        $b = $After.$scope
        $tokens = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $a.Keys) { [void]$tokens.Add([string]$k) }
        foreach ($k in $b.Keys) { [void]$tokens.Add([string]$k) }
        foreach ($key in $tokens) {
            $old = $a[$key]
            $new = $b[$key]
            if ($new -and $old -and $new.Fingerprint -eq $old.Fingerprint) { continue }
            $one = if ($new) { $new } else { $old }
            $kind = $one.Kind
            $action = if (!$old) { 'Created' } elseif (!$new) { 'Deleted' } else { 'Modified' }
            $prefix = if ($scope -eq 'Files') { 'F|' } elseif ($scope -eq 'Values') { 'R|' } else { 'K|' }
            $proof = $Evidence[$prefix + $key]
            $reason = ''
            $owned = ($proof -is [bool] -and $proof) -or ($proof.Owned -is [bool] -and $proof.Owned -and $proof.Foreign -is [bool] -and !$proof.Foreign)
            if (!$owned) { $reason = 'Autoria exclusiva não confirmada para este item.' }
            if ($proof -and $proof.Foreign -eq $true) { $reason = 'Outro processo também alterou este item.' }
            if ($old -and $new -and $old.Kind -ne $new.Kind) { $reason = 'O tipo do objeto foi substituído.' }
            if ($kind -in 'RegistryKey','Directory' -and $action -eq 'Modified') { $reason = 'A restauração dos metadados alterados do recipiente não é suportada.' }
            if ($old -and $kind -in 'File','RegistryValue' -and $null -eq $old.Data) { $reason = 'Conteúdo anterior indisponível.' }
            if ($kind -eq 'File' -and $old -and $new -and $old.Security -ne $new.Security) { $reason = 'O descritor de segurança do arquivo também mudou.' }
            foreach ($issue in $issues) {
                if ($null -ne $issue -and (($scope -eq 'Files') -eq ($issue.Kind -eq 'File')) -and (Test-EstratoDentro $one.Path $issue.Path)) { $reason = 'Cobertura incompleta: ' + $issue.Reason; break }
            }
            $id = [Estrato.Reversao.Native]::Digest($Before.Id + '|' + $prefix + $key.ToUpperInvariant() + '|' + $old.Fingerprint + '|' + $new.Fingerprint)
            [pscustomobject]@{Id=$id;Kind=$kind;Path=$one.Path;Name=$one.Name;Action=$action;Eligible=[string]::IsNullOrEmpty($reason);Reason=$reason;Before=$old;After=$new;Sequence=([int]($kind -notin 'Directory','RegistryKey'));SessionId=$Before.Id}
        }
    }
}

function ConvertTo-EstratoNativeItem {
    param($Data)
    if ($null -eq $Data) { return $null }
    if ($Data -is [Estrato.Reversao.Item]) { return $Data }
    $copy = [Estrato.Reversao.Item]::new()
    foreach ($p in 'Kind','Path','Name','Hash','Fingerprint','Identity','Security','Created','Written','Changed','Size','Type','Attributes') { $copy.$p = $Data.$p }
    if ($null -ne $Data.Data) { $copy.Data = $Data.Data }
    return $copy
}

function Undo-EstratoChange {
    [CmdletBinding()]param([Parameter(Mandatory)]$Change,[Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$JournalPath)
    # This function consumes only changes restored by trusted local orchestration. HTTP inputs contain IDs only.
    $id = [string]$Change.Id
    try {
        if (!$Change.Eligible -or $Change.SessionId -ne $State.Id -or $id -notmatch '^[0-9A-F]{64}$') { throw 'Item bloqueado ou pertencente a outra sessão.' }
        $isFile = $Change.Kind -in 'File','Directory'
        $prefix = if ($isFile) { 'F|' } elseif ($Change.Kind -eq 'RegistryValue') { 'R|' } elseif ($Change.Kind -eq 'RegistryKey') { 'K|' } else { throw 'Tipo não suportado.' }
        $key = if ($Change.Kind -eq 'RegistryValue') { $Change.Path + '|' + $Change.Name } else { $Change.Path }
        if ($State.Modo -eq 'Automatico') {
            if (!$State.Objetos -or !$State.Objetos.ContainsKey($prefix+$key)) { throw 'Objeto ausente do catálogo de alterações atribuídas.' }
        } else {
            $allowed = if ($isFile) { $State.FileRoots } else { $State.RegistryRoots }
            if (!@($allowed | Where-Object { Test-EstratoDentro $Change.Path $_ }).Count) { throw 'Item fora das raízes aprovadas.' }
        }
        $reId = [Estrato.Reversao.Native]::Digest($State.Id + '|' + $prefix + $key.ToUpperInvariant() + '|' + $Change.Before.Fingerprint + '|' + $Change.After.Fingerprint)
        if ($reId -cne $id) { throw 'Identificador não corresponde ao catálogo da sessão.' }

        $stream = [IO.FileStream]::new($JournalPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        try {
            $reader = [IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true,1024,$true)
            try { $lines = $reader.ReadToEnd().Split([char]10) } finally { $reader.Dispose() }
            $previous = @($lines | Where-Object { $_.Trim() -match ('^' + $id + '\s') } | Select-Object -Last 1)
            if ($previous.Count -and $previous[0] -match ' Applied\s*$') { return [pscustomobject]@{Id=$id;Status='AlreadyApplied';Message='Já revertido.'} }
            if ($previous.Count -and $previous[0] -match ' AlreadyAbsent\s*$') { return [pscustomobject]@{Id=$id;Status='AlreadyApplied';Message='A ausência deste item já foi confirmada em uma limpeza anterior.'} }
            if ($previous.Count -and $previous[0] -match ' Pending\s*$') { throw 'A tentativa anterior foi interrompida. Confirme o estado antes de tentar novamente.' }
            $stream.Position=$stream.Length
            $writeJournal = {param($status)
                $bytes=[Text.Encoding]::ASCII.GetBytes($id+' '+[DateTime]::UtcNow.ToString('o')+' '+$status+[Environment]::NewLine)
                $stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)
            }
            & $writeJournal 'Pending'
            try {
                $pre=ConvertTo-EstratoNativeItem $Change.Before
                $fp=if($null -ne $Change.After){[string]$Change.After.Fingerprint}else{$null}
                # Passing null to a .NET string parameter from PowerShell creates an empty string;
                # the native layer treats both forms as "expected absent".
                $applied=if ($isFile) { [Estrato.Reversao.Native]::UndoFile($Change.Path,$fp,$pre,($Change.Kind -eq 'Directory')) }
                elseif ([Estrato.Reversao.Native]::IsApprovedExtensionList($Change.Path)) {
                    if ($Change.Kind -ne 'RegistryValue' -or $Change.Action -ne 'Created') { throw 'A revisão de Approved exige um valor criado pela instalação.' }
                    [Estrato.Reversao.Native]::UndoApproved($Change.Path,$Change.Name,$fp,$State.ApprovedMarker,[IO.Path]::GetDirectoryName($JournalPath))
                } else { [Estrato.Reversao.Native]::UndoRegistry($Change.Path,$Change.Name,$fp,$pre,($Change.Kind -eq 'RegistryKey')) }
            } catch { & $writeJournal 'Blocked'; throw }
            if(!$applied){
                & $writeJournal 'AlreadyAbsent'
                return [pscustomobject]@{Id=$id;Status='AlreadyAbsent';Message='O item criado pela instalação já estava ausente na conferência. Nenhuma alteração aplicada.'}
            }
            & $writeJournal 'Applied'
        } finally {$stream.Dispose()}
        [pscustomobject]@{Id=$id;Status='Applied';Message='Alteração revertida.'}
    } catch {
        [pscustomobject]@{Id=$id;Status='Blocked';Message=$_.Exception.GetBaseException().Message}
    }
}
