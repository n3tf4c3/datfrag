# Instalação real e reversão seletiva no Windows Sandbox

Em 28 de novembro de 2026, o Estrato executou o instalador x64 oficial do 7-Zip 26.06 em um convidado Windows descartável e conferiu os efeitos da reversão por releitura de arquivos e Registro. A captura inicial para o raio-X, a instalação monitorada pelo produto e a prova com processo filho foram execuções distintas.

## Regravação idêntica do 7-Zip sem ETW no boot intermediário

O DatFrag monitorou uma nova instalação do 7-Zip 26.06 na sessão `b6695f1e9e3241ce8e1d7457536b9c03` da mesma VM Windows Server 2025 Evaluation. Os registros de inicialização do Sistema foram 244, 537 e 734. As três sessões ETW de `Approved` do DatFrag ficaram ausentes antes e depois da regravação no boot intermediário. A coleta foi retomada no boot final, antes da primeira abertura do histórico.

No boot intermediário, um processo PowerShell separado (PID 6752) regravou somente o valor do 7-Zip na vista de 32 bits. A chamada a `RegSetValueExW` pelo handle `0xaec` retornou zero e gravou os mesmos 44 bytes do `REG_SZ` instalado. O log de Segurança registrou o acesso de escrita à chave (4663, registro 775), com o mesmo PID e handle, e registrou zero eventos 4657 para esse valor. A última alteração da chave de 32 bits indicava o mesmo horário ao fim da captura e ao reabrir o histórico.

Após o segundo reinício, a interface e a API bloquearam a reversão de 32 bits. O DatFrag citou o evento 4663, e o diário ficou sem reversões. A leitura nativa confirmou os mesmos 44 bytes e SHA-256 após a tentativa. A entrada de 64 bits continuou reversível e ficou fora da seleção. [Medições e auditoria](7zip-vm-evaluation/approved-sem-etw-regravacao-identica.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-sem-etw-regravacao-identica.png)

### Reversão só de 64 bits na mesma sessão

Depois de ligar novamente a mesma VM, o DatFrag reabriu a sessão `b6695f1e9e3241ce8e1d7457536b9c03`. Pela interface, a seleção incluiu somente o valor de 64 bits. O diário registrou uma reversão, e o histórico reaberto mostrou 64 bits como **Revertido** e 32 bits como **Bloqueado**.

| Vista de Approved | Antes de desfazer | Após desfazer |
| --- | --- | --- |
| 64 bits | `REG_SZ` de 44 bytes | Valor ausente, Win32 2 |
| 32 bits | `REG_SZ` de 44 bytes | Mesmo tipo, tamanho e SHA-256 |

A releitura por `RegQueryValueExW` confirmou que a chave de 64 bits continuava presente e que apenas o valor selecionado saiu. O SHA-256 da entrada regravada de 32 bits também correspondeu à leitura do ensaio anterior. [Leituras e diário](7zip-vm-evaluation/approved-sem-etw-reversao-64.json) · [Histórico na VM](7zip-vm-evaluation/approved-sem-etw-reversao-64.png)

Após desligar e ligar a VM (registro de inicialização 1177), reabrimos a mesma sessão. O diário conservou a reversão de 64 bits como único item aplicado. A interface manteve **Revertido** em 64 bits e **Bloqueado** em 32 bits, com o mesmo motivo. No Registro, a entrada de 64 bits continuou ausente, e a de 32 bits manteve o tipo `REG_SZ`, os 44 bytes e o mesmo SHA-256. [Leitura após ligar novamente](7zip-vm-evaluation/approved-sem-etw-persistencia-apos-boot.json) · [Histórico após ligar novamente](7zip-vm-evaluation/approved-sem-etw-persistencia-apos-boot.png)

### Tentativa de reverter a entrada bloqueada de 32 bits

No boot de registro 1372, reabrimos a mesma sessão e selecionamos só o valor de 32 bits. **Desfazer selecionados** pediu uma linha reversível e encerrou a tentativa antes da confirmação. Um pedido direto à API pelo mesmo ID retornou `Blocked` e citou o evento de Segurança 4663, registro 775.

As leituras nativas antes e após cada tentativa confirmaram que o valor regravado de 32 bits manteve o tipo `REG_SZ`, os 44 bytes e o mesmo SHA-256. A chave de 64 bits continuou presente, e seu valor do 7-Zip continuou ausente (Win32 2). O diário manteve apenas a reversão anterior de 64 bits. [Leituras, resposta da API e diário](7zip-vm-evaluation/approved-sem-etw-tentativa-32.json) · [Aviso na interface](7zip-vm-evaluation/approved-sem-etw-tentativa-32.png)

### Tentativa com as duas entradas de Approved selecionadas

No boot de registro 1569, reabrimos a mesma sessão e selecionamos as linhas de 32 e 64 bits juntas. **Desfazer selecionados** informou que era preciso selecionar uma linha reversível. Uma única chamada à API com os dois IDs retornou `Blocked` para 32 bits e `AlreadyApplied` para 64 bits.

Antes e depois das tentativas, o valor regravado de 32 bits manteve o tipo `REG_SZ`, os 44 bytes e o mesmo SHA-256. O valor de 64 bits permaneceu ausente (Win32 2), com a chave ainda presente. O diário conservou uma única reversão, a anterior de 64 bits. Os registros de aplicação no cofre também eram idênticos antes e depois. [Aviso na interface](7zip-vm-evaluation/approved-sem-etw-selecao-conjunta.png) · [Leituras, resposta da API e diário](7zip-vm-evaluation/approved-sem-etw-selecao-conjunta.json)

