# Trace filtrado do Process Monitor e volumes sem letra

Em 30 de novembro e 1º de dezembro de 2026, o DatFrag passou a capturar e converter o trace do Process Monitor com um filtro próprio. O ensaio usou o código de trabalho sobre a base `b6a01ee`, que já inclui a correção da conversão (PR #7).

O teste foi feito em VMs VMware descartáveis com Windows Server 2025 Evaluation, sem rede, USB nem pastas compartilhadas. Cada VM foi apagada ao fim. Os resultados saíram pela porta serial. O Process Monitor 4.13 x64 foi conferido pelo SHA-256 aceito pelo DatFrag.

## O problema

Quatro minutos do Autoruns 14.3 portátil geraram 11 GiB de PML e 8,7 GB de XML (`qa/portatil-msi.md`). O `LeitorXml` e a conferência das sondas aceitam no máximo 1 GiB, então a sessão ficava incompleta e o **Limpar pelo histórico** não tinha o que aplicar. A captura usava `/NoFilter` e a conversão exportava tudo.

## O que mudou

- **Filtro.** `New-EstratoProcmonConfig` (`instalador/Sessao.ps1`) grava um `.pmc` que exclui 59 operações pelo nome exato, com descarte dos eventos filtrados (`DestructiveFilter = 1`). A lista vem do próprio leitor (`LeitorXml.OperacoesIgnoradas`, `instalador/Evidencia.ps1`). Só entram operações que nenhum ramo do leitor usa, em qualquer processo, com qualquer resultado e qualquer detalhe. As colunas exportadas são as que o leitor lê.
- **Captura e conversão.** As duas carregam o `.pmc` com `/LoadConfig`. A conversão aplica o filtro de novo com `/SaveApplyFilter`. O SHA-256 do `.pmc` fica na sessão (`FiltroProcmon`).
- **Configuração do usuário.** O Process Monitor grava a configuração carregada em `HKCU\Software\Sysinternals\Process Monitor`. O DatFrag guarda essa chave antes da captura e a devolve no fim, preservando só a aceitação da licença.
- **Proteção de disco.** O PML é medido a cada 2 segundos durante a espera pela árvore. A 512 MiB, o DatFrag avisa uma vez. A captura é interrompida a 2 GiB, ou quando o disco da área temporária fica abaixo de 4 GiB livres. A sessão nem começa se não houver 4,5 GiB livres. Na conversão, um vigia encerra o conversor se o XML passar de 1 GiB (sessão incompleta, com aviso) ou se o disco chegar ao piso (falha). A interrupção fica no histórico, no valor `Interrupcao`.
- **Volumes sem letra.** O leitor recebe um mapa de volumes tirado no início e no fim da captura (seção própria abaixo).

## Rodada de medição (rodada 0)

A primeira rodada capturou direto com o Process Monitor, sem a sessão completa do DatFrag, e mediu o mesmo PML convertido com e sem o filtro. O filtro ainda tinha a primeira lista, de 56 operações. A lista final acrescentou `IRP_MJ_CLOSE`, `FASTIO_RELEASE_FOR_SECTION_SYNCHRONIZATION` e `QueryCaseSensitiveInformation`.

| Cenário | PML | XML sem filtro | XML com filtro | Eventos sem filtro → com filtro | Evidência |
| --- | --- | --- | --- | --- | --- |
| Autoruns, captura sem filtro (235 s) | 12.510 MiB | 9.621.495.011 bytes | 159.529.702 bytes | 21.710.672 → 389.452 | Tabela de processos igual (422 processos, 18.108 módulos) |
| Autoruns, captura com filtro (217 s) | 352 MiB | 311.559.598 bytes | 311.559.598 bytes | 773.218, nenhum de operação excluída | Íntegra, SHA-256 igual com e sem filtro |
| EXE do 7-Zip 26.06 | 58 MiB | 58.037.183 bytes | 31.008.445 bytes | 157.395 → 80.131 | Igual (SHA-256 `8AD788AF…`) |
| MSI do 7-Zip 26.06 | 87 MiB | 81.557.505 bytes | 37.720.303 bytes | 222.220 → 97.245 | Igual (SHA-256 `06977491…`), serviço MSI identificado |

No Autoruns sem filtro, 98,2% dos eventos eram de operações que o leitor ignora. As maiores foram `RegEnumValue` (5,86 milhões), `RegOpenKey` (5,65 milhões), `RegQueryKey` (5,54 milhões), `RegCloseKey` (2,90 milhões) e `RegQueryValue` (0,93 milhão). Depois do filtro, as tentativas que falham somam cerca de 3% do que sobra, e por isso o filtro não exclui resultados.

### Comportamentos do Process Monitor observados

- A configuração carregada com `/LoadConfig` fica gravada no perfil do usuário. O `DestructiveFilter = 1` persistiu numa captura seguinte com `/NoFilter`. Sem a devolução da chave, uma captura manual do usuário depois de uma sessão descartaria eventos.
- O PML cresce em blocos pré-alocados de 128 MiB. A proteção de disco mede esse tamanho, e limites de teste menores que 128 MiB disparam no primeiro bloco.
- O filtro não poda a tabela de processos nem os módulos.
- O XML exportado traz exatamente as colunas configuradas. A coluna de sequência não existe no Process Monitor 4.13.

## Validação da sessão completa, antes da correção de volumes

Rodada `b1c64d1c46a74c3e89749327251b9495`, com a lista final de 59 operações (`.pmc` de 3.936 bytes, SHA-256 `0394E946…E620`):

| Cenário | Resultado |
| --- | --- |
| EXE do 7-Zip (`/S`), com um processo de terceiro gravando um arquivo vizinho | Íntegra, XML de 85.291.549 bytes, 132 mudanças, todas elegíveis. **Limpar pelo histórico** aplicou 131 e bloqueou 1 (`App Paths\7zFM.exe`, "Esta chave contém dados ou suas permissões mudaram."). Os 108 arquivos viraram 1, o do terceiro. Chave e atalhos removidos. |
| MSI do 7-Zip (`/qn`), com vizinho | Íntegra, XML de 87.594.470 bytes, vinculada ao serviço do Windows Installer (cliente PID 5048), 138 diferenças, todas bloqueadas com a orientação de usar o desinstalador. `msiexec /x` terminou com zero e preservou o vizinho. |
| Interrupção (aviso 32 MiB, teto 96 MiB) | Parou em 5 segundos com "O registro do Process Monitor chegou a 128 MiB, acima do limite de 96 MiB…". O histórico mostra a sessão incompleta, com o motivo. Nenhuma pasta `estrato-sessao-*` nem Process Monitor restante. |
| Equivalência com a lista final, mesmo PML convertido com e sem filtro | EXE: XML de 60,5 MB → 20,6 MB. MSI: 72,5 MB → 23,1 MB. SHA-256 da evidência igual nos dois. |
| Configuração do Process Monitor depois de cada sessão | Só `EulaAccepted = 1`, como antes. |
| Autoruns portátil, 4 min 42 s, com vizinho no Registro | XML de 162.002.536 bytes, dentro do limite. **Sessão incompleta**: "Alias de volume ou destino relativo que não pôde ser correlacionado." |

### O alias de volume

A rodada de diagnóstico `4ecd2f6b603b4eec9829c43712282a97` repetiu o Autoruns com a mensagem de alias detalhada, só na cópia do convidado. Os eventos que invalidaram a sessão vieram todos de fora da árvore:

- `TiWorker.exe` gravando `\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD` e `BCD.LOG`;
- `System` gravando `BCD.LOG` e o volume `\Device\HarddiskVolume1` inteiro;
- `svchost.exe` gravando o volume `\Device\HarddiskVolume1` inteiro.

`\Device\HarddiskVolume1` é a partição EFI, que não tem letra. O Process Monitor só troca o dispositivo pela letra, e o leitor invalidava a sessão diante de qualquer caminho `\Device\HarddiskVolume…`, de qualquer processo. Essa manutenção do Windows não tem relação com o Autoruns. Ela ficava escondida porque antes o XML não cabia na leitura, e as sessões do EXE e do MSI duram poucos segundos.

## Correção dos volumes sem letra

A sessão lê os volumes do Windows (`FindFirstVolume`, `QueryDosDevice`, `GetVolumePathNamesForVolumeName`) antes da captura e depois do fim dela. Só os volumes com as mesmas pastas nas duas leituras entram no mapa. Cada volume aparece pelo nome do dispositivo e pelo `Volume{guid}`. O leitor usa o mapa assim:

- **Volume montado numa pasta, sem letra.** O caminho de dispositivo vira o caminho DOS da pasta, inclusive no destino de uma renomeação e na abertura de um arquivo da árvore por outro processo. Conflitos de autoria continuam detectados.
- **Volume sem letra nem pasta (EFI, recuperação).** Gravações de processos fora da árvore são ignoradas. Nenhum arquivo da árvore tem caminho DOS nesse volume, e a árvore só chegaria lá por um caminho de dispositivo, que invalida a sessão. Gravação da própria árvore nesse volume invalida.
- **O volume inteiro.** Outro processo gravando o volume inteiro é ignorado, como já acontecia com `C:`. A árvore gravando o volume inteiro invalida.
- **Dispositivo fora do mapa** (cópia de sombra, volume montado ou desmontado durante a sessão, nome parecido com um volume do mapa). Continua invalidando, como antes.
- **Sem mapa.** O leitor não consulta o Windows por conta própria. Todo caminho de dispositivo invalida, como antes.

## Testes e falsificação

`instalador/tests/Test-FiltroProcmon.ps1` cobre o contrato filtro × leitor, o formato do `.pmc`, os argumentos de captura e conversão, a devolução da configuração, a proteção de disco, a espera da árvore, a conversão vigiada e a ligação em `New-EstratoInstallation`. No contrato, cada operação excluída é injetada com detalhes perigosos, quatro resultados e vários processos, e a evidência precisa ficar igual. Dezesseis operações que o leitor usa servem de controle e precisam mudar a evidência.

`instalador/tests/Test-VolumesSemLetra.ps1` cobre a correção de volumes. O mesmo trace com caminhos DOS e com caminhos de dispositivo (pelo nome e pelo `Volume{guid}`) precisa dar a mesma evidência. A manutenção na partição EFI não pode mudar a evidência. A árvore gravando ali, ou no volume inteiro, precisa invalidar a sessão. O teste também cobre dispositivos fora do mapa, pastas de montagem malformadas, o mapa estável e a enumeração real dos volumes do Windows. Os dois testes entram em `Testar-DatFrag.ps1`.

Cada mudança foi desfeita numa cópia do código, e o teste correspondente precisou falhar:

- 23 mutações do filtro, da configuração, da proteção de disco, da espera da árvore e da conversão. Todas falharam, com a mensagem da verificação correspondente.
- 11 mutações da correção de volumes. Todas falharam. Exemplos: tirar a tradução, aceitar a árvore em volume sem letra, invalidar terceiros na EFI, comparar volumes por prefixo, aceitar mapa instável ou pasta malformada, usar os volumes do Windows quando a sessão não passou o mapa, e tirar a leitura dos volumes antes da captura.

## Validação final, com a correção de volumes

A rodada `ce57b04beed94a938e619aa6e9f5392a` usou a mesma base, com todos os arquivos desta mudança. No convidado, a partição EFI (`\Device\HarddiskVolume1`) e a de recuperação (`\Device\HarddiskVolume4`) não tinham letra nem pasta. O `C:` era `\Device\HarddiskVolume3`, e havia duas unidades de CD.

| Cenário | Resultado |
| --- | --- |
| Autoruns portátil, 4 min 33 s, com vizinho no Registro | **Íntegra.** XML de 156.544.685 bytes, PML de até 256 MiB. Duas mudanças elegíveis: a chave `HKCU\Software\Sysinternals\Autoruns` e o valor `EulaAccepted` dentro dela. **Limpar pelo histórico** removeu o valor e bloqueou a chave ("Esta chave contém dados ou suas permissões mudaram."), porque outro processo gravou `DatFragQAVizinho` nela. O valor desse processo ficou. |
| EXE do 7-Zip (`/S`), com vizinho | Íntegra, XML de 82.006.695 bytes, 132 mudanças elegíveis. **Limpar pelo histórico** aplicou 131 e bloqueou `App Paths\7zFM.exe`, como na rodada anterior. Os 108 arquivos viraram 1, o do vizinho. |
| MSI do 7-Zip (`/qn`), com vizinho | Íntegra, XML de 87.674.080 bytes, vinculada ao serviço do Windows Installer (cliente PID 2772). As 138 diferenças ficaram bloqueadas, com a orientação de usar o desinstalador. `msiexec /x` terminou com zero e preservou o vizinho. |
| Proteção de disco (aviso 128 MiB, teto 256 MiB), segundo Autoruns na mesma VM | O aviso apareceu 2 segundos depois da abertura: "O registro do Process Monitor já ocupa 128 MiB. Feche os programas abertos pelo instalador para concluir a sessão. Com 256 MiB, a captura será interrompida." O PML parou em 128 MiB e a sessão terminou sem interrupção. A parada no teto foi a da rodada anterior. |
| Equivalência com a lista final | EXE: XML de 162.416.346 → 21.415.615 bytes. MSI: 170.188.963 → 27.942.322 bytes. Tabela de processos e evidência iguais nos dois (SHA-256 `D2C8B4B5…` e `836B5F02…`). |
| Configuração do Process Monitor depois de cada sessão | Só `EulaAccepted = 1`. Nenhuma pasta `estrato-sessao-*` nem Process Monitor restante. |

A sessão íntegra do Autoruns, sozinha, não mostra se a manutenção do Windows voltou a gravar na partição EFI. A rodada `771d308b74814fa49007564a6a997767` repetiu o Autoruns com o mesmo código. Só na cópia do convidado, o leitor anotou cada caminho de dispositivo traduzido ou ignorado. A sessão ficou **íntegra** (XML de 157.662.573 bytes), e o **Limpar pelo histórico** removeu `EulaAccepted` e preservou o valor do outro processo. O leitor ignorou 17 gravações na partição EFI, todas de fora da árvore:

| Processo | Caminho | Gravações |
| --- | --- | --- |
| `TiWorker.exe` | `\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD` | 9 |
| `TiWorker.exe` | `\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD.LOG` | 1 |
| `TiWorker.exe` | `\Device\HarddiskVolume1` (o volume inteiro) | 3 |
| `System` | `\Device\HarddiskVolume1\EFI\Microsoft\Boot\BCD.LOG` | 1 |
| `System` | `\Device\HarddiskVolume1` | 1 |
| `svchost.exe` | `\Device\HarddiskVolume1` | 2 |

São as mesmas gravações que invalidavam a sessão antes da correção. Como o leitor só ignora esses caminhos quando recebe o mapa, a rodada também prova a ligação do mapa tirado no fim da captura ao leitor. O código do convidado nas duas rodadas finais tinha `instalador/Evidencia.ps1` com SHA-256 `BB2F8676…6FDB` e `instalador/Sessao.ps1` com SHA-256 `95B247A0…EBD5`, iguais aos do worktree.

## O que não foi verificado

- A ligação do mapa tirado no fim da captura ao leitor não tem teste de unidade. Ela foi provada pela rodada de diagnóstico na VM. O teste de unidade cobre a leitura antes da captura.
- Nenhuma VM teve volume montado numa pasta. A tradução desse caso só foi testada com traces sintéticos.
- Os limites padrão de 512 MiB, 2 GiB e 4 GiB não foram atingidos na VM. A interrupção e o aviso foram exercitados com limites de teste, em rodadas diferentes.
- O Autoruns é o único programa portátil ensaiado. Programas que gravam muito durante horas ainda dependem da proteção de disco.
- `qa\Estados.Arquivos.ps1` falhou no shell do agente também com o código da base `b6a01ee` ("Este objeto não pode ser aberto em uma transação"). Essa falha do ambiente já era conhecida: na entrega do PR #6, a bateria passou completa no PowerShell do usuário. Os outros 13 roteiros passaram. A bateria não foi rodada fora do shell do agente nesta mudança.

## Evidência

Os JSON estão em `qa/trace-filtrado-vm`:

- [origem](trace-filtrado-vm/origem-medicao.json) e [resultado](trace-filtrado-vm/medicao.json) da rodada de medição;
- [origem](trace-filtrado-vm/origem-validacao.json) e [resultado](trace-filtrado-vm/validacao.json) da validação antes da correção de volumes;
- [diagnóstico do alias](trace-filtrado-vm/diagnostico-alias.json);
- [origem](trace-filtrado-vm/origem-validacao-final.json) e [resultado](trace-filtrado-vm/validacao-final.json) da validação final;
- [origem](trace-filtrado-vm/origem-diagnostico-volumes.json) e [resultado](trace-filtrado-vm/diagnostico-volumes.json) do diagnóstico de volumes.

O campo `alteracoes` de cada origem lista os arquivos alterados sobre a base `b6a01ee`, e o campo `instalador` traz o SHA-256 de cada arquivo enviado ao convidado. Cada VM foi apagada ao fim da sua rodada.
