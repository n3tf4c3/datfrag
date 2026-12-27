# DatFrag no Windows

## Fotografias diárias e picos de build

Abra **Iniciar DatFrag.cmd**. Em **Meus discos**, escolha o volume e clique em **Ativar fotografias diárias**. A bandeja faz a primeira leitura e guarda uma fotografia por dia enquanto o Windows estiver em uso e o volume estiver disponível. Você pode fechar a aba. Para retomar automaticamente no próximo login, marque **Iniciar com o Windows** no menu do ícone. Ao voltar depois de um dia inteiro desligado, a coleta recomeça na data atual.

Durante uma leitura, **Interromper leitura** cancela o que está em andamento sem desligar a coleta diária. A próxima fotografia automática fica para o dia seguinte, mesmo que a bandeja seja reiniciada. **Fotografar agora** retoma no mesmo dia.

Selecione as datas inicial e final para comparar. **Tamanho** distribui os blocos pelos bytes na data final. **Variação** usa o valor absoluto do crescimento ou da redução. Clique numa pasta para abri-la dentro do próprio bloco e consultar seus detalhes; clicar de novo fecha. Se o bloco for pequeno demais, a pasta ocupa o mapa inteiro. **Ampliar** faz a pasta aberta ocupar o mapa inteiro, e **Pasta acima** volta um nível. A busca por nome localiza as pastas `target` e mostra o caminho de cada projeto.

Para registrar o que acontece entre as fotografias, escolha a pasta `target`, abra **Picos de build** e clique em **Monitorar picos nesta pasta** antes de compilar. O histórico mostra os tamanhos observados e o horário do maior valor. Um build muito rápido pode criar e remover um arquivo entre medições. Períodos com o aplicativo fechado ou a pasta indisponível podem ter lacunas.

As fotografias registram tamanhos lógicos por pasta e somam os arquivos diretos de cada uma. A leitura percorre o volume ao longo do tempo. Regiões sem acesso ou com redirecionamentos aparecem como parciais. O histórico e as preferências ficam em `dados-locais` dentro deste projeto, separados por usuário do Windows. A tela **Demonstração** tem um conjunto de exemplo independente.

## Mapa de ocupação

Em **Escanear pasta**, use **Escolher pasta** na faixa inferior. Ao lado ficam o andamento, a quantidade de arquivos e o tamanho lido. Cada retângulo ocupa uma área proporcional aos bytes encontrados. Clique em uma pasta para ver os filhos dentro do próprio bloco. Com o ponteiro sobre o mapa, cada clique com o botão direito volta um nível. O mesmo atalho funciona na comparação de fotografias. Use **Ampliar** para examinar uma área pequena ou clique no caminho do cabeçalho para ir direto a uma pasta anterior. Um clique em um arquivo mostra seus detalhes.

A leitura usa os tamanhos lógicos que o navegador consegue consultar localmente. O seletor alternativo inclui as pastas que contêm arquivos. Leituras interrompidas, acessos incompletos e o limite de 150 mil itens aparecem na tela. Os resultados da varredura de pasta ficam na aba atual.

O painel já vem empacotado. Após editar os fontes de interface, execute `node empacotar-painel.cjs` no projeto para atualizar os dois arquivos estáticos servidos pelo ícone da bandeja.

## Assistente de instalação

Abra **Instalacao monitorada.cmd**, ou escolha **Instalar ou desfazer um programa** no menu do DatFrag na bandeja. O Windows solicita elevação para o assistente que acompanha o instalador. O painel do navegador e o observador simples de arquivos continuam funcionando como usuário comum.

## Monitorar e instalar

