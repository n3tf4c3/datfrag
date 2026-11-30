# Instalação MSI no modo automático

Em 30 de novembro de 2026, o ensaio do [MSI do 7-Zip 26.06 x64](portatil-msi.md#msi-do-7-zip-2606-x64) terminou com a sessão íntegra, mas com zero mudanças no catálogo. Este relatório mostra por que isso acontece, o que o histórico deve mostrar e qual caminho é seguro para desfazer um produto MSI. Os testes reais rodaram em VMs VMware descartáveis de Windows Server 2025 Evaluation, sem rede, USB ou pastas compartilhadas. O MSI tinha o SHA-256 `6DC82256…A4AF9F` da release oficial, e o Process Monitor 4.13 x64 foi conferido pelo hash aceito pelo DatFrag.

## Resposta curta

1. **Quem grava é o serviço.** O trace mostrou o cliente `msiexec.exe /i` (PID 6120, Administrator, integridade High) com 3 gravações, nenhuma no produto. As 1.511 gravações da instalação vieram de `msiexec.exe /V` (PID 3144, filho de `services.exe`, NT AUTHORITY\SYSTEM, integridade System, sessão de logon 0x3e7). O serviço estava parado e foi iniciado 0,47 s depois do cliente.
2. **Existe um vínculo verificável.** O próprio serviço grava os eventos MsiInstaller 1040 e 1042 no log de Aplicativo. Cada um traz o caminho do pacote e o PID do cliente. No ensaio, os dois tinham o PID de escritor 3144 e o cliente 6120, a raiz da árvore, e caíram dentro da vida dele.
3. **O histórico deve listar, não desfazer.** As gravações do serviço entram como itens não elegíveis, com motivo, e o antes e depois aparece onde as fotografias cobrem. O produto sai pelo desinstalador do Windows.

A opção recomendada foi aprovada e está implementada. O resto deste documento traz a evidência e os riscos.

## Por que o catálogo ficava vazio

- `instalador/Arvore.cs` coloca no job object só o processo iniciado. Para um `.msi`, esse processo é o `msiexec.exe /i` cliente (`instalador/Sessao.ps1`, na linha que monta o lançador).
- O serviço `msiserver` é iniciado pelo gerenciador de serviços. Ele é filho de `services.exe` e nunca entra no job.
- `LeitorXml.Finalizar`, em `instalador/Evidencia.ps1`, descartava todo objeto que a árvore não tocou (`if(!e.proprio)continue;`).
- `Get-EstratoAutomaticComparison`, em `instalador/Automatico.ps1`, monta `Changes` só a partir desses itens.

Sem nenhum item da árvore, o histórico mostrava zero mudanças. O aviso sobre "serviço MSI preexistente" também era impreciso: o serviço nem estava rodando antes.

## O que o trace mostrou

O XML que o DatFrag analisou teve 596.528.660 bytes e 1.422.683 eventos. O roteiro do convidado guardou o arquivo antes da limpeza da pasta privada, e a análise rodou no host, só lendo o XML ([resumo](msi-servico-vm/trace-servico.json)).

| Processo | Identidade | Gravações durante a vida do cliente | Na pegada do 7-Zip |
| --- | --- | --- | --- |
| `msiexec.exe /i …7z2606-x64.msi /qn /norestart` (6120) | Administrator, High, filho do coletor | 3 | 0 |
| `msiexec.exe /V` (3144) | SYSTEM, System, filho de `services.exe` (768) | 1.511 | 1.420 em 288 objetos |
| System (4) | Descarga de cache | 437, mais 780 depois | 184, mais 46 depois |
| `compattelrunner.exe` (1548) | Telemetria do Windows | 489, todas depois | 34, num hive de aplicativo |

O serviço gravou em `C:\Program Files\7-Zip`, no menu Iniciar comum, em `HKLM\Software\Microsoft\Windows\CurrentVersion` (Uninstall, App Paths, `Installer\UserData`), em `HKCR\Installer\Products` e `Features`, no CLSID da extensão, no cache `C:\Windows\Installer` (pacote em cache, `SourceHash{ProductCode}`, `inprogressinstallinfo.ipi`), no script de reversão `C:\Config.Msi\*.rbs` e no `HKCU` da própria conta SYSTEM (`RestartManager`). Todas as gravações do serviço ocorreram entre o início e a saída do cliente. O pacote do 7-Zip não tem tabela CustomAction, então não houve servidor de ações personalizadas.

## O vínculo entre o serviço e o cliente

O [log de Aplicativo do convidado](msi-servico-vm/eventos-msiinstaller.json) foi extraído do disco da VM desligada e lido no host com `Get-WinEvent -Path`.

| Evento | Hora (UTC) | Escritor | Propriedades |
| --- | --- | --- | --- |
| 1040, início da transação | 20:28:42,654 | 3144 | pacote do DatFrag, cliente 6120 |
| 11707 e 1033, produto instalado | 20:28:46,249 | 3144 | dados binários com `{23170F69-40C1-2702-2606-000001000000}` |
| 1042, término da transação | 20:28:46,265 | 3144 | pacote do DatFrag, cliente 6120 |

O cliente viveu de 20:28:41,197 a 20:28:46,331. As transações seguintes do ensaio (reinstalar, reparar e desinstalar) tinham outros PIDs de cliente e ficaram fora dessa janela. A mensagem do evento é traduzida pelo Windows, por exemplo "ID de Processo do Cliente". O DatFrag lê as propriedades do evento, que não dependem do idioma.

Outros vínculos avaliados:

- **ProductCode.** Está no banco do pacote, nos dados binários do 11707 e do 1033 e no nome da chave Uninstall. Identifica o produto, mas não diz quem pediu a instalação.
- **`Installer\UserData` e `Classes\Installer`.** Provam que o produto ficou registrado. Não guardam o PID do cliente.
- **Servidor de ações personalizadas.** Não existe neste pacote. Quando existir, ele é filho do serviço e o DatFrag o trata como parte dele.
- **Mutex `_MSIExecute`.** Só uma sequência de execução roda por vez ([documentação](https://learn.microsoft.com/windows/win32/msi/-msiexecute-mutex)), mas o mutex não identifica o cliente e não cobre instalações aninhadas.

Regra adotada: a transação fica **vinculada** quando todo evento 1040 e 1042 dentro da vida da árvore, com 2 s de folga, satisfaz quatro condições:

- foi gravado por um processo do serviço visto no trace;
- traz o PID de um processo da árvore que estava vivo naquele momento;
- abre e fecha dentro da sessão;
- usa o mesmo pacote nos dois eventos.

Qualquer outra transação no intervalo, um evento gravado por outro processo ou a falha de leitura do log deixam a sessão **sem vínculo**. O vínculo só muda o texto do motivo; nenhum item fica elegível por causa dele.

Limites desta evidência: um único pacote, sem ações personalizadas, instalado por `msiexec /i`. Um bootstrapper EXE que chame `MsiInstallProduct` dentro do próprio processo, instalações aninhadas e pacotes por usuário ainda não foram ensaiados. A regra os trata do mesmo jeito: o PID do cliente precisa ser da árvore.

## Desfazer metade de um produto MSI

No ensaio, o roteiro simulou o que uma reversão item a item conseguiria alcançar dentro da cobertura do catálogo. Ele apagou `Program Files\7-Zip`, os atalhos, `HKLM64\SOFTWARE\7-Zip`, a chave Uninstall, App Paths e o valor Approved. O registro do Windows Installer ficou intacto, porque o catálogo exclui `Classes`, a área `Microsoft` fora de Uninstall, App Paths e Approved, e a pasta do Windows ([logs resumidos](msi-servico-vm/meia-reversao.json)).

| Passo depois da meia reversão | O que o Windows Installer fez |
| --- | --- |
| Estado do produto | Continuou "instalado gerenciado e por máquina", com todos os componentes `Installed: Local`. |
| `msiexec /i` do mesmo pacote | Entrou em manutenção e recopiou 106 arquivos e 9 valores. A limpeza se desfez sozinha. |
| `msiexec /fa {ProductCode}` | Recopiou os 106 arquivos. |
| Nova meia reversão, depois `msiexec /x {ProductCode}` | Removeu o produto com saída 0: 106 remoções de arquivo e 16 de Registro. |

Riscos de reverter só parte de um produto registrado:

1. **Produto fantasma.** O Windows Installer continua com o produto registrado (`UserData`, `Classes\Installer`, pacote em cache, contagem de componentes), mas a chave Uninstall sumiu. O produto deixa de aparecer em Aplicativos instalados e só sai com o ProductCode.
2. **Ressurreição.** Reparo, reexecução do pacote ou autorreparo por atalho anunciado ou ativação COM recopiam o que o DatFrag removeu. O usuário vê a limpeza "voltar".
3. **Referências quebradas.** CLSID, manipulador de menu de contexto e outros registros em `Classes` ficam apontando para DLLs apagadas.
4. **Componentes compartilhados.** Arquivos e contagens em `SharedDLLs` ou de outro produto podem ser apagados ou ficar errados, quebrando um terceiro.
5. **Atualizações e patches.** Uma atualização maior ou um patch MSP parte de um produto registrado que já não existe no disco.
6. **Sem transação única.** O desinstalador do Windows tem script de reversão (`Config.Msi`). A reversão item a item não tem uma transação que cubra o produto inteiro.

## Opções

| Opção | O que faz | Avaliação |
| --- | --- | --- |
| **A. Listar como não elegível** (recomendada) | Lista as gravações do serviço com motivo e antes e depois, confere o vínculo pelo log, identifica o produto e orienta a usar o desinstalador do Windows. | Resolve o catálogo vazio sem novos riscos. Implementada no protótipo. |
| B. Atribuir o serviço à árvore e desfazer item a item | Torna elegíveis as gravações vinculadas. | Rejeitada. Produz exatamente a meia reversão acima. |
| C. Desfazer pelo Windows Installer | Um botão chama `msiexec /x {ProductCode}` numa nova sessão monitorada. | Possível próximo passo. Exigiria vínculo comprovado, produto ausente antes e registrado depois, nenhum produto relacionado removido por atualização maior e confirmação explícita. |

A opção C remove o produto pelo mesmo mecanismo que o instalou e preserva arquivos de terceiros. O ensaio anterior mostrou isso: o arquivo vizinho sobreviveu ao `msiexec /x`. Ela fica para depois porque é uma ação destrutiva nova e precisa de ensaio próprio, inclusive com atualização maior.

## O que o protótipo muda

- `instalador/Evidencia.ps1`: o leitor identifica o serviço (`System32\msiexec.exe` cujo pai é `System32\services.exe`) e seus descendentes. Gravações deles enquanto algum processo da árvore está vivo viram itens `servicoMsi`, com autoria `Owned=false` e `Foreign=true`. Gravações fora dessa janela só são contadas.
- `instalador/Automatico.ps1`: `Get-EstratoMsiTransactions` lê os eventos 1040 e 1042, `Resolve-EstratoMsiLink` aplica a regra de vínculo e `Get-EstratoMsiObservedChanges` monta o antes e depois sem guardar conteúdo. As mudanças entram em `Mudancas` com `Eligible=false` e `Origem='ServicoMsi'`, nunca no catálogo `Objetos`. O resumo `Msi` vai para o histórico com o estado do vínculo e os produtos achados em `Uninstall\{GUID}\DisplayName`.
- `instalador/ArquivosAuto.cs` e `ArquivosAuto.ps1`: leitura antes e depois de um caminho observado, com as mesmas regras de destino da reversão e sem pré-imagem.
- `instalador/RegistroAuto.ps1`: a leitura equivalente no índice do Registro. Itens com ressalva do leitor, como o `HKCU` da conta SYSTEM, ficam só como observação.
- `instalador/Sessao.ps1` e `instalador/Assistente.ps1`: o aviso genérico sobre MSI só aparece quando não há resumo. A orientação usa o nome do produto e lembra que esses itens saem pelo desinstalador do Windows.

Na tentativa 2, a VM rodou o protótipo antes da correção da hora do filtro. A sessão ficou íntegra com 491 itens do serviço e 144 diferenças não elegíveis, em vez de zero. O vínculo saiu como ausente porque o Windows PowerShell 5.1 interpreta um `StartTime` com `Kind=Utc` como hora local, e a consulta pulava os eventos. A correção usa a hora local, e um teste prende esse comportamento.

## Verificação

- `instalador/tests/Test-Evidencia.ps1` cobre: identificação do serviço e do servidor de ações; `msiexec.exe` falso com outro pai ou outra imagem; gravações antes e depois da árvore; objeto da árvore também gravado pelo serviço, que continua em conflito.
- `instalador/tests/Test-Pacote7Zip.ps1` cobre: vínculo com transação própria, ausente, de outro cliente, sem término, com término depois da árvore, de transação anterior, com PID reaproveitado, com pacote trocado e com evento gravado fora do serviço; falha de leitura do log; formato real do evento 1040 e hora local do filtro; itens nunca elegíveis; ressalva de `HKCU` alheio; captura incompleta.
- Cada um desses testes falhou ao desligar a mudança que ele protege.
- `Resolve-EstratoMsiLink` com o log e os horários reais da tentativa 3 resultou em vínculo com o cliente 6120.
- `powershell.exe -NoProfile -NonInteractive -File .\Testar-DatFrag.ps1` passou 12/12 sobre `8f39e75`, no PowerShell do usuário (painel Terminal do app Claude, fora da sandbox).
- Numa quarta VM, a validação de ponta a ponta com a correção não chegou a gravar a sessão. `Test-EstratoProbes` (`instalador/Sessao.ps1`) lia o XML com `MaxCharactersInDocument=512MB`, e o trace daquela instalação passou desse limite. Os traces de MSI num Windows Server recém-instalado ficaram entre 579 e 597 MB. Esse limite já existia antes do protótipo. O PR #6 alinhou a conferência ao limite de 1 GiB do `LeitorXml`.
- Numa quinta VM, sobre `4fb3a65`, a validação de ponta a ponta passou com um trace de 866.514.233 bytes (826 MiB), acima do antigo limite de 512 MiB e abaixo de 1 GiB ([resultado](msi-servico-vm/validacao-trace-grande.json)). O convidado rodou `New-EstratoInstallation` com o MSI em `/qn`, depois `Undo-EstratoInstallation -All`, o mesmo caminho do botão "Limpar pelo histórico", e por fim o `msiexec /x`.
  - A sessão ficou íntegra, com saída 0, em 3 min 15 s. As sondas de início e fim foram achadas no XML.
  - O vínculo foi confirmado: o 1040 e o 1042 foram gravados pelo serviço (PID 5900) e trazem o cliente 5856, raiz da árvore.
  - O histórico listou 491 itens do serviço e 139 diferenças (108 arquivos, 2 pastas, 2 chaves e 27 valores), nenhuma elegível, e identificou o produto "7-Zip 26.06 (x64 edition)".
  - A limpeza pelo histórico bloqueou as 139 diferenças e deixou o produto instalado, com 106 arquivos. O histórico reaberto manteve as 139 diferenças, o tamanho do trace e o resumo do vínculo.
  - O `msiexec /x` removeu o produto com saída 0, sem deixar arquivos em `Program Files\7-Zip`.

## Pendências

- A opção C depende de decisão.
- Dentro do app Claude, `qa/Estados.Arquivos.ps1` falha também num export limpo de HEAD ("Este objeto não pode ser aberto em uma transação"), e passa no terminal do Windows. A causa provável é a virtualização do pacote MSIX do app sobre os processos que ele inicia.
