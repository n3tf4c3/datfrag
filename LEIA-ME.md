# DatFrag no Windows

## Fotografias diárias e picos de build

Abra **Iniciar DatFrag.cmd**. Em **Meus discos**, escolha o volume e clique em **Ativar fotografias diárias**. A bandeja faz a primeira leitura e guarda uma fotografia por dia enquanto o Windows estiver em uso e o volume estiver disponível. Você pode fechar a aba. Para retomar automaticamente no próximo login, marque **Iniciar com o Windows** no menu do ícone. Ao voltar depois de um dia inteiro desligado, a coleta recomeça na data atual.

Selecione as datas inicial e final para comparar. **Tamanho** distribui os blocos pelos bytes na data final. **Variação** usa o valor absoluto do crescimento ou da redução. Clique numa pasta para entrar nela e consultar seus detalhes. O botão **Subir** volta à pasta anterior. A busca por nome localiza as pastas `target` e mostra o caminho de cada projeto.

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

## Voltar ao estado anterior

Abra a sessão. **Desfazer selecionados** aplica os itens marcados. **Desfazer instalação** tenta todos os itens elegíveis e mostra o resultado de cada um. Uma execução interrompida fica identificada no histórico. A reversão é feita por item e pode ter resultado parcial.

No modo automático, a autorização corresponde a um arquivo, pasta, chave ou valor específico do catálogo. O DatFrag confere de novo o estado atual antes de aplicar cada item. Edições posteriores e gravações compartilhadas com outro processo podem bloquear a reversão. Diretórios e chaves criados pelo instalador só são removidos quando vazios.

Para os arquivos, o DatFrag pede duas cópias de sombra temporárias ao Windows em cada volume NTFS local compatível. Elas permitem buscar o conteúdo anterior de um caminho descoberto posteriormente. Se um volume estiver sem VSS, o DatFrag pode reconhecer criações em novas pastas de instalação pelo inventário de nomes. Em **Cobertura** aparecem o método e os volumes disponíveis. A restauração de um arquivo modificado ou apagado requer uma pré-imagem e suporte transacional do volume. Arquivos com fluxos adicionais, redirecionamentos ou outros metadados sem suporte ficam bloqueados.

O estado anterior e o final das configurações de aplicativos em HKCU e HKLM passam por um índice temporário em memória, incluindo as vistas de 32 e 64 bits e as áreas de desinstalação e App Paths. Só itens atribuídos à árvore entram no catálogo de reversão. Áreas protegidas, dados de credenciais e origens ambíguas ficam fora da recuperação automática. Operações delegadas a serviços que já estavam em execução, como o serviço do Windows Installer, podem ficar sem autoria comprovada.

A caixa **Também criar um ponto de Restauração do Sistema** é opcional e começa desmarcada. Se marcada, o DatFrag exige confirmação de um ponto novo pelo Windows antes de iniciar o instalador. A disponibilidade depende da Proteção do Sistema. O assistente do próprio Windows permite revisar o efeito em aplicativos, configurações e drivers antes de confirmar. Esse recurso preserva arquivos pessoais.

## Cofre e privacidade

O cofre fica em `OneDrive\Projetos\PulsoDisco\backups`. Antes de abrir o instalador, o modo automático grava um marcador cifrado da sessão. Depois de encerrar a árvore e verificar a captura, guarda as pré-imagens necessárias ao desfazer, o estado final usado na conferência e os resultados da atribuição. Uma interrupção anterior à conclusão do catálogo deixa a sessão disponível para diagnóstico. As sessões antigas de escopo manual continuam abrindo no assistente.

O DatFrag decifra uma cópia de conferência e compara o SHA-256 antes de gravar o catálogo cifrado com age no OneDrive. A chave privada fica protegida pelo Windows para a conta local que executou a instalação. Abrir o backup requer essa conta, o perfil de proteção e o índice de sessões da máquina. O trace usado para detectar outros gravadores fica na área temporária privada durante a análise. As cópias VSS são liberadas ao fechar os processos auxiliares.

O relatório **qa-7zip.html** documenta a instalação de referência no Windows Sandbox.
