(() => {
  'use strict';

  // Um cenário inteiramente em memória. As assinaturas e pré-imagens são ilustrativas.
  const ausente = 'Ausente';
  const semCaptura = 'Estado anterior não capturado';
  const instalador = 'LumeSetup.exe';
  const auxiliar = 'LumeHelper.exe';
  const chaveVazia = 'Chave vazia, sem valores nem subchaves';
  const programa = 'C:\\Program Files\\Lume Studio';
  const dados = 'C:\\ProgramData\\Lume Studio';
  const chave = 'HKCU\\Software\\Lume Studio';
  const eventos = [
    {
      id: 'lume-exe', hora: '10:14:07', acao: 'criado', alvo: 'Arquivo', processo: instalador,
      caminho: programa + '\\Lume.exe', antes: ausente, depois: 'Executável v2.4 · 18,4 MiB',
      operacao: 'Remover o executável criado pela sessão'
    },
    {
      id: 'motor-config', hora: '10:14:12', acao: 'alterado', alvo: 'Arquivo', processo: auxiliar,
      caminho: dados + '\\render.ini', antes: 'Pré-imagem de teste · motor=normal', depois: 'Configuração de teste · motor=acelerado',
      operacao: 'Restaurar a pré-imagem de render.ini'
    },
    {
      id: 'perfil-renomeado', hora: '10:14:16', acao: 'renomeado', alvo: 'Arquivo', processo: instalador,
      anterior: dados + '\\perfil-antigo.ini', caminho: dados + '\\perfil-legado.ini',
      antes: 'Perfil de teste v1 · 2 KiB', depois: 'Perfil de teste v1 · 2 KiB',
      operacao: 'Devolver o mesmo arquivo ao nome perfil-antigo.ini'
    },
    {
      id: 'preset-removido', hora: '10:14:18', acao: 'removido', alvo: 'Arquivo', processo: auxiliar,
      caminho: dados + '\\presets\\cinza.json', antes: 'Pré-imagem de teste · preset cinza, 1 KiB', depois: ausente,
      operacao: 'Recriar o preset a partir da pré-imagem'
    },
    {
      id: 'cadastro-privado', hora: '10:14:22', acao: 'criado', alvo: 'Registro', processo: instalador,
      caminho: chave + '\\Migracao24', tipoRegistro: 'Chave', antes: ausente, depois: chaveVazia,
      operacao: 'Remover somente a chave vazia criada pela sessão'
    },
    {
      id: 'preferencia-render', hora: '10:14:24', acao: 'alterado', alvo: 'Registro', processo: auxiliar,
      caminho: chave + '\\Preferencias → RenderThreads', tipoRegistro: 'Valor',
      antes: '[REG_DWORD] 2', depois: '[REG_DWORD] 8',
      operacao: 'Restaurar tipo e dados do valor RenderThreads'
    },
    {
      id: 'cadastro-compartilhado', hora: '10:14:27', acao: 'criado', alvo: 'Registro', processo: instalador,
      caminho: 'HKCU\\Software\\Oficina\\Editores → LumeStudio', tipoRegistro: 'Valor',
      antes: ausente, depois: '[REG_SZ] Lume Studio 2.4',
      operacao: 'Remover somente o valor LumeStudio da chave compartilhada'
    },
    {
      id: 'edicao-posterior', hora: '10:14:29', acao: 'alterado', alvo: 'Arquivo', processo: auxiliar,
      caminho: dados + '\\preferencias.ini', antes: 'Pré-imagem de teste · idioma=pt', depois: 'Configuração do instalador · idioma=en',
      atual: 'Edição posterior de teste · idioma=es', impedimento: 'O arquivo foi editado depois da instalação.',
      operacao: 'Restaurar a pré-imagem de preferencias.ini'
    },
    {
      id: 'chave-em-uso', hora: '10:14:31', acao: 'criado', alvo: 'Registro', processo: instalador,
      caminho: chave + '\\Extensoes', tipoRegistro: 'Chave', antes: ausente, depois: chaveVazia,
      atual: 'Chave com valor Perfil adicionado depois da instalação', impedimento: 'A chave recebeu um valor de fora da sessão.',
      operacao: 'Remover a chave somente se continuar vazia'
    },
    {
      id: 'terceiro', hora: '10:14:34', acao: 'alterado', alvo: 'Registro', processo: 'EditorLocal.exe',
      caminho: 'HKCU\\Software\\Oficina\\Editores → EditorPadrao', tipoRegistro: 'Valor',
      antes: '[REG_SZ] Oficina', depois: '[REG_SZ] Editor Local', impedimento: 'O processo que fez a alteração pertence a outro aplicativo.',
      operacao: 'Restaurar o valor EditorPadrao'
    },
    {
      id: 'autoria-incerta', hora: '10:14:36', acao: 'criado', alvo: 'Arquivo', processo: 'Processo não identificado',
      caminho: dados + '\\fila.tmp', antes: ausente, depois: 'Arquivo de teste · 4 KiB',
      impedimento: 'A autoria do evento não foi confirmada.', operacao: 'Remover o arquivo criado'
    },
    {
      id: 'sem-preimagem', hora: '10:14:39', acao: 'alterado', alvo: 'Arquivo', processo: auxiliar,
      caminho: dados + '\\codec.cfg', antes: semCaptura, depois: 'Configuração de teste · codec=v2',
      impedimento: 'O conteúdo anterior à modificação não foi capturado.', operacao: 'Restaurar o conteúdo anterior de codec.cfg'
    }
  ].map(evento => Object.freeze({ ...evento, horaOpcional: evento.hora }));
  Object.freeze(eventos);

  const peloId = new Map(eventos.map(evento => [evento.id, evento]));
  const estadoAtual = Object.create(null);
  for (const evento of eventos) {
    estadoAtual[evento.caminho] = evento.atual ?? evento.depois;
    if (evento.anterior) estadoAtual[evento.anterior] = ausente;
  }
  // Estes irmãos preexistentes tornam verificável o isolamento por valor na chave compartilhada.
  estadoAtual['HKCU\\Software\\Oficina\\Editores → Oficina'] = '[REG_SZ] Oficina 1.0';
  estadoAtual[chave + '\\Extensoes → Perfil'] = '[REG_SZ] Perfil acrescentado depois';
  Object.freeze(estadoAtual);

  function impedimentoAtual(evento, estado) {
    if (evento.impedimento) return evento.impedimento;
    if (evento.processo !== instalador && evento.processo !== auxiliar) return 'Autoria fora da sessão.';
    if (evento.antes === semCaptura) return 'Estado anterior indisponível.';
    if (estado[evento.caminho] !== evento.depois) return 'O estado atual diverge do final da instalação.';
    if (evento.acao === 'renomeado' && estado[evento.anterior] !== ausente) return 'O nome anterior já está ocupado.';
    if (evento.tipoRegistro === 'Chave' && evento.acao === 'criado') {
      const temFilhos = Object.keys(estado).some(item => estado[item] !== ausente &&
        (item.startsWith(evento.caminho + '\\') || item.startsWith(evento.caminho + ' → ')));
      if (estado[evento.caminho] !== chaveVazia || temFilhos) return 'A chave já contém valores ou subchaves.';
    }
    return '';
  }

  function simular(ids = []) {
    const antes = { ...estadoAtual };
    const depois = { ...estadoAtual };
    const resultados = [];
    for (const id of new Set(ids)) {
      const evento = peloId.get(id);
      if (!evento) {
        resultados.push({ id, aplicado: false, motivo: 'Evento desconhecido.', estadoAntes: '', estadoDepois: '' });
        continue;
      }
      const estadoAntes = depois[evento.caminho];
      const motivo = impedimentoAtual(evento, depois);
      let estadoDepois = estadoAntes;
      if (!motivo) {
        if (evento.acao === 'renomeado') {
          depois[evento.anterior] = evento.antes;
          depois[evento.caminho] = ausente;
          estadoDepois = 'Restaurado em ' + evento.anterior;
        } else {
          estadoDepois = depois[evento.caminho] = evento.antes;
        }
      }
      resultados.push({ id, estadoAntes, estadoDepois, aplicado: !motivo, motivo });
    }
    const aplicados = resultados.filter(resultado => resultado.aplicado).length;
    return { resultados, aplicados, ignorados: resultados.length - aplicados, antes, depois };
  }

  window.EstratoReversao = Object.freeze({ eventos, simular });
})();
