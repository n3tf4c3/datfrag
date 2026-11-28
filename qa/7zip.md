# Instalação real e reversão seletiva no Windows Sandbox

Em 28 de novembro de 2026, o Estrato executou o instalador x64 oficial do 7-Zip 26.06 em um convidado Windows descartável e conferiu os efeitos da reversão por releitura de arquivos e Registro. A captura inicial para o raio-X, a instalação monitorada pelo produto e a prova com processo filho foram execuções distintas.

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
