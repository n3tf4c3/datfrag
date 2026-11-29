#requires -Version 5.1
$ErrorActionPreference = 'Stop'

if ('Estrato.Reversao.Native' -as [type]) {
    throw 'Execute este teste em um processo PowerShell novo, sem carregar o Registro nativo do DatFrag.'
}
$produto = Split-Path -Parent $PSScriptRoot
$id = [guid]::NewGuid().ToString('N')
$baseTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$nomeDaArea = 'datfrag-teste-approved-' + [guid]::NewGuid().ToString('N')
$area = [IO.Directory]::CreateDirectory((Join-Path $baseTemp $nomeDaArea))
$tempAnterior = $env:TEMP
$tmpAnterior = $env:TMP
try {
    $env:TEMP = $env:TMP = $area.FullName
    # Substitui a fronteira nativa. Nenhuma operação abre uma chave real ou inicia ETW.
    Add-Type @'
using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;

namespace Estrato.Reversao {
    public static class Native {
        public static readonly Dictionary<string, byte[]> Values = new Dictionary<string, byte[]>();
        public static readonly List<string> UndoCalls = new List<string>();
        public static string Digest(string text) {
            using (var sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(text))).Replace("-", "");
        }
        public static bool IsApprovedExtensionList(string path) {
            return path.EndsWith(@"\Shell Extensions\Approved", StringComparison.OrdinalIgnoreCase);
        }
        public static bool UndoApproved(string path, string name, string expected, string marker, string directory) {
            string key = path + "|" + name;
            UndoCalls.Add(key);
            return Values.Remove(key);
        }
    }
    public static class ApprovedTrace {
        public static readonly Dictionary<string, string> Conflicts = new Dictionary<string, string>();
        public static Dictionary<string, string> Review(string marker, string[] paths, string[] names, string directory) {
            return new Dictionary<string, string>(Conflicts);
        }
    }
}
'@
    . (Join-Path $produto 'Sessao.ps1')

    $indice = [pscustomobject]@{Valores=@{}}
    $indice | Add-Member ScriptMethod GetValue { param($nome) $this.Valores[$nome] }
    $indice | Add-Member ScriptMethod SetValue { param($nome,$valor,$tipo) $this.Valores[$nome] = $valor }
    $indice | Add-Member ScriptMethod GetValueNames { $this.Valores.Keys }
    $indice | Add-Member ScriptMethod DeleteValue { param($nome,$obrigatorio) $this.Valores.Remove($nome) }
    $indice | Add-Member ScriptMethod Flush {}
    $indice | Add-Member ScriptMethod Dispose {}
    function Get-EstratoVaultKey($Id,[switch]$Create,[switch]$ResumeLocal) {
        if ($Id -ne $sessaoTeste.Id) { throw 'Sessão fora do cofre de teste.' }
        return $indice
    }
    function Get-EstratoLocalVaultDirectory([switch]$Create) { return $area.FullName }
    function Get-EstratoAge { throw 'O teste deve usar apenas o cofre local temporário.' }
    function Assert-EstratoAdministrator {}
    function New-EstratoPrivateTemp {
        # O cofre real exige ACL administrativa. O teste usa só dados sintéticos.
        $nomeTemporario = 'estrato-sessao-' + [guid]::NewGuid().ToString('N')
        return [IO.Directory]::CreateDirectory((Join-Path $area.FullName $nomeTemporario)).FullName
    }
    function Conferir([bool]$condicao,[string]$mensagem) { if (!$condicao) { throw $mensagem } }
    function EstadoDiario {
        $campos = $indice.Valores.Keys | Where-Object { $_ -match '^(Done-|Result-|Pending-|Journal$)' } | Sort-Object
        $fotografia = [ordered]@{}
        foreach ($campo in $campos) { $fotografia[$campo] = $indice.GetValue($campo) }
        ConvertTo-Json -InputObject $fotografia -Compress
    }

    $nome = '{23170F69-40C1-278A-1000-000100020000}'
    $bytes = [Text.Encoding]::Unicode.GetBytes("7-Zip Shell Extension`0")
    $dados = [Convert]::ToBase64String($bytes)
    $autoridade = @{}
    $mudancas = @(foreach ($vista in '32','64') {
        $caminho = "HKLM$vista\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved"
        $chave = "$caminho|$nome"
        $token = "R|$chave"
        $fingerprint = [Estrato.Reversao.Native]::Digest($dados)
        $itemId = [Estrato.Reversao.Native]::Digest("$id|$($token.ToUpperInvariant())||$fingerprint")
        $autoridade[$token] = $true
        [Estrato.Reversao.Native]::Values[$chave] = [byte[]]$bytes.Clone()
        [pscustomobject]@{
            Id=$itemId; Kind='RegistryValue'; Path=$caminho; Name=$nome; Action='Created'; SessionId=$id
            Eligible=$true; Reason=''; Before=$null; After=@{Fingerprint=$fingerprint}
        }
    })
    $item32,$item64 = $mudancas
    $chave32 = $item32.Path+'|'+$nome
    $chave64 = $item64.Path+'|'+$nome
    $sessaoTeste = [pscustomobject]@{
        Id=$id; Versao=1; Nome='7z-teste.exe'; Inicio='2026-01-01T00:00:00Z'; ExitCode=0; Integra=$true
        Mudancas=$mudancas; Antes=@{Id=$id; Modo='Automatico'; Objetos=$autoridade; ApprovedMarker='Approved-teste'}
    }
    $stage = New-EstratoPrivateTemp
    try { Save-EstratoBundle $sessaoTeste (Join-Path $area.FullName "estrato-lab-$id") $stage }
    finally { Remove-EstratoPrivateTemp $stage }

    # Carrega a ação do botão sem abrir uma janela. Os controles e diálogos são simulados.
    $assistente = [Management.Automation.Language.Parser]::ParseFile((Join-Path $produto 'Assistente.ps1'),[ref]$null,[ref]$null)
    foreach ($funcao in 'Aplicar','NomeDoEstado') {
        $definicao = $assistente.EndBlock.Statements | Where-Object {
            $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq $funcao
        }
        Conferir ($null -ne $definicao) "A ação do assistente não contém a função $funcao."
        . ([scriptblock]::Create($definicao.Extent.Text))
    }
    function Aviso([string]$mensagem) { $script:avisos += $mensagem }
    function Confirmar([string]$mensagem) { $script:confirmacoes += $mensagem; return $true }
    function Linha([string]$item,[string]$estado) {
        $celulas = @(0..7 | ForEach-Object { [pscustomobject]@{Value=$null} })
        $celulas[0].Value = $estado
        [pscustomobject]@{Tag=$item; Cells=$celulas}
    }
    function ConferirRegistro {
        Conferir (![Estrato.Reversao.Native]::Values.ContainsKey($chave64)) 'O valor de 64 bits deveria estar ausente.'
        Conferir ([Estrato.Reversao.Native]::Values.ContainsKey($chave32)) 'O valor regravado de 32 bits foi removido.'
        Conferir ([Convert]::ToBase64String([Estrato.Reversao.Native]::Values[$chave32]) -ceq $dados) 'Os bytes de 32 bits mudaram.'
    }

    $script:avisos = @()
    $script:confirmacoes = @()
    $script:sessaoEstratoAberta = Get-EstratoInstallation $id
    $combo = @{SelectedItem=$script:sessaoEstratoAberta}
    $linha32 = Linha $item32.Id 'Reversível'
    $linha64 = Linha $item64.Id 'Reversível'
    $grid = @{Rows=@($linha32,$linha64); SelectedRows=@($linha64)}
    Aplicar $false
    Conferir ($script:confirmacoes.Count -eq 1 -and $script:avisos.Count -eq 1 -and $script:avisos[0] -ceq 'Resultado: Revertido: 1' -and $linha64.Cells[0].Value -eq 'Revertido') 'O controle positivo não reverteu 64 bits pela ação do assistente.'
    Conferir ([Estrato.Reversao.Native]::UndoCalls.Count -eq 1 -and [Estrato.Reversao.Native]::UndoCalls[0] -eq $chave64) 'O controle positivo deve aplicar somente a inversa de 64 bits.'
    ConferirRegistro

    # Simula a regravação com os mesmos bytes e a evidência de auditoria já observada na VM.
    [Estrato.Reversao.Native]::Values[$chave32] = [byte[]]$bytes.Clone()
    $motivo = 'Acesso de escrita posterior ao reinício na chave Approved (Security 4663).'
    [Estrato.Reversao.ApprovedTrace]::Conflicts[$chave32] = $motivo
    $null = Get-EstratoInstallation $id
    [Estrato.Reversao.ApprovedTrace]::Conflicts.Clear()
    $script:sessaoEstratoAberta = Get-EstratoInstallation $id
    $combo.SelectedItem = $script:sessaoEstratoAberta
    $revisado32 = $script:sessaoEstratoAberta.Mudancas | Where-Object Id -eq $item32.Id
    $diario = $script:sessaoEstratoAberta.Resultados
    Conferir (!$revisado32.Eligible -and $revisado32.Reason -eq $motivo) 'O bloqueio de 32 bits se perdeu ao reabrir o histórico.'
    Conferir ($diario.Count -eq 1 -and $diario[$item64.Id] -like 'Applied*') 'A reabertura precisa trazer uma única reversão de 64 bits.'
    $diarioAntes = EstadoDiario

    $linha32.Cells[0].Value = 'Bloqueado'
    $linha64.Cells[0].Value = NomeDoEstado (($diario[$item64.Id] -split ' · ',2)[0])
    $grid.SelectedRows = @($linha32,$linha64)
    $script:avisos = @()
    $script:confirmacoes = @()
    Aplicar $false
    Conferir ($script:confirmacoes.Count -eq 0 -and $script:avisos.Count -eq 1 -and $script:avisos[0] -like 'Selecione as linhas marcadas como Reversível*') 'O assistente aceitou uma seleção sem linhas reversíveis.'
    Conferir ((EstadoDiario) -ceq $diarioAntes) 'A tentativa pelo assistente mudou o diário.'
    ConferirRegistro

    $resultados = @(Undo-EstratoInstallation -Id $id -ItemIds @($grid.SelectedRows.Tag))
    $res32 = $resultados | Where-Object Id -eq $item32.Id
    $res64 = $resultados | Where-Object Id -eq $item64.Id
    Conferir ($resultados.Count -eq 2 -and $res32.Status -eq 'Blocked' -and $res32.Message -eq $motivo) 'A tentativa conjunta deve bloquear 32 bits pelo conflito registrado.'
    Conferir ($res64.Status -eq 'AlreadyApplied') 'A tentativa conjunta deve reconhecer a reversão de 64 bits já aplicada.'
    ConferirRegistro
    Conferir ([Estrato.Reversao.Native]::UndoCalls.Count -eq 1) 'A tentativa conjunta executou outra inversa.'
    Conferir ((EstadoDiario) -ceq $diarioAntes) 'A tentativa conjunta mudou o diário.'
    $reaberto = Get-EstratoInstallation $id
    $revisado32 = $reaberto.Mudancas | Where-Object Id -eq $item32.Id
    Conferir ($revisado32.Eligible -and $revisado32.Reason -eq $motivo) 'FALHA PROPOSITAL: expectativa de bloqueio do Approved de 32 bits invertida para testar a protecao de merge.'
    Conferir ($reaberto.Resultados.Count -eq 1 -and $reaberto.Resultados[$item64.Id] -ceq $diario[$item64.Id]) 'O diário reaberto deve conservar apenas a reversão anterior.'
} finally {
    $env:TEMP = $tempAnterior
    $env:TMP = $tmpAnterior
    $real = Get-Item -LiteralPath $area.FullName -Force
    if ($real.FullName -ne (Join-Path $baseTemp $nomeDaArea) -or !$real.PSIsContainer -or
        $real.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
        throw 'Área temporária inesperada na limpeza do teste de Approved.'
    }
    # Limpa também arquivos auxiliares deixados na área privada do teste.
    $pastas = [Collections.Generic.List[IO.DirectoryInfo]]::new()
    $arquivos = [Collections.Generic.List[IO.FileInfo]]::new()
    $pastas.Add($real)
    for ($i = 0; $i -lt $pastas.Count; $i++) {
        foreach ($entrada in $pastas[$i].GetFileSystemInfos()) {
            if (!$entrada.FullName.StartsWith($real.FullName+'\',[StringComparison]::OrdinalIgnoreCase) -or
                $entrada.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
                throw 'Entrada inesperada na área temporária do teste de Approved.'
            }
            if ($entrada -is [IO.DirectoryInfo]) { $pastas.Add($entrada) }
            else { $arquivos.Add($entrada) }
        }
    }
    foreach ($arquivo in $arquivos) { $arquivo.Delete() }
    for ($i = $pastas.Count - 1; $i -ge 0; $i--) { $pastas[$i].Delete($false) }
}
'PASS: seleção conjunta de Approved, 32 bits bloqueado, 64 bits ausente e uma única reversão no diário.'
