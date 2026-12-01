# Ensaio de pronto no Windows 11 em português

Em 1º de dezembro de 2026, o DatFrag acompanhou os três programas do critério de pronto numa VM descartável de Windows 11: o 7-Zip 26.06 x64 em EXE e em MSI e o Autoruns 14.3 portátil. Os ensaios anteriores usaram Windows Server 2025 em inglês. Este usou o mesmo sistema e o mesmo idioma do PC do usuário.

## Ambiente

- **Mídia:** ISO oficial `Windows11_Client_x64_pt-br_26300_9457.iso`, com SHA-256 `D9AC87C1E9E47E0EB34EED443E5691C31781074E67608A51AEE50D7C7039F684`, igual ao publicado pela Microsoft.
- **Sistema:** Windows 11 Pro em português, build 26300, sem ativação.
- **VM:** VMware Workstation, sem rede, USB, pastas compartilhadas nem aceleração 3D. Cada VM foi apagada no fim da sua rodada.
- **Instalação automática:** a exigência de TPM, Secure Boot e memória foi desviada pela chave `LabConfig`. A conta interna de administrador foi renomeada para entrar sozinha; o perfil continua `Administrador`.
- **Programas:** `7z2606-x64.exe` (SHA-256 `9B697F65…42EC`), `7z2606-x64.msi` (`6DC82256…AF9F`) e `Autoruns64.exe` 14.3 (`D8DEB836…9DCE`, assinado pela Microsoft Corporation). Process Monitor 4.13 x64 conferido pelo SHA-256 aceito pelo DatFrag.
- **Roteiro:** o mesmo da validação de `qa/trace-filtrado.md`. Em cada cenário, outro processo grava um item vizinho no mesmo lugar do programa, e um processo novo reabre a sessão e aplica `Undo-EstratoInstallation -All`, o caminho de **Limpar pelo histórico**.

## Primeiras rodadas, sobre `e3bc258`

| Cenário | Rodada `6ed39c58` | Rodada `333096b8` |
| --- | --- | --- |
| Autoruns | Íntegra. Limpar removeu `EulaAccepted` e bloqueou a chave, que tinha um valor de outro processo. | Íntegra, sem mudanças. Os 5 itens da chave ficaram com "Uma operação de montagem, substituição ou renomeação afetou a cobertura desta chave." Limpar não teve o que aplicar. |
| EXE do 7-Zip | Íntegra, mas só as 23 mudanças de Registro entraram no histórico. Limpar removeu o Registro e deixou os 108 arquivos e os 2 atalhos. | Igual. |
| MSI do 7-Zip | Interrompido pelo roteiro (abaixo). | Íntegra, vinculada ao serviço do Windows Installer, 139 diferenças bloqueadas. `msiexec /x` removeu o produto e preservou o vizinho. |

Nas duas rodadas, os arquivos do EXE ficaram nos itens observados com "Outro processo modificou o objeto ou um ancestral durante a sessão", com o `System (4)` como terceiro. A pasta de atalhos do menu Iniciar ficou com "Atributos de arquivo não cobertos: NotContentIndexed".

Na rodada `6ed39c58`, o roteiro gravava as etapas com `Add-Content` num arquivo que outro processo lia a cada 1,5 segundo. No Windows 11, a gravação passou a falhar com "O fluxo não era legível" e derrubou o cenário MSI antes de o instalador abrir. O roteiro passou a abrir o arquivo em modo de acréscimo compartilhado, com novas tentativas. O DatFrag não usa esse caminho.

## Diagnóstico, rodada `4d3e895d`

O roteiro passou a guardar, para cada grupo de itens observados, o motivo, um exemplo e as operações do `System`. Numa cópia do DatFrag só dentro da VM, a sessão guardava o XML do trace para um resumo das operações nas pastas do 7-Zip e das montagens de Registro.

- **EXE:** nos 108 arquivos, o `System` paginou o conteúdo e ajustou o fim de arquivo **antes** da sonda de fim do inventário. Assim a descarga não podia ser dispensada sozinha, e a prova vinha da escrita integral conferida com o pacote 7-Zip 26.06. Essa prova não se formava porque o detalhe do trace trazia números com ponto, como `Length: 127.444` na escrita do instalador e `Length: 131.072` na paginação do `System`.
- **Causa:** o Process Monitor escreve os inteiros do detalhe com o separador de milhar do idioma do Windows: `127,444` em inglês e `127.444` em português. O leitor interpretava esses campos só no formato inglês (`NumberStyles.AllowThousands` com `InvariantCulture`). Num Windows em português, qualquer gravação de 1.000 bytes ou mais invalidava a escrita integral. Como a paginação do `System` grava blocos de pelo menos 4.096 bytes, isso atingia todos os arquivos. Os ensaios em Windows Server em inglês não tinham como mostrar isso.
- **Autoruns:** a sessão ficou íntegra e Limpar funcionou. A única montagem de Registro foi a do `Amcache.hve`, em `\REGISTRY\A`, que o leitor já trata como hive privada. O caso da rodada `333096b8` não se repetiu.

