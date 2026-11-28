# Instalação com descoberta automática · QA em Windows Sandbox

Em 28 de novembro de 2026, o Estrato iniciou o 7-Zip 26.06 x64 em dois convidados limpos. Nos dois casos a chamada de produção recebeu o instalador e os parâmetros do modo silencioso. A árvore de processos, as pastas e os valores do Registro foram identificados pelo Estrato. Procmon 4.13 x64 e o instalador foram conferidos pelos SHA-256 do roteiro. A captura e as reversões rodaram somente nos convidados.

| Execução do 7-Zip | Estado da pasta | Resultado da captura | Resultado da reversão |
| --- | --- | --- | --- |
| Diretório padrão do Windows Sandbox | Ausente antes, 107 arquivos depois | 269 itens observados. 105 arquivos elegíveis no destino. | 124 alterações únicas revertidas. |
| Novo diretório em volume NTFS dedicado | Ausente antes, 107 arquivos depois | 268 itens observados, 2 arquivos elegíveis no destino. | 20 alterações únicas revertidas. |

O XML do Process Monitor teve 32.081.065 e 36.506.937 bytes, respectivamente. Cada ensaio reabriu o cofre, selecionou um item, verificou o efeito da inversa, editou History.txt e Path64 fora da captura e solicitou o lote. As duas edições posteriores, o arquivo vizinho e o valor vizinho sobreviveram. Repetir a primeira seleção retornou AlreadyApplied. A contagem única inclui a seleção individual e exclui sua repetição no lote.

Em uma segunda execução no diretório padrão, a contagem após o lote encontrou 2 dos 107 arquivos. O restante corresponde a 105 remoções efetivas do diretório do programa. Os itens preservados incluem History.txt, Lang\cs.txt.

Na repetição em uma pasta temporária do volume NTFS dedicado, o catálogo reteve as alterações do Registro, e todos os arquivos do destino ficaram bloqueados. O trace apontou escritor de sistema adicional em 7z.exe. A asserção do roteiro que exige um arquivo reversível nesse destino reprovou. As verificações de proteção de mudanças posteriores e a reversão individual do valor do Registro passaram. O resultado mostra que a cobertura pode variar entre instalações do mesmo executável.

## Pai, filho e terceiro

O instalador de teste e a pasta do volume NTFS receberam nomes aleatórios. Cada processo criou, modificou e apagou um arquivo e um valor no Registro. O filho terminou 2.446 ms após o pai. O Estrato identificou os dois PIDs, aguardou o filho e realizou as 12 inversas. O roteiro conferiu os 4.096 bytes de cada arquivo restaurado, o tipo DWORD e o valor binário exato no Registro. O XML teve 37.549.428 bytes.

A mesma execução verificou dois alvos com autoria mista. As gravações concorrentes ficaram fora do catálogo de reversões. Também houve dois bloqueios no clique por alterações posteriores à sessão. Os dois vizinhos dedicados ao teste permaneceram intactos. O arquivo de prova usa I/O direta e síncrona para que o Windows atribua cada gravação do teste ao seu autor.

## Interface, Registro e cópias de sombra

A tela nativa ofereceu um campo de caminho para escolher o instalador. O botão Monitorar e instalar executou o núcleo de coleta e abriu automaticamente a revisão. Desfazer selecionados recuperou o valor anterior de teste. A interface carregou as quatro abas da revisão. O teste isolado do provedor do Registro confirmou 13 verificações, inclusive vistas compartilhadas, dados protegidos, exclusão de uma chave com descendente sem autoria e incompatibilidade entre operação e diferença.

Uma leitura independente recuperou bytes anteriores nas cópias de sombra de C: e do volume NTFS dedicado. Dois requesters simultâneos permitiram verificar que fechar o canal de entrada de um liberava a sua sombra e preservava a do outro. Ao forçar a interrupção diretamente no executável auxiliar, a sombra ainda estava acessível após 49 segundos. O descarte da VM encerrou esse teste.

## Reprodução

Execute qa\Automatico.Sandbox.ps1 com -Instalador7Zip, -Procmon64 e -AceitarLicencaProcmonNoSandbox. Repita com -VolumeNTFSPara7Zip para o ensaio em que a pasta temporária do processo reside no VHDX NTFS do convidado e o instalador cria o seu próprio diretório. O roteiro também cobre a instalação pai/filho e o provedor do Registro. Os percentuais de cobertura dependem do sistema de arquivos e dos demais escritores observados.

[Resultado em JSON](automatico-resultados.json) · [Relatório no Estrato](http://127.0.0.1:48765/qa-7zip.html#automatico) · [Release oficial do 7-Zip](https://github.com/ip7z/7zip/releases/tag/26.06) · [Process Monitor](https://learn.microsoft.com/en-us/sysinternals/downloads/procmon)
