# Programa portátil e instalador MSI no Windows Server 2025 Evaluation

Em 30 de novembro de 2026, o DatFrag do commit `8610935` acompanhou um instalador MSI e um programa portátil em VMs descartáveis de Windows Server 2025 Standard Evaluation, no VMware Workstation 26.0.0. As VMs não tinham rede, USB, pastas compartilhadas ou aceleração 3D. O convidado conferiu o nome do computador, o rótulo do volume, o fabricante VMware e a ausência de adaptador de rede ativo antes de cada cenário. As medições saíram pela porta serial. Process Monitor 4.13 x64 foi conferido pelo SHA-256 aceito pelo DatFrag.

Nos dois cenários, a captura usou o modo automático de `New-EstratoInstallation`. Um processo fora da árvore gravou um item vizinho no mesmo lugar que o programa. Outro processo reabriu a sessão salva e aplicou `Undo-EstratoInstallation -All`, o mesmo caminho do botão **Limpar pelo histórico**.

## MSI do 7-Zip 26.06 x64

O arquivo `7z2606-x64.msi` da release oficial tinha SHA-256 `6dc822569e777d9a3ecd5ffcbc22b55600af87e6c5d9810a64e8566cf5a4af9f`, igual ao digest publicado. A instalação foi silenciosa (`/qn /norestart`), no destino padrão. A sessão `4f70bed1f4f94786ae5ba6ad5670d725` ficou íntegra, com cobertura VSS e saída zero.

A árvore acompanhada teve um único processo, o `msiexec.exe` cliente iniciado pelo DatFrag, durante 4,1 segundos. O histórico registrou **zero mudanças**, nem elegíveis nem bloqueadas. O DatFrag avisou que ações de um serviço MSI preexistente podem ficar sem vínculo com a árvore. **Limpar pelo histórico** não teve itens para aplicar.

| Objeto | Antes | Depois de instalar | Depois de limpar pelo histórico | Depois do desinstalador do Windows |
| --- | --- | --- | --- | --- |
| `C:\Program Files\7-Zip` | Ausente | 107 arquivos | 107 arquivos | Só o arquivo do terceiro |
| Desinstalação `{23170F69-40C1-2702-2606-000001000000}` | Ausente | Presente, `WindowsInstaller = 1`, estado 5 | Igual | Ausente |
| `HKLM64\Software\7-Zip` (`Path`, `Path64`) | Ausente | Presente | Presente | Ausente |
| CLSID, menu de contexto e `Approved` de 64 bits | Ausentes | Presentes | Presentes | Ausentes |
| `App Paths\7zFM.exe` | Ausente | Valor padrão e `Path` | Igual | Ausente |
| Atalhos do menu Iniciar comum | Ausentes | Dois | Dois | Ausentes |
| Cópia em `C:\Windows\Installer` | Nenhuma | Um `.msi` | Um `.msi` | Nenhuma |
| `datfrag-qa-vizinho.txt`, gravado por outro processo | Ausente | Criado | Mesmo SHA-256 | Mesmo SHA-256 |

O desinstalador do Windows (`msiexec /x`) terminou com saída zero depois da tentativa de limpeza. Ele removeu o produto e preservou o arquivo do terceiro, e por isso a pasta continuou existindo. O trace não foi exportado neste ensaio. A árvore com um único processo e o aviso do DatFrag indicam que o serviço do Windows Installer, fora da árvore, gravou os arquivos e o Registro.

## Autoruns portátil

O `Autoruns64.exe` 14.3, assinado pela Microsoft Corporation (SHA-256 `d8deb836731fdf760898b377347ca4ff57e750c09f07e2cbaab43b0060a89dce`), rodou a partir de uma pasta própria, com `-accepteula`.

Três rodadas falharam no roteiro de teste, antes de qualquer conclusão sobre o DatFrag:

- A primeira procurou a janela pelo título errado. O título real é só `Autoruns`.
- A segunda e a terceira travaram ao consultar a janela pela automação de interface enquanto a varredura ocupava a thread de interface do programa.

A quarta rodada usou somente chamadas Win32 sem espera bloqueante:

1. A janela `Autoruns` do PID 904 apareceu.
2. Depois de 90 segundos, o roteiro enviou `WM_CLOSE`.
3. O processo não saiu em 120 segundos e foi encerrado à força, sem filhos restantes.
4. A fotografia final começou às 11:07:42, e a conferência de autoria às 11:08:13.
5. Às 11:12:18, `New-EstratoInstallation` falhou com esta mensagem:

> The process cannot access the file '…\estrato-sessao-8c2ac65ac2c5438ba5df9563b99ce89f\eventos-1.pml' because it is being used by another process.

Nenhuma sessão ficou disponível para limpar pelo histórico.

O código explica a sequência:

- A conversão do PML para XML tem limite de 240 segundos (`instalador/Sessao.ps1:305`). O intervalo observado, 245 segundos, coincide com esse limite.
- Ao exceder o tempo, `Invoke-EstratoProcmon` lança a exceção e libera o handle, mas não encerra o Process Monitor conversor (`instalador/Sessao.ps1:83-85`).
- O `finally` de `New-EstratoInstallation` chama `Remove-EstratoPrivateTemp` (`instalador/Sessao.ps1:366`), que apaga arquivo por arquivo (`instalador/Cofre.ps1:25`). Com o conversor ainda aberto, a exclusão de `eventos-1.pml` lança uma nova exceção. Essa exceção substitui a de tempo esgotado e deixa o restante do trace na pasta temporária.
- O nome `eventos-1.pml` mostra que o arquivo de apoio do Process Monitor passou para uma segunda parte durante uma captura de cerca de 4 minutos.

O erro original não foi preservado. A causa por tempo esgotado é a leitura mais provável, mas não foi confirmada no convidado. A quinta rodada mediu a mesma conversão em 6 minutos, acima dos 240 segundos.

## Autoruns portátil depois da correção da conversão

A correção está na branch `claude/conversao-procmon-limpeza`, ainda sem commit. A rodada usou a correção sobre `8610935`; depois, a branch passou a partir de `4ba39f3`, que inclui o PR #6. Ela faz quatro coisas:

- O conversor é encerrado quando o tempo esgota.
- O limite da conversão é de 240 segundos mais 1 segundo por MiB do PML, com teto de 2 horas.
- A limpeza da área temporária espera até 15 segundos por um arquivo preso.
- Uma falha na limpeza vira aviso e não substitui o erro da sessão.

A VM recebeu `instalador/Sessao.ps1` com SHA-256 `d61e06f55e66fd145848102ab0a3106d0661f0f0589eadd2e0ff40b5e95764ce` e `instalador/Cofre.ps1` com SHA-256 `69c6e2c342ac820408c594e4ae7369ffc10699b3be5d9ffcbf6904bddc5f406c`. O cenário foi o da quarta rodada, e o roteiro passou a amostrar a cada 3 segundos a pasta privada da sessão e as instâncias do Process Monitor.

1. A janela `Autoruns` do PID 2668 apareceu às 13:53:36. O `WM_CLOSE` saiu às 13:55:06, o processo não saiu em 120 segundos e foi encerrado à força às 13:57:07.
2. Às 13:57:49, o DatFrag mediu 11.291 MiB de PML, divididos em `eventos.pml`, `eventos-1.pml` e `eventos-2.pml`, e informou o limite de 120 minutos.
3. A conversão terminou às 14:03:55, em cerca de 6 minutos, com saída zero. O XML chegou a 8.708.115.645 bytes, cerca de 8,1 GiB.
4. Logo depois, `New-EstratoInstallation` falhou com esta mensagem:

> The input document has exceeded a limit set by MaxCharactersInDocument.

A mensagem vem de `Test-EstratoProbes`, que em `8610935` lia o XML com limite de 512 MB, antes do `LeitorXml`. Às 14:04:26 não havia pasta `estrato-sessao-*` no TEMP nem Process Monitor em execução, e a limpeza não gerou aviso.

A correção resolveu o que se propunha:

- a conversão concluiu dentro do novo limite;
- o erro informado é a causa real;
- os cerca de 19 GiB de PML e XML saíram do disco do convidado.

O programa portátil continua sem sessão para limpar pelo histórico. Quatro minutos de varredura do Autoruns geram um XML oito vezes maior que o limite de 1 GiB do `LeitorXml`. Com o PR #6, que aplica esse limite também às sondas, a sessão seria gravada como incompleta, sem itens aplicáveis. Esse caminho não foi repetido na VM. Para esse tipo de programa, o trace precisa ser reduzido antes da leitura.

## Evidência

Os JSON com as medições estão em `qa/portatil-msi-vm`:

- [origem do MSI](portatil-msi-vm/origem-msi.json) e [resultado do MSI](portatil-msi-vm/resultado-msi.json);
- [origem do portátil](portatil-msi-vm/origem-portatil.json) e [resultado do portátil](portatil-msi-vm/resultado-portatil.json);
- [origem da quinta rodada](portatil-msi-vm/origem-portatil-rodada5.json) e [resultado da quinta rodada](portatil-msi-vm/resultado-portatil-rodada5.json). O campo `commit` da origem é a base `8610935`; o código corrigido é identificado pelos SHA-256 acima.

No resultado do MSI, o nome `(padrão)` aparece com acentuação corrompida, porque o roteiro do convidado foi lido como ANSI pelo Windows PowerShell 5.1. As VMs das quatro rodadas foram descartadas.