1. Escolha o EXE ou MSI na aba **Nova instalação**. A escolha do instalador define qual árvore de processos acompanhar. O assistente encontra os caminhos durante a instalação.
2. Aceite a licença do Microsoft Sysinternals Process Monitor no primeiro uso e clique em **Monitorar e instalar**. O DatFrag verifica o SHA-256 do Procmon64 4.13 x64 e busca o executável oficial quando necessário. Para uso offline, a mesma versão pode ficar em `instalador/bin/Procmon64.exe`.
3. Use o instalador normalmente e adie pedidos de reinicialização até terminar a captura. Se ele abrir o aplicativo recém-instalado, feche-o para encerrar a sessão. O DatFrag aguarda o último processo filho e então abre a revisão.
4. Em **Antes e depois**, cada linha mostra o caminho, o que mudou e se a mudança pode ser desfeita. Arquivos têm tamanho e SHA-256. Valores do Registro mostram tipo e conteúdo ou hash. **Operações observadas** identifica os responsáveis, e **Processos e memória** mostra as imagens carregadas e o consumo de memória observado.

## Desinstalar um programa ou limpar uma tentativa de instalação

Na aba **Revisar e desfazer**, escolha a sessão e clique em **Abrir sessão**. Confira o nome do instalador, a data, o código de saída e a integridade da captura. Se o instalador terminou com erro, uma captura concluída ainda permite revisar o que ele e seus processos filhos gravaram antes de falhar.

- **Desinstalar pelo Windows…** abre a lista de aplicativos instalados, inclusive quando você ainda não tem uma sessão do DatFrag. Escolha o programa e siga o desinstalador do fabricante. Se houver uma sessão, abra-a depois para conferir o que sobrou.
- **Limpar pelo histórico** tenta desfazer todas as mudanças elegíveis daquela instalação, inclusive quando a tentativa falhou antes de registrar um desinstalador. **Desfazer selecionados** limita a operação aos itens marcados. Confira a seleção e confirme. O assistente mostra o resultado por item.

No modo automático, a autorização corresponde a um arquivo, pasta, chave ou valor específico do catálogo. O DatFrag confere de novo o estado atual antes de aplicar cada item. Edições posteriores e gravações compartilhadas com outro processo podem bloquear a reversão. Diretórios e chaves criados pelo instalador só são removidos quando vazios.

Para os arquivos, o DatFrag pede duas cópias de sombra temporárias ao Windows em cada volume NTFS local compatível. Elas permitem buscar o conteúdo anterior de um caminho descoberto posteriormente. Se um volume estiver sem VSS, o DatFrag pode reconhecer criações em novas pastas de instalação pelo inventário de nomes. Em **Cobertura** aparecem o método e os volumes disponíveis. A restauração de um arquivo modificado ou apagado requer uma pré-imagem e suporte transacional do volume. Arquivos com fluxos adicionais, redirecionamentos ou outros metadados sem suporte ficam bloqueados.

O estado anterior e o final das configurações de aplicativos em HKCU e HKLM passam por um índice temporário em memória, incluindo as vistas de 32 e 64 bits e as áreas de desinstalação e App Paths. Só itens atribuídos à árvore entram no catálogo de reversão. Áreas protegidas, dados de credenciais e origens ambíguas ficam fora da recuperação automática.

As entradas do Explorador em `HKCR` e em `Software\Classes`, como menu de contexto, arrastar e soltar e servidores COM, aparecem em **Antes e depois**, mas **Limpar pelo histórico** não as desfaz. O rastreamento não mostra em qual das origens da vista mesclada `HKCR` nem em qual vista, de 32 ou de 64 bits, a gravação aconteceu. Para removê-las, use o desinstalador do programa. A pasta do programa no menu Iniciar também pode ficar vazia depois da limpeza, quando recebe o atributo NotContentIndexed, que o DatFrag não cobre.

Num pacote MSI, quem grava os arquivos e o Registro é o serviço do Windows Installer (`msiexec.exe /V`, iniciado pelo `services.exe`), fora da árvore. O histórico lista essas gravações e o antes e depois que as fotografias cobrem, sempre como itens não elegíveis. O DatFrag confere no log de Aplicativo se a transação foi pedida pela árvore: os eventos 1040 e 1042 do MsiInstaller precisam ter sido gravados pelo serviço observado e trazer o PID do cliente. O registro do produto no Windows Installer fica fora do catálogo, e desfazer só uma parte deixaria o produto registrado pela metade. Para remover um produto MSI, use o desinstalador do Windows.

