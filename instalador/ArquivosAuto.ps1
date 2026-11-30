#requires -Version 5.1
# Called by the local collector between the Procmon probes. Only FilePair is
# serializable session content. The requesters and their device names stay private.
function New-EstratoFileBaseline {
    [CmdletBinding()]param([Parameter(Mandatory)][Guid]$SessionId)
    $helper = Join-Path $PSScriptRoot 'bin\VssEstrato.exe'
    return [Estrato.Reversao.Native+InstallFileBaseline]::new($helper,$SessionId)
}

function Complete-EstratoFileBaseline {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline)
    $Baseline.Complete()
}

function Get-EstratoAutoFilePair {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline,[Parameter(Mandatory)]$Target)
    return $Baseline.ReadInstallerEvidence($Target.PSObject.BaseObject)
}

function Get-EstratoObservedFilePair {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline,[Parameter(Mandatory)][string]$Path)
    return $Baseline.ReadObservedChange($Path)
}

function Close-EstratoFileBaseline {
    [CmdletBinding()]param([Parameter(Mandatory)]$Baseline)
    $Baseline.Dispose()
}