A regressão automatizada executa o código de seleção, revisão e reversão com Registro e auditoria simulados e um cofre DPAPI temporário. Ela faz parte da suíte local, que roda com a VM desligada. [Comando da suíte](../README.md#suíte-local-de-testes) · [Teste de regressão](../instalador/tests/Test-ApprovedReversao.ps1)

## Validação da proteção da `main` no GitHub

Em 29 de novembro de 2026, verificamos a exigência de pull request e do check `testes` na `main`. A regra estava ativa e sem exceções de bypass. [Regra da `main`](https://github.com/n3tf4c3/datfrag/rules/28352446)

- **Falha proposital no Approved.** O PR #2 inverteu a asserção final de bloqueio do Approved de 32 bits. A suíte rodou os 11 roteiros no Windows hospedado do GitHub Actions, sem a VM local. Dez passaram e só `Test-ApprovedReversao.ps1` falhou. O check obrigatório `testes` ficou em `FAILURE` e o GitHub marcou o merge como `BLOCKED`. O PR foi fechado sem merge e a branch de teste foi apagada. [PR #2](https://github.com/n3tf4c3/datfrag/pull/2) · [Log da execução](https://github.com/n3tf4c3/datfrag/actions/runs/46309886327)
- **Push direto por administrador.** A conta administradora `n3tf4c3` tentou enviar um commit vazio em um push atômico preparado para ser cancelado por inteiro. O GitHub recusou a atualização com `GH013` e registrou a exigência de pull request e do check `testes`. A `main` local e remota manteve o commit `5938bcf`. [Registro da recusa no GitHub](https://api.github.com/repos/n3tf4c3/datfrag/rulesets/rule-suites/5442842417)

## Reversão de Approved sem ETW e sem escrita no boot intermediário

O DatFrag monitorou uma nova instalação do 7-Zip 26.06 na sessão `fa87013dfb55452e86f935eed2d93ee5` da mesma VM Windows Server 2025 Evaluation. Os registros de inicialização do Sistema foram 244, 536 e 731. As três sessões ETW de `Approved` do DatFrag ficaram ausentes no boot intermediário. A tarefa de coleta foi reabilitada para o segundo reinício e o rastreador estava ativo antes da primeira reabertura do histórico.

O log de Segurança registrou **zero acessos de escrita e zero mudanças de valor** nas duas chaves `Approved` entre a inicialização do boot intermediário (registro 600) e o encerramento do serviço de log no mesmo boot (registro 773). Os horários de última alteração das chaves de 32 e 64 bits se mantiveram iguais desde o fim da captura até a primeira reabertura.

Após o segundo reinício, o histórico mostrou o valor de 32 bits como reversível. Selecionamos somente essa entrada e o diário registrou uma reversão. A leitura nativa confirmou o valor ausente (Win32 2). O valor de 64 bits permaneceu presente com 44 bytes e o mesmo SHA-256. A API retornou `AlreadyApplied` ao receber o mesmo ID novamente. [Medições e auditoria](7zip-vm-evaluation/approved-sem-etw-sem-escrita.json) · [Histórico da VM](7zip-vm-evaluation/approved-sem-etw-sem-escrita.png)

## Gravação em outro valor de Approved sem ETW no boot intermediário

O DatFrag monitorou uma nova instalação do 7-Zip 26.06 na sessão `bff487f5d1c44b4c8c243a5a9b4651ab` da mesma VM Windows Server 2025 Evaluation. Desabilitamos a tarefa `DatFrag-Approved-Recorder` antes do primeiro reinício. No boot intermediário, o `reg.exe` de PID 6384 criou apenas o valor vizinho `{F1C56729-5188-4D0C-A6E4-EECC85466827}` em `Approved` de 32 bits. As consultas às três sessões ETW de `Approved` do DatFrag retornaram 4201 antes da gravação, depois dela e após reabilitar a tarefa para o segundo boot. O log de Segurança registrou a escrita à chave (4663, registro 772) e nomeou o vizinho (4657, registro 773).

Os registros de inicialização do Sistema foram 244, 537 e 729. As sondas confirmaram a ausência do rastreador no boot intermediário e sua retomada no boot final. O histórico foi aberto pela primeira vez após o segundo reinício. A interface e a API bloquearam a reversão de 32 bits do 7-Zip com base no evento 4663, por falta de cobertura ETW para distinguir a escrita por valor naquele boot.

O diário ficou vazio. A releitura nativa confirmou os mesmos 44 bytes e o mesmo SHA-256 no valor de 32 bits do 7-Zip, e os mesmos 74 bytes e SHA-256 no valor vizinho. A entrada do 7-Zip de 64 bits continuou reversível e ficou fora da seleção. [Medições e auditoria](7zip-vm-evaluation/approved-sem-etw-no-boot.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-sem-etw-no-boot.png)

## Duas gravações de Approved no mesmo handle entre reinícios

Na mesma VM de Windows Server 2025 Evaluation, o DatFrag monitorou uma nova instalação do 7-Zip 26.06 na sessão `4a98b79aa68748b3860c91eb01634eaa`. Os registros de inicialização foram 244, 537 e 763. No boot intermediário, o gravador de teste (PID 696) abriu a chave `Approved` de 32 bits uma vez e fez duas chamadas bem-sucedidas a `RegSetValueExW` pelo handle `0x7a4`. Primeiro criou `{F1C56729-5188-4D0C-A6E4-EECC85466827}`, depois regravou os 44 bytes exatos do próprio valor do 7-Zip.

O log de Segurança registrou um acesso de escrita à chave (evento 4663, registro 794) e uma mudança de valor que nomeou o vizinho (evento 4657, registro 795). O ETW do boot intermediário registrou as duas gravações com nomes distintos, o mesmo PID, a mesma thread e o mesmo objeto de chave.

O histórico foi aberto pela primeira vez após o segundo reinício. A interface e a API bloquearam a reversão do valor de 32 bits do 7-Zip e citaram o PID 696. O diário ficou sem reversões. A leitura nativa confirmou que o valor do 7-Zip manteve os mesmos 44 bytes e SHA-256 e que o vizinho manteve os mesmos 74 bytes e SHA-256. A vista de 64 bits continuou reversível e ficou fora da seleção. [Medições e eventos](7zip-vm-evaluation/approved-mesmo-handle.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-mesmo-handle.png)

### Ordem inversa

Na sessão `20c71949b70d4af19cb75c034fde25cc` da mesma VM, os registros de inicialização foram 244, 536 e 733. No boot intermediário, o processo de teste (PID 6256) abriu a chave uma vez. Pelo handle `0xa10`, regravou primeiro os 44 bytes exatos do valor de 32 bits do 7-Zip e depois criou o valor vizinho. Ambas as chamadas a `RegSetValueExW` retornaram zero.

O ETW registrou o valor do 7-Zip primeiro e o vizinho depois, com o mesmo PID, thread e objeto de chave. O log de Segurança registrou um acesso de escrita à chave (4663, registro 789) e nomeou apenas o vizinho no evento 4657 (registro 790). Após o segundo reinício, a primeira abertura do histórico mostrou o valor de 32 bits do 7-Zip como bloqueado, com a regravação atribuída ao PID 6256. A API também retornou `Blocked`. O diário ficou sem reversões, e a releitura nativa confirmou o mesmo SHA-256 para cada um dos dois valores. A vista de 64 bits continuou reversível e ficou fora da seleção. [Medições e eventos](7zip-vm-evaluation/approved-mesmo-handle-ordem-inversa.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-mesmo-handle-ordem-inversa.png)

## Reversão de um valor de Approved após escrita no valor vizinho

Com o rastreador de inicialização do DatFrag, a nova instalação monitorada do 7-Zip 26.06 foi registrada na sessão `e2f1e5b3891c4177a2bf8dcfae85a30a` da mesma VM Windows Server 2025 Evaluation. Os eventos de inicialização do Sistema foram 244, 536 e 729. No boot intermediário, a tarefa `DatFrag-Approved-Recorder` iniciou a coleta ETW. O `reg.exe` de PID 6364 gravou `{F1C56729-5188-4D0C-A6E4-EECC85466827}` somente na vista de 32 bits. O log de Segurança registrou o acesso à chave no evento 4663, registro 779, e o nome do valor gravado no evento 4657, registro 780.

O histórico foi aberto pela primeira vez após o segundo reinício. A interface marcou o valor de 32 bits do 7-Zip como reversível. Selecionamos somente essa entrada, e o diário registrou uma reversão. A API confirmou `AlreadyApplied` ao receber novamente o mesmo item.

| Valor | Antes de desfazer | Após desfazer |
| --- | --- | --- |
| 7-Zip de 32 bits | REG_SZ de 44 bytes | Ausente, Win32 2 |
| Valor vizinho de 32 bits | REG_SZ de 74 bytes | Presente, mesmo tipo, tamanho e SHA-256 |
| 7-Zip de 64 bits | REG_SZ de 44 bytes | Presente, mesmo tipo, tamanho e SHA-256 |

A leitura independente via `RegQueryValueExW` confirmou o SHA-256 `28504DB7300FCAB8D1753E054EDFC067B002AF493BF26822D65CC05160C61B91` para o valor vizinho antes e depois da reversão. [Medições e auditoria](7zip-vm-evaluation/approved-reversao-por-valor.json) · [Histórico da VM](7zip-vm-evaluation/approved-reversao-por-valor.png)

Em um controle após salvar esse estado da VM, o `reg.exe` de PID 5376 regravou o próprio valor de 64 bits do 7-Zip com dados idênticos. Depois do reinício (registro 955), o histórico atribuiu a regravação ao PID pelo ETW e a API retornou `Blocked`. O valor continuou presente. O estado do ensaio principal foi retomado pelo snapshot.

## Controle anterior com bloqueio por vista

Na mesma VM de Windows Server 2025 Evaluation, uma nova instalação monitorada do 7-Zip 26.06 criou o valor da extensão nas duas vistas de `Approved`. Depois do primeiro reinício, o `reg.exe` de PID 6432 criou o valor separado `{F1C56729-5188-4D0C-A6E4-EECC85466827}`, com o texto `DatFrag QA - outro valor de Approved`, na vista de 32 bits. Os registros de inicialização do Sistema foram 244, 536 e 731. O histórico foi aberto pela primeira vez após o segundo reinício.

O assistente bloqueou a seleção de 32 bits do 7-Zip por causa do evento 4663, registro 772. Esse evento identifica o acesso de escrita à chave. O evento 4657, registro 773, identifica o valor de teste, com o mesmo PID e handle. Ambos ocorreram entre a inicialização do boot intermediário (registro de Segurança 600) e o encerramento do serviço de log (registro 775). A revisão atual bloqueia por vista ao detectar uma escrita auditada na chave. [Evento 4663](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/auditing/event-4663) · [Evento 4657](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/auditing/event-4657)

| Valor | Decisão do histórico | Leitura após a tentativa |
| --- | --- | --- |
| 7-Zip de 32 bits | Bloqueado na interface e na API | Presente, 44 bytes, mesmo SHA-256 da instalação |
| Valor de teste de 32 bits | Fora da seleção | Presente, 74 bytes, mesmo SHA-256 medido após criá-lo |
| 7-Zip de 64 bits | Reversível e fora da seleção | Presente, mesmo SHA-256 da instalação |

O diário da sessão `7c42fe34728f41f3bfe785f6a0b86d8d` ficou sem reversões. [Medições e auditoria](7zip-vm-evaluation/approved-outro-valor-entre-reinicios.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-outro-valor-entre-reinicios.png)

## Regravação de Approved entre dois reinícios

Na mesma VM de Windows Server 2025 Evaluation, uma nova instalação monitorada do 7-Zip 26.06 criou o valor `{23170F69-40C1-278A-1000-000100020000}` nas duas vistas. No boot intermediário, o `reg.exe` de PID 6404 regravou os mesmos 44 bytes somente na vista de 32 bits. Os registros de inicialização do Sistema foram 244, 535 e 728. O histórico foi aberto pela primeira vez após o segundo reinício.

O motivo do bloqueio de 32 bits apontou para o evento 4663, registro 772 do log de Segurança. O evento identifica o processo `reg.exe`, o acesso de escrita `0x2` e o caminho físico sob `Wow6432Node`. Ele ficou entre a inicialização do boot intermediário (registro 600) e o encerramento do serviço de log no mesmo boot (registro 774).

| Vista | Ao reabrir | Decisão do histórico | Após desfazer |
| --- | --- | --- | --- |
| 32 bits | REG_SZ de 44 bytes | Bloqueado pelo acesso de escrita auditado | Presente, com o mesmo tipo, tamanho e SHA-256 |
| 64 bits | REG_SZ de 44 bytes | Reversível, única linha selecionada | Ausente, Win32 2 |

O diário da sessão `e606003db7294e748411e30abfefd0aa` registrou uma reversão. A API retornou `Blocked` ao receber o ID de 32 bits. A releitura por `RegQueryValueExW` confirmou o SHA-256 `64C3D0CCABC6856250B6D23D71B0FD11BB272AFDA010B45DEE65EB1149C46085` em 32 bits. [Medições completas](7zip-vm-evaluation/approved-gravacao-entre-reinicios.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-gravacao-entre-reinicios.png)

## Reversão de Approved depois de três reinícios

Na mesma VM de Windows Server 2025 Evaluation, o 7-Zip 26.06 criou o valor `{23170F69-40C1-278A-1000-000100020000}` nas duas vistas. Após a captura automática, o `reg.exe` de PID 2000 regravou somente a entrada de 32 bits com os mesmos dados. Os registros de inicialização do Sistema foram 244, 538, 730 e 922, com um evento de desligamento entre cada par. O log de Segurança registrou três pares de encerramento do serviço de log e inicialização. O histórico foi aberto pela primeira vez após o terceiro reinício.

| Vista | Antes de instalar | Ao reabrir | Decisão do histórico | Após desfazer |
| --- | --- | --- | --- | --- |
| 32 bits | Ausente | REG_SZ de 44 bytes | Bloqueado, regravação pelo PID 2000 | Presente, com o mesmo tipo, tamanho e SHA-256 |
| 64 bits | Ausente | REG_SZ de 44 bytes | Reversível, única linha selecionada | Ausente, Win32 2 |

O diário da sessão `b5d1104807e84ad4b310344332f7d999` registrou uma única reversão. A API retornou `Blocked` para o ID de 32 bits. A releitura por `RegQueryValueExW` confirmou o SHA-256 `64C3D0CCABC6856250B6D23D71B0FD11BB272AFDA010B45DEE65EB1149C46085` em 32 bits. [Medições completas](7zip-vm-evaluation/approved-historico-tres-reinicios.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-historico-tres-reinicios.png)

## Reversão de Approved depois de dois reinícios

Na mesma VM de Windows Server 2025 Evaluation, uma nova instalação monitorada do 7-Zip 26.06 criou o valor `{23170F69-40C1-278A-1000-000100020000}` nas duas vistas. O `reg.exe`, PID 4448, regravou a entrada de 32 bits com os mesmos 44 bytes após o fim da captura. Os registros de inicialização do Sistema foram 244, 544 e 737, intercalados com os dois eventos de desligamento. O histórico foi aberto pela primeira vez após o segundo reinício. A revisão também conferiu as duas sequências de encerramento do serviço de log e inicialização no canal de Segurança. [Eventos de inicialização e desligamento do Windows](https://learn.microsoft.com/en-us/troubleshoot/windows-server/performance/troubleshoot-unexpected-reboots-system-event-logs)

| Vista | Antes de instalar | Ao reabrir | Decisão do histórico | Após desfazer |
| --- | --- | --- | --- | --- |
| 32 bits | Ausente | REG_SZ de 44 bytes | Bloqueado, regravação identificada pelo PID 4448 | Presente, com o mesmo tipo, tamanho e SHA-256 |
| 64 bits | Ausente | REG_SZ de 44 bytes | Reversível, única linha selecionada | Ausente, Win32 2 |

O diário da sessão `49681c63276345b6a03801b6bf0aeeae` registrou uma reversão. Um pedido direto à API pelo ID de 32 bits retornou `Blocked`. A leitura final via `RegQueryValueExW` confirmou o SHA-256 `64C3D0CCABC6856250B6D23D71B0FD11BB272AFDA010B45DEE65EB1149C46085` na vista de 32 bits. [Medições completas](7zip-vm-evaluation/approved-historico-dois-reinicios.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-historico-dois-reinicios.png)

## Reversão de Approved depois de um reinício

Na mesma VM de Windows Server 2025 Evaluation, a instalação automática do 7-Zip 26.06 criou o valor `{23170F69-40C1-278A-1000-000100020000}` nas duas vistas. Após o fim da captura, o `reg.exe` de PID 2252 regravou somente a de 32 bits com os mesmos dados. O Windows reiniciou antes da primeira reabertura do histórico. O evento de inicialização do kernel passou do registro 244 ao 536. O assistente abriu a sessão `a0377f446fe44004b07f19cf6f9f4a81` e atribuiu a gravação ao mesmo PID.

| Vista | Antes de instalar | Após instalar e ao reabrir | Decisão do histórico | Após desfazer |
| --- | --- | --- | --- | --- |
| 32 bits | Ausente | REG_SZ de 44 bytes | Bloqueado, regravação pelo PID 2252 | Presente, mesmo tipo, tamanho e SHA-256 |
| 64 bits | Ausente | REG_SZ de 44 bytes | Reversível, única linha selecionada | Ausente, Win32 2 |

O diário registrou uma reversão. A API também devolveu `Blocked` quando recebeu o ID de 32 bits isoladamente. As leituras independentes usaram `RegQueryValueExW` nas duas vistas. O SHA-256 dos 44 bytes preservados foi `64C3D0CCABC6856250B6D23D71B0FD11BB272AFDA010B45DEE65EB1149C46085`. [Medições completas](7zip-vm-evaluation/approved-historico-entre-boots.json) · [Histórico reaberto na VM](7zip-vm-evaluation/approved-historico-entre-boots.png)

Em um controle separado na mesma VM, uma regravação adicional de 64 bits feita depois do boot fez o DatFrag bloquear também essa vista. O motivo apontou para o evento 4663 de acesso à chave, registro 1001 do log de Segurança. Esse evento pode abranger mais de um valor na mesma vista. [Auditoria de acesso a objetos no Windows](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/advanced-audit-policy-configuration)

## Controle anterior com coleta apenas em memória

Na sessão automática `84568f467c3b475fae512d1c73e90169`, o 7-Zip 26.06 criou o mesmo valor de extensão nas vistas de 32 e 64 bits. As duas entradas eram reversíveis ao finalizar a instalação. Depois que o capturador saiu, o `reg.exe` (PID 5320) regravou a entrada de 32 bits com o mesmo tipo e os mesmos dados. Reiniciamos o Windows Server 2025 Evaluation antes de reabrir o histórico. O registro do evento de inicialização do kernel passou de 244 para 536. A coleta ETW de Approved estava ativa antes do reinício e ausente após o boot.

Ao reabrir a mesma sessão, o assistente mostrou ambas as linhas como **Bloqueado**. Selecionar apenas a de 64 bits e clicar em **Desfazer selecionados** resultou em um aviso para selecionar um item reversível. O pedido direto à API para o mesmo ID também retornou `Blocked`, e o diário ficou vazio. A leitura nativa confirmou, nas duas vistas, `REG_SZ` de 44 bytes com o mesmo SHA-256 medido após instalar. A mensagem do histórico foi o erro de instância WMI indisponível nas duas linhas. O histórico não atribuiu a regravação ao PID após o boot. [Medições da VM e decisões do histórico](7zip-vm-evaluation/approved-apos-reiniciar-windows.json)

## Rastreamento de Approved integrado ao histórico

Em duas instalações automáticas do 7-Zip 26.06 x64 em Windows Server 2025 Evaluation, encerramos o processo de captura e executamos o mesmo comando de registro da extensão em 32 bits com um processo externo. Outro processo abriu a sessão salva no assistente. Na repetição final, sessão `207a48e3546c418a8d3de60262a40a35`, o PID 7408 regravou o valor. O histórico identificou esse PID e a hora da gravação. A seleção continha apenas o valor de 64 bits e o diário registrou uma reversão.

| Vista de Approved | Antes de instalar | Após instalar | Ao reabrir o histórico | Releitura após desfazer |
| --- | --- | --- | --- | --- |
| 32 bits | Ausente | REG_SZ de 44 bytes | Bloqueada pela regravação idêntica | Presente, mesmos 44 bytes e mesmo SHA-256 |
| 64 bits | Ausente | REG_SZ de 44 bytes | Reversível | Valor ausente, código Win32 2 |

Na sessão com escopo explícito `1527ab63316b42eda62d2f827f8b2f75`, abrimos a tela com o valor de 64 bits reversível. O PID 1432 o regravou antes do clique. O assistente bloqueou a exclusão e os dois valores continuaram presentes. Submetemos também a prévia antiga diretamente à rotina transacional. Ela abortou a exclusão provisória e o SHA-256 do valor continuou igual ao da instalação. Ao encerrar e reiniciar a coleta ETW, a revisão recusou o marcador da coleta anterior. [Medições, decisões do assistente e verificações nativas do Registro](7zip-vm-evaluation/approved-historico-integrado.json)

## Regravação idêntica em Approved antes da integração ao histórico

Em uma VM descartável com Windows Server 2025 Evaluation x64, o 7-Zip 26.06 criou o valor `{23170F69-40C1-278A-1000-000100020000}` nas duas vistas de `HKLM\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved`. As duas entradas estavam ausentes antes de instalar. Depois que o processo de captura do DatFrag saiu, um `reg.exe` fora da árvore do instalador regravou somente a vista de 32 bits com `/reg:32`. O tipo permaneceu `REG_SZ`. Os 44 bytes, incluindo o terminador, e o horário de última gravação de cada chave eram idênticos antes e depois da intervenção.

Na sessão automática `edf78d883ca5408da06ed4ba10aacec2`, o registro de eventos do kernel (ETW) cobriu o intervalo entre os marcadores do teste, com zero eventos e buffers perdidos. Registrou uma única gravação desse CLSID, pelo PID 5736. O evento ETW trazia o nome do valor e deixou vazio o campo da chave. A segunda captura do Process Monitor identificou `Wow6432Node`, `RegSetValue` e `SUCCESS` para o mesmo PID. O leitor do DatFrag, aplicado a esse segundo arquivo, atribuiu a operação a `reg.exe` em `HKLM32`. A notificação de alteração da chave ficou sem sinal nas duas vistas. A mesma chamada sinalizou uma gravação de controle em uma chave separada da VM.

Outro processo abriu a sessão original no assistente, selecionou somente o valor de 64 bits e acionou **Desfazer selecionados**. O assistente marcou ambas as entradas como bloqueadas. A chamada direta da API para o mesmo item de 64 bits também retornou `Blocked`. A releitura confirmou a presença dos dois valores. [Medições do modo automático, decisões do histórico e eventos independentes](7zip-vm-evaluation/approved-apos-captura.json)

Repetimos a instalação com as duas vistas físicas de `Approved` declaradas em `-RegistryRoots`. Na sessão `76bb04a37d70497d895b48a71ff1ad02`, o `reg.exe` (PID 6784) regravou os mesmos 44 bytes em 32 bits depois da captura. Ao reabrir o histórico, o assistente marcou **as duas vistas** como **Reversível**. Selecionamos somente a de 64 bits com base no rastreamento independente. O diário registrou uma reversão e a releitura confirmou que o valor de 64 bits voltou a ausente. O de 32 bits continuou presente com os mesmos 44 bytes. A escolha correta dependeu da informação sobre o processo que escreveu depois do encerramento da sessão. [Medições do modo com escopo explícito e diário da reversão](7zip-vm-evaluation/approved-apos-captura-escopo.json)

Nas duas rodadas válidas, o ETW registrou os marcadores de início e de fim. A exportação filtrada do Process Monitor mostrou a gravação externa e o marcador de controle anterior à revisão. Rodadas preliminares com marcadores de controle ausentes ou com exportação acima do limite de leitura do produto ficaram fora da comparação.

## Atalhos do menu Iniciar e integração com o Explorador

Em 29 de novembro de 2026, o teste partiu de uma instalação limpa do Windows Server 2025 Evaluation x64 em cada rodada. O DatFrag iniciou o instalador gráfico do 7-Zip 26.06 x64. Outro processo abriu a sessão salva no assistente e acionou **Desfazer selecionados**. A seleção cobriu os atalhos e os itens elegíveis de integração. As medições consultaram os arquivos e as duas vistas do Registro antes da instalação, logo após instalar, imediatamente antes de desfazer e após a reversão.

Na versão anterior, o instalador criou os atalhos de gerenciador e ajuda no menu comum e escreveu, respectivamente, 1.524 e 1.529 bytes. Para cada um, o processo System (PID 4) gravou uma página de 4.096 bytes e ajustou o fim de arquivo ao tamanho original antes de o DatFrag registrar a impressão digital. O pacote distribui os destinos desses atalhos. Os arquivos `.lnk` são gerados pelo Windows durante a instalação. Na rodada de referência, tentar recriá-los em memória produziu bytes idênticos para o gerenciador e cinco bytes diferentes para a ajuda. Essa comparação experimental não compõe a autorização do histórico. [Código do instalador](https://github.com/ip7z/7zip/blob/26.06/C/Util/7zipInstall/7zipInstall.c)

O rastreamento distinguiu os dois valores novos por CLSID em `HKLM\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved`, anteriormente fora da cobertura. Um protótipo conferiu o nome, a vista física, o tipo, os bytes e a última gravação da chave dentro da transação de exclusão. Na instalação sem interferência, as duas vistas passaram de ausente para `7-Zip Shell Extension` e voltaram a ausente. Na instalação com interferência, o protótipo preservou a edição concorrente de 64 bits, mas apagou o registro de 32 bits que outro processo havia acabado de renovar com os mesmos dados. O DatFrag passou a mostrar essa diferença no histórico para inspeção e a bloquear sua exclusão automática.

As gravações dos menus de contexto, de arrastar e soltar e do servidor COM apareceram via `HKCR`. Essa visão mescla configurações da máquina e do usuário. Para os valores sem nome, o rótulo `(Default)` do rastreamento também pode corresponder a um nome literal. O histórico preservou esses itens. [Visão mesclada de HKCR](https://learn.microsoft.com/en-us/windows/win32/sysinfo/merged-view-of-hkey-classes-root) · [Vistas de 32 e 64 bits](https://learn.microsoft.com/en-us/windows/win32/winprog64/shared-registry-keys)

Na rodada final, o assistente reabriu a sessão íntegra `469f6a9ce70240679a6d2a6cffff250b`. O instalador saiu com código zero. O valor nomeado `Path` de `App Paths\7zFM.exe` foi revertido. A chave continuou presente porque ainda continha o valor sem nome.

| Objeto na VM | Após instalação | Intervenção independente | Após desfazer pelo histórico |
| --- | --- | --- | --- |
| Atalho do gerenciador | 1.524 bytes | PowerShell regravou os mesmos bytes durante a captura | Presente, mesmo SHA-256. O histórico identificou o PowerShell externo. |
| Atalho de ajuda | SHA-256 iniciado por `496AD37A` | Edição da descrição depois da captura, novo SHA-256 iniciado por `454E19CA` | Presente com o SHA-256 integral da versão editada. |
| Extensão aprovada, 64 bits | `7-Zip Shell Extension` | Substituída por `Extensao ajustada por terceiro` | Edição preservada. |
| Extensão aprovada, 32 bits | `7-Zip Shell Extension` | Outro processo regravou o mesmo tipo e dados após a captura | Presente. O histórico exibiu a diferença para inspeção. |
| Menu de contexto de diretórios e servidor COM de 64 bits | CLSID do 7-Zip e `Apartment` | Gravações de `Registro alterado por terceiro` e `Edicao posterior` | Ambos os dados preservados, assim como os demais valores medidos em `Classes`. |
| Arquivo e valor vizinhos | Ausentes | Criados `vizinho.txt` e o valor `vizinho` | SHA-256 do texto `arquivo independente` e valor `valor independente` conferidos. |

Os dois atalhos e os valores da extensão estavam ausentes antes de instalar. O ensaio comparou diretamente cada SHA-256 e cada par tipo/dados após a reversão. [Quatro rodadas com leituras, decisões do histórico e eventos de escrita](7zip-vm-evaluation/explorador-atalhos.json)

### Prova controlada de autoria e regravação

Em 29 de novembro de 2026, o leitor de evidências recebeu eventos controlados para quatro atalhos reais, gerados em uma pasta temporária. O teste salvou o catálogo em CLIXML, reabriu os itens e chamou `Undo-EstratoChange`. O diário registrou uma única reversão e a releitura confirmou que o arquivo vizinho criado por outro processo permaneceu intacto.

| Atalho da prova | Resultado após desfazer |
| --- | --- |
| Criado pelo processo de instalação, sem outra escrita | Removido (`Applied`). |
| Editado por outro processo após a captura | Preservado com a edição (`Blocked`). |
| Regravado por outro processo com os mesmos bytes e o `LastWrite` original | Preservado. O `ChangeTime` do NTFS mudou (`Blocked`). |
| Paginação antes da primeira conferência independente dos bytes | Preservado mesmo intacto (`Blocked`). |

Na rodada `intacto` da instalação real do 7-Zip, os dois atalhos conservaram o tamanho e o SHA-256 depois do lote. O valor nomeado `Path` de `App Paths\7zFM.exe` saiu nas quatro rodadas, e a chave com o valor sem nome permaneceu. O parser também bloqueou, na prova controlada, os candidatos físicos de `HKCR` para o valor sem nome e para o nome literal `(Default)`. [Medições da instalação real](7zip-vm-evaluation/explorador-atalhos.json)

Em uma chave temporária exclusiva, outro processo regravou um valor com o mesmo tipo e os mesmos dados. Tanto a impressão digital usada pelo DatFrag quanto o horário da última escrita da chave ficaram iguais. Uma escrita posterior só no vizinho mudou o horário da chave e manteve a impressão digital do valor alvo. A reversão da prova foi executada apenas nos arquivos temporários. Para ampliar a cobertura, a captura precisa de uma referência independente que vincule os bytes do atalho à escrita do instalador. No Registro, precisa comprovar a chave física, o nome exato do valor e as gravações posteriores à captura.

### Captura dos atalhos antes da paginação

Em 30 de novembro de 2026, o DatFrag instalou o 7-Zip 26.06 x64 em modo silencioso numa VM nova de Windows Server 2025 Standard Evaluation, no VMware Workstation 26.0.0. A sessão `fd23e6d887c5487b833603b2d5f26c6c` ficou íntegra, com cobertura VSS e saída zero do instalador. Os atalhos do menu Iniciar comum estavam ausentes antes da instalação.

O Process Monitor registrou, para cada atalho, a escrita integral pelo instalador, a sonda do DatFrag e, depois dela, a paginação e o ajuste de fim de arquivo pelo PID 4. A identidade e o SHA-256 lidos antes da paginação coincidiram com o estado final. Outro processo reabriu a sessão salva e selecionou apenas os dois atalhos.

| Atalho | Depois de instalar | Resultado pelo histórico | Depois de desfazer |
| --- | --- | --- | --- |
| `7-Zip File Manager.lnk` | 1.581 bytes, SHA-256 iniciado por `775DA9EA` | `Applied` | Ausente |
| `7-Zip Help.lnk` | 1.586 bytes, SHA-256 iniciado por `7CE34B14` | `Applied` | Ausente |

O diário da sessão reaberta registrou as duas reversões.

Em outra VM limpa, a sessão íntegra `1dc85fb13b644f139a87cb7b93e6473f` registrou uma janela diferente. O DatFrag coletou as duas amostras. O rastreamento deixou ambos fora da seleção por faltar a comprovação de que os bytes foram lidos antes da paginação. Após a captura, outro PowerShell regravou o gerenciador com os mesmos bytes e restaurou `LastWrite`, editou a descrição da ajuda e criou um arquivo vizinho.

| Arquivo | Após a instalação | Após a intervenção | Após reabrir o histórico |
| --- | --- | --- | --- |
| `7-Zip File Manager.lnk` | 1.591 bytes, SHA-256 iniciado por `C9C026FE` | Mesmo SHA-256 e `LastWrite`, novo `ChangeTime` | Presente, mesmas medições da intervenção |
| `7-Zip Help.lnk` | 1.596 bytes, SHA-256 iniciado por `9C14C367` | 1.680 bytes, SHA-256 iniciado por `65C02814` | Presente, mesmas medições da intervenção |
| `datfrag-qa-vizinho.txt` | Ausente | Criado, SHA-256 iniciado por `9327CD74` | Presente com o mesmo SHA-256 |

A segunda sessão reaberta tinha zero atalhos selecionáveis e zero reversões. Ela verificou a preservação quando falta a amostra antecipada. O bloqueio de um atalho elegível regravado está coberto pela prova controlada acima.

## Reversão conjunta de arquivos e Registro no Windows Server 2025 Evaluation

No assistente do DatFrag, o teste escolheu o EXE oficial do 7-Zip 26.06 x64 e acionou **Monitorar e instalar**. A pasta de destino era nova. O instalador gráfico saiu com código 0. A sessão íntegra `0d94cddbae884284b0cc56eabc879517` registrou 264 itens observados e 124 diferenças confirmadas. Depois de fechar o assistente inicial, outro processo reabriu o histórico. Uma única confirmação de **Desfazer selecionados** aplicou o lote de 104 arquivos, 16 valores e quatro chaves. O diário registrou **119 reversões e cinco bloqueios**.

| Objeto | Antes de instalar | Depois de instalar | Depois de desfazer |
| --- | --- | --- | --- |
| Arquivos distribuídos pelo 7-Zip | Pasta ausente | 107 arquivos, cada SHA-256 igual ao da respectiva entrada do pacote | 103 ausentes, incluindo `7z.exe`, `7zFM.exe` e `Lang\cs.txt`. Quatro permaneceram com os bytes esperados das intervenções. |
| Valores elegíveis do Registro | 16 ausentes | 16 presentes, incluindo `DisplayVersion = 26.06` | 15 ausentes. `HKLM64\Software\7-Zip\Path64` conservou a edição posterior `C:\Edicao-de-terceiro\`. |
| Chaves elegíveis do Registro | Quatro ausentes | Quatro presentes | `HKCU64\Software\7-Zip` foi removida. As chaves de configuração da máquina, desinstalação e `App Paths\7zFM.exe` ainda continham valores e foram preservadas. |
| `Publisher` na chave de desinstalação | Ausente | `Igor Pavlov`, antes da intervenção concorrente | `Editor definido por terceiro`. A captura identificou o escritor e o valor ficou fora da seleção. |
| Vizinhos criados por terceiro | Ausentes | Ainda ausentes na medição feita antes das intervenções | `vizinho.txt` conservou os bytes de `arquivo de terceiro`. O valor `DatFrag-QA-Vizinho` da chave de desinstalação conservou `Valor independente`. |

Durante a instalação, um PowerShell fora da árvore acrescentou texto a `Lang\af.txt`, regravou `Lang\an.txt` com bytes idênticos e alterou um byte de `Lang\ar.txt` por mapeamento de memória. Os três ficaram fora da seleção. Depois da captura, outro processo editou `History.txt` e `Path64`. O histórico bloqueou os dois itens no momento de desfazer. A verificação comparou os bytes de cada arquivo com o pacote e com as edições conhecidas, e releu os tipos e dados do Registro nas vistas de 32 e 64 bits.

Fora do lote, as medições ainda encontraram os dois atalhos de menu Iniciar, entradas de integração com o Explorador e o valor padrão de `App Paths\7zFM.exe`. Nas duas primeiras tentativas, o DatFrag bloqueou capturas incompletas antes de qualquer reversão. Na rodada válida, o teste inicializou o Process Monitor previamente. A automação retomou a sessão íntegra pelo catálogo e confirmou que o diário estava vazio antes de aplicar o lote.

[Seleção no assistente](7zip-vm-evaluation/conjunto-selecao.png) · [Arquivos após desfazer](7zip-vm-evaluation/conjunto-resultado.png) · [Valores no histórico reaberto](7zip-vm-evaluation/conjunto-registro.png) · [Quatro medições e resultado de cada item](7zip-vm-evaluation/fluxo-conjunto.json)

## Instalação guiada e histórico reaberto no Windows Server 2025 Evaluation

Em 28 de novembro de 2026, o DatFrag abriu o instalador gráfico oficial do 7-Zip 26.06 x64 em uma VM VMware descartável, sem rede. A pasta de destino exclusiva do teste e a entrada de desinstalação estavam ausentes antes da instalação. O instalador saiu com código 0 e criou 107 arquivos. A captura registrou somente o processo do instalador, 252 itens observados e 19 diferenças confirmadas no Registro (17 valores e duas chaves). A sessão foi `0e3498d6d7b84c8fb8962ce58ee1a2e0`.

Uma nova instância do assistente reabriu o histórico. Em **Desfazer selecionados**, o teste confirmou os 17 valores e deixou as duas chaves fora da seleção. A releitura do Registro confirmou 16 valores removidos e uma edição posterior preservada. O arquivo e o valor de Registro vizinhos criados pelo teste também permaneceram.

| Objeto | Antes da instalação | Após instalar | Após desfazer |
| --- | --- | --- | --- |
| Arquivos da pasta do 7-Zip | Pasta ausente | 107 arquivos | Todos presentes com o mesmo SHA-256 individual. O trace registrou também gravações de `System (PID 4)` nos 107 arquivos. |
| `Uninstall\7-Zip → DisplayVersion` em HKLM | Ausente | REG_SZ `26.06` | Ausente |
| `Software\7-Zip → Path` em HKLM | Ausente | Pasta da instalação | Ausente |
| `Software\7-Zip → Path64` em HKLM | Ausente | Pasta da instalação | A edição feita entre a instalação e o desfazer foi preservada. |

No primeiro login da VM, o trace excedeu o limite de leitura. Em outra tentativa, o Windows registrou no BAM uma atualização referente ao executável após o evento de saída. O leitor passou a manter esse registro de execução como observação protegida. O teste de evidência cobre também gravações tardias em outro volume, para outra identidade, em outro caminho ou com outra operação.

[Seleção no assistente](7zip-vm-evaluation/selecao.png) · [Resultado no histórico reaberto](7zip-vm-evaluation/resultado.png) · [Comparação por arquivo e valor do Registro](7zip-vm-evaluation/resultado.json)

### Reteste com a operação de System registrada no histórico

Em uma nova VM Windows Server 2025 Evaluation, o instalador gráfico do 7-Zip 26.06 criou 107 arquivos e saiu com código 0. A captura registrou apenas o processo do instalador. O DatFrag reabriu a sessão `f01c57878fae4206b3c844952557568d` em outra instância. A seleção incluiu um arquivo e 17 valores do Registro. A releitura confirmou 17 reversões e um conflito.

| Objeto | Antes | Após a instalação | Após desfazer |
| --- | --- | --- | --- |
| `7zFM.exe` | Ausente | 1.001.472 bytes | Ausente. O histórico marcou a criação como revertida. |
| Outros 106 arquivos, incluindo `7z.exe` e `7z.dll` | Ausentes | Presentes | Os 106 mantiveram seus hashes SHA-256 individuais. |
| 16 valores do Registro, incluindo `DisplayVersion` | Ausentes | `DisplayVersion` continha `26.06` | Os 16 ficaram ausentes. |
| `HKLM\Software\7-Zip\Path64` | Ausente | Pasta da instalação | O DatFrag preservou a edição posterior do teste. |

Nos 106 arquivos protegidos, o Process Monitor registrou uma atualização de tamanho (`SetEndOfFileInformationFile`) e uma ou duas gravações de paginação (`WriteFile` com `Paging I/O`) do PID 4 **antes** de o DatFrag concluir o inventário final. A captura mostra quando o Windows gravou os dados, mas não identifica qual processo alterou originalmente cada página. Nenhuma dessas operações foi registrada em `7zFM.exe`. Um arquivo e um valor do Registro criados fora da instalação conservaram seus dados após a reversão.

[Antes de desfazer](7zip-vm-evaluation/antes-de-desfazer-io.png) · [Histórico após desfazer](7zip-vm-evaluation/depois-de-desfazer-io.png) · [Comparação por arquivo e valor, com as operações do PID 4](7zip-vm-evaluation/diagnostico-io.json)

### Autoria dos 106 arquivos com paginação

Duas novas instalações do mesmo EXE em Windows Server 2025 Evaluation começaram em pastas vazias. Em cada rodada, uma nova instância do DatFrag reabriu o histórico e desfez os arquivos selecionados. A conferência independente encontrou **102 arquivos removidos entre os 107 instalados**. Desses, **101 pertenciam ao grupo dos 106 bloqueados na sessão original**. O outro era `7zFM.exe`, que já admitia reversão. O Registro ficou fora da seleção nestas duas rodadas.

Na primeira rodada, a paginação dos 101 arquivos ocorreu depois do inventário. Na segunda, o teste pediu ao Windows que descarregasse o cache do volume com o instalador ainda aberto. Para os mesmos 101 arquivos, a captura registrou a paginação antes do inventário, reproduzindo a ordem da sessão original. A lista de arquivos removidos foi igual nas duas rodadas.

| Arquivos | Depois de instalar | Depois de desfazer pelo histórico |
| --- | --- | --- |
| 101 dos 106, incluindo `7z.exe` e `7z.dll` | A árvore do instalador criou os arquivos e gravou todos os bytes. Tamanho e SHA-256 coincidiam com os do pacote. | Ausentes. |
| `Lang\af.txt`, `Lang\an.txt` e `Lang\ar.txt` | Um PowerShell fora da árvore acrescentou texto, regravou os mesmos bytes e alterou um byte por mapeamento de memória, respectivamente. | Os três ficaram fora da seleção. A releitura confirmou os bytes esperados em cada um. |
| `History.txt` | Coincidia com o pacote no fim da captura. O teste acrescentou texto depois. | O histórico registrou o conflito e preservou a edição. |
| `Lang\cs.txt` | Coincidia com o pacote. O DatFrag registrou atributos de arquivo fora da cobertura da reversão. | Preservado com o SHA-256 original. |
| `vizinho.txt` | Criado pelo processo externo fora das 107 entradas do pacote. | Preservado com o texto `arquivo de terceiro`. |

O DatFrag aplica esta regra a novas capturas completas do EXE identificado pelo SHA-256. Para cada arquivo novo, cruza a criação e as faixas de escrita da árvore com o caminho de instalação e o conteúdo extraído do pacote. A paginação compatível do PID 4 pode coexistir com essa prova. Acesso de escrita por outro processo, atribuição ambígua ou divergência na releitura mantêm o arquivo protegido. O histórico original conserva as decisões da captura original.

[Comparação dos 107 arquivos e resumo das duas rodadas](7zip-vm-evaluation/autoria-pacote.json) · [Histórico reaberto na primeira rodada](7zip-vm-evaluation/historico-autoria.png)

### Atributos de `Lang\cs.txt` no histórico reaberto

O pacote oficial do 7-Zip 26.06 x64 lista os atributos `AI` para a tradução tcheca. Em duas instalações em pastas novas na VM Windows Server 2025 Evaluation, o arquivo tinha 9.720 bytes e a máscara NTFS `0x2020`. O bit `Archive` (`0x0020`) já estava coberto. O bit `NotContentIndexed` (`0x2000`) foi o motivo da recusa anterior. Ele indica que o serviço de indexação deve ignorar o conteúdo do arquivo. [Atributos de arquivo no Windows](https://learn.microsoft.com/en-us/windows/win32/fileio/file-attribute-constants)

O DatFrag passou a aceitar o bit de indexação em arquivos regulares e a mantê-lo na comparação do estado. Em cada rodada, uma nova instância reabriu a sessão e confirmou **Desfazer selecionados** para 104 arquivos. A verificação releu o histórico e o disco depois da reversão.

| Rodada | Após instalar | Antes de desfazer | Após desfazer |
| --- | --- | --- | --- |
| Arquivo intacto | `0x2020` | `0x2020`, conteúdo igual ao pacote | `cs.txt` ausente. O histórico confirmou 103 remoções entre os 107 arquivos instalados. |
| Outro processo mudou apenas a indexação de `cs.txt` | `0x2020` | `0x0020`, mesmo SHA-256 | O histórico bloqueou a remoção. O arquivo conservou `0x0020` e o mesmo conteúdo. Houve 102 remoções. |

Nas duas rodadas, a releitura confirmou o texto acrescentado a `Lang\af.txt`, a regravação idêntica de `Lang\an.txt`, o byte alterado por mapeamento de memória em `Lang\ar.txt` e a edição de `History.txt` após a captura. O arquivo externo `vizinho.txt` conservou o texto original. A seleção incluiu apenas arquivos.

[Medições, resultados por sessão e arquivos preservados](7zip-vm-evaluation/atributos-cs.json)

## Instalação guiada no desktop do Sandbox

### Reteste com o cofre local do Windows

O assistente do DatFrag salvou o marcador inicial com DPAPI e tentou abrir o EXE escolhido no seletor. O Windows registrou o evento 3077 para `7z2606-x64.exe` e a abertura devolveu o erro Win32 4551. Na repetição das 19h24 de Cuiabá, o teste encerrou o assistente e reabriu a sessão `beadb247498240afa3570c4d0634bb78` em **Revisar e desfazer**. O cabeçalho mostrou o nome do EXE, o motivo da recusa, o código 4551 e zero diferenças. **Limpar pelo histórico** e **Desfazer selecionados** estavam desabilitados. A releitura confirmou que `7z.exe` e a entrada de desinstalação continuavam ausentes.

### Reabertura e reversão pelo histórico local

Em outro Sandbox, o motor de captura do DatFrag iniciou um programa de teste que gravou em disco e no Registro e aguardou os filhos antes de sair com código 23. Uma nova instância do assistente reabriu a sessão e mostrou 11 alterações na tela **Antes e depois**. O teste cancelou uma tentativa, conferiu os dados e em seguida confirmou **Limpar pelo histórico**. Uma rodada anterior também verificou **Desfazer selecionados**.

| Resultado no histórico | Estado conferido no convidado |
| --- | --- |
| 9 itens revertidos | Foram removidos dois arquivos vazios criados pelo pai e pelo filho e `filho-config.txt`, com 32 bytes. Para cada um dos processos, o valor de Registro criado foi removido, o DWORD modificado recuperou os dados anteriores e o valor binário apagado foi restaurado. |
| 1 conflito e 1 item já ausente | A edição posterior do valor foi preservada. O valor criado e já apagado antes da limpeza apareceu como **Já ausente**. Os objetos vizinhos mantiveram seu conteúdo. |
| Arquivos sem pré-imagem ou com escritor concorrente | O teste confirmou que a reversão não foi autorizada. O volume estava sem par de cópias VSS. |
| Integridade do histórico | Mudar um byte do catálogo cifrado fez a reabertura falhar. Repor os bytes originais permitiu abrir novamente a sessão. |

No reteste com o novo cabeçalho de revisão, a sessão `fe8c0d47d89d4ea9b5aa144c64f6bcb1` mostrou a saída 23 e dez diferenças confirmadas. Após reabrir a sessão e confirmar a limpeza, o teste conferiu a remoção dos arquivos `pai-marca` e `filho-marca` e o estado dos seis valores do Registro. O DatFrag preservou uma edição posterior, reconheceu um item já ausente e manteve intactos os dados vizinhos.

Na sessão `e20c234c72b64704bfa9acd4b427fa32`, o histórico reaberto manteve a operação de `System (PID 4)`, sua contagem e a ordem em relação ao encerramento do inventário. Em `pai-novo`, o monitor registrou um `WriteFile` sem indicação de `Paging I/O` antes desse marco e o arquivo ficou protegido. Em `pai-config.txt`, o Windows atualizou o tamanho antes do marco e o arquivo também ficou protegido. Em `filho-config.txt`, o Windows atualizou o tamanho depois do marco. O DatFrag conferiu a identidade, o tamanho e o conteúdo antes e depois dessa operação e desfez a criação. A releitura confirmou três arquivos e seis alterações de Registro revertidos, uma edição posterior preservada e um item já ausente.

O teste também detectou um bloqueio indevido no Registro. Durante a captura, o Windows carregou hives privados de aplicativos sob `\REGISTRY\A`. O DatFrag passou a distinguir essas cargas das operações em HKCU e HKLM. As verificações de conflito continuam ativas para montagens em destinos desconhecidos e para intervenções no próprio ramo. [Hives de aplicativos na documentação da Microsoft](https://learn.microsoft.com/pt-br/windows-hardware/drivers/kernel/filtering-registry-operations-on-application-hives)

### Diagnóstico da versão anterior do cofre

Em 28 de novembro, o teste abriu o DatFrag no desktop do convidado, selecionou `7z2606-x64.exe` pelo diálogo **Abrir**, aceitou a licença do Process Monitor e clicou em **Monitorar e instalar**. O Windows registrou o evento Code Integrity 3077 para `VssEstrato.exe` e `age-keygen.exe`, sob a política `VerifiedAndReputableDesktop`. O segundo bloqueio impediu a criação da chave do cofre. O assistente mostrou o componente, o código Win32 4551 e que o instalador ainda não havia sido aberto. A mesma proteção permaneceu ativa na repetição com rede. A tentativa terminou antes da instalação e da criação de uma sessão reversível. [Eventos de Controle de Aplicativos da Microsoft](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/app-control-for-business/operations/event-id-explanations)

Em um convidado separado, a tentativa de abrir o EXE oficial diretamente também gerou um evento 3077, desta vez para `7z2606-x64.exe`. A releitura ao fim confirmou a ausência de `7z.exe` e da entrada de desinstalação. [Resultados das execuções](instalacao-guiada-resultados.json)

Em uma VM limpa, a aba **Revisar e desfazer** abriu com o histórico vazio. O clique em **Desinstalar pelo Windows…** abriu a janela **Programas e Recursos** do `explorer.exe`. **Limpar pelo histórico** e **Desfazer selecionados** estavam desabilitados.

O roteiro `qa/InstalacaoGuiada.Sandbox.ps1` usa os parâmetros `-Instalador7Zip`, `-Procmon64` e `-AceitarLicencaProcmonNoSandbox`. Para o controle independente, use `-Instalador7Zip` e `-ApenasFornecedor`. A opção `-RedeParaReputacao` mantém a rede padrão do convidado. As medições de **Raio-X inicial** e **Sessão do produto** pertencem aos ensaios anteriores com o parâmetro `/S`.

### Limpeza após uma falha simulada

Em outro Sandbox, um processo de teste e seu filho criaram, alteraram e apagaram arquivos e valores do Registro. O pai saiu com código 23. Para testar o motor de limpeza independentemente do cofre, o roteiro construiu um catálogo em memória com os 17 objetos conhecidos do ensaio. Atribuir autoria e reabrir uma sessão cifrada são etapas fora da cobertura deste teste.

| Resultado no convidado | Conferência após a limpeza |
| --- | --- |
| 12 alterações revertidas | Releitura confirmou a remoção das criações e a recuperação dos bytes dos arquivos e dos tipos e dados do Registro. |
| 3 itens já ausentes | Um arquivo, um valor e uma chave removidos antes da limpeza receberam **Já ausente**. |
| 2 conflitos bloqueados | As edições posteriores de um arquivo e de um valor foram preservadas. Os vizinhos também mantiveram seu conteúdo. |

O teste recriou um arquivo após a limpeza e repetiu a operação. O novo arquivo permaneceu intacto. Para reproduzir, execute `qa/Automatico.Sandbox.ps1` com `-FalhaGuiada`, `-Procmon64` e `-AceitarLicencaProcmonNoSandbox`. O roteiro testa primeiro o motor e depois tenta a captura com o cofre.

## Distribuições verificadas

| Binário | Verificação no host, antes de enviar ao convidado |
| --- | --- |
| 7z2606-x64.exe | SHA-256 `9b697f65ecc2d9b0152f5ee96d72dde522a7827690349d9307935dacf40f42ec`, igual ao digest publicado no ativo da release oficial. O EXE distribuído não possui assinatura Authenticode. |
| Procmon64.exe 4.13 | SHA-256 `aa0b10e936feea464348695f8a85a2dcafd2cb3dabd1d47d8a57e7594783b27b`, assinatura Authenticode válida de Microsoft Corporation, dentro do ProcessMonitor.zip oficial de SHA-256 `97330813853e0e514a11ee16a47d4c6fe90148fae834649839afb30487cc8b0b`. |

As entradas foram montadas em leitura. A única pasta gravável compartilhada com o host foi uma saída temporária exclusiva da tarefa. Rede e área de transferência do convidado ficaram desativadas. O host não executou o instalador nem o driver do Procmon. [Release oficial do 7-Zip](https://github.com/ip7z/7zip/releases/tag/26.06) · [Process Monitor da Microsoft](https://learn.microsoft.com/en-us/sysinternals/downloads/procmon)

## Raio-X inicial

No convidado limpo, a instalação com `/S` no diretório padrão saiu com código 0. A pasta `C:\Program Files\7-Zip` e a chave `HKLM\SOFTWARE\7-Zip` estavam ausentes antes do teste. Depois havia **107 arquivos, 5.899.436 bytes** e dois valores REG_SZ, `Path` e `Path64`, com o diretório instalado. O XML completo tinha **12.391 eventos** e 4.778.327 bytes. A exportação reservada a esta execução teve SHA-256 `63186e53c1eb4e0024c47b9d93d4bbe29c1781c02ed2d31fbd6c376e7cfb0cf1`.

O instalador tinha PID 1352, com 36 eventos `Load Image`. Em 14 amostras do processo, o máximo observado de conjunto de trabalho foi 16,18 MiB e o de bytes privados foi 6,44 MiB. Contadores de encerramento que o Windows informa no trace podem registrar um pico entre duas amostras. [Abrir o raio-X no Estrato](http://127.0.0.1:48765/qa-7zip.html)

## Sessão do produto

A sessão `c7c77b00887a40aca1db2ada1a0be067` instalou o mesmo EXE com `/S /D=<diretório exclusivo do teste no convidado>\7-Zip`. Antes, o teste preparou um readme, um arquivo vizinho e valores conhecidos no Registro. O produto criou a pré-imagem cifrada antes do instalador, confirmou as sondas no início e no fim da captura, reabriu o cofre e calculou **109 diferenças** no escopo, **107 elegíveis para revisão** e **222 itens observados**. O processo raiz teve PID 3036. O inventário de módulos registrou 35 imagens nesta execução.

| Objeto | Efeito conferido no sistema convidado |
| --- | --- |
| 103 arquivos criados pelo instalador | Removidos. `7z.exe` foi selecionado individualmente e sua ausência foi conferida antes de passar ao lote. |
| `HKLM64\Software\7-Zip`, valor `Path` | Restaurado como REG_SZ com os dados exatos anteriores. |
| `History.txt` e valor `Path64` | Um processo do teste mudou ambos após a captura. As novas versões permaneceram intactas. |
| `readme.txt` e `descript.ion` | Bloqueados por outro escritor observado no mesmo objeto. |
| Diretório `Lang` | Bloqueado por continuar ocupado. `Lang\cs.txt` tinha atributos fora da cobertura do inventário e permaneceu no sistema. |
| `vizinho.txt`, `alheio-depois.txt` e valor `OutroProduto` | Mantiveram conteúdo e dados. O segundo arquivo foi criado pelo teste depois da captura. |

**Total único desta sessão: 104 aplicações e cinco bloqueios.** Depois da reversão individual, o lote retornou 103 `Applied`, cinco `Blocked` e um `AlreadyApplied`. Repetir a seleção de `7z.exe` confirmou a idempotência. As alterações fora da pasta e da chave escolhidas permaneceram fora do escopo do desfazer.

## Pai, filho e escritor concorrente

Em outro ensaio, um instalador sintético iniciou um processo filho. Cada um criou, sobrescreveu e apagou um arquivo e um valor do Registro. O teste usou um volume NTFS em um VHDX novo e exclusivo **dentro do convidado**, com operações de arquivo diretas, alinhadas e com gravação síncrona. Um processo fora da árvore também alterou um arquivo e um valor dentro do intervalo observado.

| Quem escreveu | Criação revertida | Alteração revertida | Exclusão revertida |
| --- | --- | --- | --- |
| Processo pai | Arquivo e valor | Conteúdo anterior do arquivo e DWORD anterior | Arquivo e valor binário anterior |
| Processo filho | Arquivo e valor | Conteúdo anterior do arquivo e DWORD anterior | Arquivo e valor binário anterior |
| Processo concorrente | Os dois objetos de autoria mista foram bloqueados | O arquivo e o valor mantiveram a gravação externa | Os objetos vizinhos permaneceram intactos |

**12 operações aplicadas e duas bloqueadas** na sessão de I/O direta. O teste conferiu materialmente as 12 inversas, inclusive o tipo e o conteúdo do valor binário. Na variante com cache, o trace também atribuiu operações sobre os arquivos a `System (4)`, inclusive `SetEndOfFileInformationFile`. Nessas variantes os seis itens de arquivo foram recusados e os seis itens de Registro passaram. A prova não pressupõe que uma gravação do kernel pertença ao instalador.

## Outras verificações

- O teste WinForms carregou a sessão real, mostrou 109 diferenças, 222 itens observados e 37 linhas na aba de processos, módulos e memória. Os manipuladores mostraram confirmações para um item e para 107 itens. O teste respondeu **Não**. A verificação ocorreu em memória no convidado não interativo.
- A opção de ponto de Restauração do Sistema estava desmarcada. Em prova separada, o Windows Sandbox informou que o serviço necessário estava desativado ou sem dispositivo habilitado: havia zero pontos antes e zero pontos novos com a descrição exclusiva solicitada. A validação recusou prosseguir. Nenhum ponto foi aplicado.
- O servidor local em modo de teste respondeu HTTP 200 em `/qa-7zip.html` e `/qa-7zip.json`. O POST autenticado para `/api/assistente` respondeu HTTP 409 e a pasta de sessões reais permaneceu vazia.
- Uma tentativa preliminar de captura não recebeu as sondas finais no trace do Process Monitor. O Estrato bloqueou a reversão nessa captura. A versão integrada aguarda a drenagem do monitor e exige as sondas do próprio processo.
- O cofre cifrado foi reaberto depois da instalação. Um teste separado no mesmo convidado verificou que adulterar um byte da cópia cifrada causa rejeição.

Em uma repetição com o próprio script publicado, a sessão `bbdd091d46084735bc820da99a80e837` registrou 108 itens elegíveis. O lote aplicou 104 reversões, bloqueou 4 e encontrou 1 já aplicada individualmente. As seis verificações passaram, incluindo a restauração do valor anterior, preservação dos conflitos e dos vizinhos e repetição idempotente.

## Como reproduzir

Execute `qa\Instalacao7Zip.Sandbox.ps1` com os parâmetros `-Instalador7Zip`, `-Procmon64` e `-AceitarLicencaProcmonNoSandbox`, usando as distribuições verificadas acima. O script cria um Sandbox novo, inicia o 7-Zip somente no convidado, testa o antes/depois, a seleção individual, as alterações por terceiros e o lote. Ele encerra a própria instância e remove sua área temporária. Os totais dependem dos outros escritores que o Windows observar em cada execução. O script `qa\Estados.Arquivos.ps1` contém as regressões de reversão de arquivos com dados temporários exclusivos. [Interface de linha de comando do Windows Sandbox](https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-cli)