## Correção

- `LeitorXml.InteiroDoDetalhe` (`instalador/Evidencia.ps1`) lê os inteiros do detalhe com vírgula, ponto, espaço, espaço inseparável ou apóstrofo como separador de milhar. Exige um só separador, grupos de dois ou três dígitos e o último de três. Qualquer outro formato devolve -1 e bloqueia, como antes. A escrita integral (`Offset`, `Length`, `EndOfFile`) e o fim de arquivo informado pelo `System` usam esse leitor.
- O motivo do bloqueio por montagem, substituição ou renomeação no Registro passa a citar o processo, o PID, a operação e o caminho. Uma repetição do caso do Autoruns vai mostrar a causa no próprio histórico.
- `instalador/tests/Test-Evidencia.ps1` cobre a escrita integral e a descarga após a sonda com `127444`, `127,444`, `127.444`, espaço inseparável, espaço estreito, apóstrofo e `1,27,444`. Também cobre 11 formatos ambíguos, que precisam bloquear, uma paginação além do último bloco, um fim de arquivo diferente do escrito e o motivo de montagem, renomeação e gravação sem caminho.
- Cada parte da correção foi desfeita numa cópia, e o teste falhou nas seis mutações com a mensagem correspondente.
- A bateria `Testar-DatFrag.ps1` passou com 14 de 14 roteiros no PowerShell do usuário.

## Validação final, rodada `94c169a0`, com a correção

O código do convidado tinha `instalador/Evidencia.ps1` com SHA-256 `F9A61921…F99E`, igual ao da branch, sem nenhuma alteração de diagnóstico.

| Cenário | Resultado |
| --- | --- |
| Autoruns, 1ª vez | Íntegra, XML de 278.754.485 bytes, 2 mudanças elegíveis. Limpar removeu `EulaAccepted` e bloqueou a chave ("Esta chave contém dados ou suas permissões mudaram."). O valor do outro processo ficou. |
| Autoruns, 2ª vez, depois de apagar a chave | Igual, XML de 108.517.318 bytes. |
| EXE do 7-Zip | Íntegra, XML de 50.205.348 bytes, 132 mudanças elegíveis. Limpar aplicou 131 e bloqueou `App Paths\7zFM.exe`, como no Windows Server. Os 108 arquivos viraram 1, o do vizinho. Atalhos e chaves removidos. |
| MSI do 7-Zip | Íntegra, vinculada ao serviço do Windows Installer (cliente PID 4432), 138 diferenças bloqueadas. Limpar não tocou o produto. `msiexec /x` terminou com zero e preservou o vizinho. |

As entradas COM do 7-Zip em `HKCU\Software\Classes\WOW6432Node\CLSID` continuam com "Visão WOW64 ou Classes não comprovada pelo rastreamento", dentro da limitação aceita no critério de pronto.

Duas pastas ficaram depois da limpeza do EXE. `C:\Program Files\7-Zip` ficou por causa do arquivo do vizinho, como esperado. `C:\ProgramData\Microsoft\Windows\Start Menu\Programs\7-Zip` ficou vazia: os dois atalhos foram removidos, mas a pasta tem o atributo NotContentIndexed, que o DatFrag não cobre, e por isso não entrou no histórico.

## O que não foi verificado

- O caso da rodada `333096b8`, em que uma operação de montagem, substituição ou renomeação no Registro tirou a cobertura da chave do Autoruns, não se repetiu em três execuções. A causa continua desconhecida; o novo motivo vai identificá-la se acontecer de novo.
- Cada cenário com a correção rodou uma vez, e o Autoruns duas.
- Não foi verificado se a pasta vazia de atalhos também ficava no Windows Server, nem qual processo marca a pasta com NotContentIndexed.
- Os formatos de número de outros idiomas foram testados só com traces sintéticos.

## Evidência

Os JSON estão em `qa/windows11-pronto-vm`:

- [origem](windows11-pronto-vm/origem-rodada1.json) e [resultado](windows11-pronto-vm/resultado-rodada1.json) da rodada `6ed39c58`;
- [origem](windows11-pronto-vm/origem-rodada2.json) e [resultado](windows11-pronto-vm/resultado-rodada2.json) da rodada `333096b8`;
- [origem](windows11-pronto-vm/origem-diagnostico.json) e [resultado](windows11-pronto-vm/resultado-diagnostico.json) do diagnóstico;
- [origem](windows11-pronto-vm/origem-validacao-final.json) e [resultado](windows11-pronto-vm/resultado-validacao-final.json) da validação final.

O campo `alteracoes` de cada origem lista os arquivos alterados sobre `e3bc258`, e o campo `instalador` traz o SHA-256 de cada arquivo enviado ao convidado.