A caixa **Também criar um ponto de Restauração do Sistema** é opcional e começa desmarcada. Se marcada, o DatFrag exige confirmação de um ponto novo pelo Windows antes de iniciar o instalador. A disponibilidade depende da Proteção do Sistema. O assistente do próprio Windows permite revisar o efeito em aplicativos, configurações e drivers antes de confirmar. Esse recurso preserva arquivos pessoais.

## Cofre e privacidade

O histórico de cada conta fica em `dados-locais\<SID>\instalacoes` dentro da pasta do DatFrag. O assistente cifra os dados com a proteção da conta do Windows (DPAPI) e confere a gravação por decifragem. Ele guarda um registro antes de abrir o instalador. Quando o instalador e seus filhos terminam, o DatFrag salva os estados anteriores recuperáveis, o que ficou depois e os processos responsáveis. Se o Windows recusar a abertura, reabra a tentativa em **Revisar e desfazer** para ver o nome do instalador e o motivo informado pelo Windows. Uma sessão incompleta fica disponível para diagnóstico.

Para extensões do Explorador criadas em `Shell Extensions\Approved`, o histórico confere separadamente as vistas de 32 e 64 bits. Uma regravação com bytes idênticos pode bloquear a reversão. O DatFrag verifica novamente a evidência dentro da transação que exclui o valor.

Uma captura com auditoria persistente pode ser revisada após reinícios normais enquanto o Windows conservar a evidência desde a captura. O DatFrag habilita a auditoria de sucesso do Registro e de mudanças de política e acrescenta regras de auditoria nas duas chaves `Approved` e na chave de sondas `HKLM\SOFTWARE\DatFrag\ApprovedAudit`. Também registra a tarefa `DatFrag-Approved-Recorder`, que inicia a coleta ETW em cada boot. Essas configurações persistem no Windows.

O DatFrag confere cada desligamento e inicialização nos logs do Sistema e de Segurança. Quando há uma trilha ETW validada para o intervalo de escrita, ele usa a vista física e o nome do valor para identificar o conflito. Um acesso de escrita sem cobertura ETW suficiente pode bloquear os valores acompanhados na mesma vista. O diretório restrito `%SystemRoot%\System32\LogFiles\WMI\DatFrag-Approved` guarda até quatro arquivos ETW iniciados na captura e oito da coleta de inicialização, com limite de 64 MiB por arquivo.

Se a captura só conseguiu iniciar a coleta em memória, o histórico informa essa limitação. Um desligamento inesperado ou uma lacuna na evidência bloqueia a exclusão. Sessões anteriores à auditoria persistente continuam dependendo da coleta do boot original.

Para guardar uma cópia de backup, abra a sessão e clique em **Exportar backup…**. O DatFrag cifra com age, decifra uma cópia de conferência e compara o SHA-256 antes de publicar em `%LOCALAPPDATA%\DatFrag\backups` (ou na pasta definida pela variável de ambiente `DATFRAG_BACKUP_DIR`, por exemplo uma pasta sincronizada em nuvem; caminhos antigos somente leitura podem ser informados em `DATFRAG_LEGACY_BACKUP_DIRS`, separados por `;`). Abrir o histórico e desfazer uma mudança usam a sessão local mesmo quando o Windows bloqueia a ferramenta de exportação. Sessões antigas gravadas exclusivamente em age ainda precisam de age para a leitura. Preserve o perfil da conta e o índice de sessões da máquina. O trace de processos fica em uma pasta temporária privada durante a análise.

O relatório **qa-7zip.html** documenta a instalação de referência no Windows Sandbox.
