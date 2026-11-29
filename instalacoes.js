(function () {
  'use strict';
  const local =
    ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname) &&
    ['http:', 'https:'].includes(location.protocol);
  let credencial = '';
  if (local) {
    const fragmento = new URLSearchParams(location.hash.slice(1));
    try {
      credencial = sessionStorage.getItem('estrato-chave') || '';
    } catch (_) {}
    if (fragmento.has('chave')) {
      const recebida = fragmento.get('chave');
      if (/^[a-f0-9]{64}$/i.test(recebida)) {
        credencial = recebida;
        try {
          sessionStorage.setItem('estrato-chave', credencial);
        } catch (_) {}
      }
      fragmento.delete('chave');
      const restante = fragmento.toString();
      history.replaceState(
        null,
        '',
        location.pathname + location.search + (restante ? '#' + restante : '')
      );
    }
    if (!/^[a-f0-9]{64}$/i.test(credencial)) credencial = '';
  }
  const chave = 'estrato.sessoes.demo.v2';
  const acoes = { criado: 'Criado', alterado: 'Alterado', renomeado: 'Renomeado', removido: 'Excluído' };
  const base = {
    id: 'demo-amostra',
    nome: 'Instalação do Lume Studio',
    inicio: '2026-11-26T14:00:00Z',
    fim: '2026-11-26T14:01:00Z'
  };
  const I = () => window.EstratoReversao?.eventos || [];
  let salvas = [],
    memoria = false;
  try {
    const lista = JSON.parse(localStorage.getItem(chave) || '[]');
    if (Array.isArray(lista))
      salvas = lista.filter((s) => s.id && s.nome && Number.isFinite(Date.parse(s.inicio)));
  } catch (_) {
    memoria = true;
  }
  if (!salvas.some((s) => s.id === base.id)) salvas.push({ ...base });
  function salvar() {
    try {
      localStorage.setItem(chave, JSON.stringify(salvas));
    } catch (_) {
      memoria = true;
    }
  }
  const dt = new Intl.DateTimeFormat('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    year: '2-digit',
    hour: '2-digit',
    minute: '2-digit'
  });
  const hh = new Intl.DateTimeFormat('pt-BR', { hour: '2-digit', minute: '2-digit', second: '2-digit' });
  function hora(t, f = dt) {
    const v = new Date(t);
    return Number.isFinite(v.getTime()) ? f.format(v) : '—';
  }
  let dialog,
    revDialog,
    modo = credencial ? 'real' : 'demo',
    tela = '',
    estado = null,
    conectado = false,
    escolhido = false,
    rodando = false,
    consulta = 0,
    timer = 0;
  let seletor = '',
    rel = null,
    offset = 0,
    mensagem = '',
    fingerprint = '',
    emConsulta = false,
    refazer = false;
  const $ = (s) => dialog.querySelector(s);
  const R = (s) => revDialog.querySelector(s);
  function criar(tag, cls, txt) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (txt !== undefined) e.textContent = String(txt);
    return e;
  }
  function tx(no, texto) {
    if (no.textContent !== texto) no.textContent = texto;
  }
  function iniciarRevisao() {
    consulta++;
    fingerprint = '';
  }
  function limpar() {
    rel = null;
    offset = 0;
    fingerprint = '';
  }
  function salvarEstado(info) {
    if (!info || info.versao !== 1 || !Array.isArray(info.sessoes) || typeof info.token !== 'string')
      throw Error('Coletor local indisponível.');
    estado = info;
    conectado = true;
  }
  async function api(url, options = {}) {
    if (!local || !credencial) throw Error('Abra o painel pelo ícone do DatFrag na bandeja.');
    const r = await fetch(url, {
      cache: 'no-store',
      credentials: 'same-origin',
      signal: AbortSignal.timeout(6500),
      ...options,
      headers: { ...options.headers, 'X-Estrato-Token': credencial }
    });
    if (r.status === 401) {
      credencial = '';
      try {
        sessionStorage.removeItem('estrato-chave');
      } catch (_) {}
      conectado = false;
      estado = null;
      modo = 'demo';
      seletor = '';
      limpar();
      mensagem = 'A conexão local expirou. Reabra o painel pela bandeja do Windows.';
      throw Error(mensagem);
    }
    let data;
    try {
      data = await r.json();
    } catch (_) {
      throw Error('O endereço aberto não respondeu como coletor do DatFrag.');
    }
    if (!r.ok) throw Error(data.erro || 'O coletor retornou um erro.');
    return data;
  }
  function qtd(s) {
    return s.fim
      ? Math.min(s.quantidade ?? I().length, I().length)
      : Math.min(I().length, Math.max(1, Math.floor((Date.now() - Date.parse(s.inicio)) / 1400) + 1));
  }
  function demoEventos(s) {
    return I()
      .slice(0, qtd(s))
      .map((e, i) => ({ ...e, hora: new Date(Date.parse(s.inicio) + i * 1400).toISOString() }));
  }
  function atuais() {
    return modo === 'real' ? estado?.sessoes || [] : salvas;
  }
  function ativa() {
    return modo === 'real' ? (estado?.ativa ? estado.sessao : null) : salvas.find((s) => !s.fim);
  }
  function selecionada() {
    return atuais().find((s) => s.id === seletor);
  }
  function emAndamento(s) {
    return modo === 'real' ? Boolean(s.ativa) : !s.fim;
  }
  function escolherSessao() {
    const ss = atuais();
    if (!ss.some((s) => s.id === seletor)) {
      seletor = ativa()?.id || ss[0]?.id || '';
      limpar();
    }
    const campo = $('#ei-sessoes');
    const key = JSON.stringify(ss.map((s) => [s.id, s.nome, s.fim, s.ativa]));
    if (campo.dataset.key !== key) {
      campo.replaceChildren(
        ...ss.map((s) => {
          const sufixo = emAndamento(s)
            ? ' · em andamento'
            : s.fim
              ? ''
              : ' · encerramento desconhecido';
          const o = criar('option', '', s.nome + ' · ' + hora(s.inicio) + sufixo);
          o.value = s.id;
          return o;
        })
      );
      campo.dataset.key = key;
    }
    campo.value = seletor;
    return selecionada();
  }
  function normalizarTexto(x) {
    if (x === undefined || x === null) return '—';
    return typeof x === 'string' ? x : JSON.stringify(x);
  }
  function desenharRelatorio() {
    const s = escolherSessao();
    $('#ei-historico').hidden = !s;
    $('#ei-sem-sessao').hidden = Boolean(s);
    if (!s) return;
    const real = modo === 'real';
    const eventos = real ? rel?.eventos || [] : demoEventos(s);
    const total = real ? Number(rel?.total ?? s.contagem ?? 0) : eventos.length;
    tx(
      $('#ei-periodo'),
      hora(s.inicio) +
        ' → ' +
        (emAndamento(s) ? 'Em andamento' : s.fim ? hora(s.fim) : 'Encerramento desconhecido')
    );
    tx($('#ei-contagem'), total + ' eventos');
    $('#ei-revisar').hidden = real || !s.fim;
    tx(
      $('#ei-revisar'),
      s.revertidos?.length
        ? 'Revisar reversão · ' + s.revertidos.length + ' revertidos'
        : 'Revisar reversão'
    );
    tx(
      $('#ei-aviso-rel'),
      real
        ? 'O coletor registra operações de arquivo e atividade simultânea de outros aplicativos. Autoria, conteúdo anterior e alterações do Registro não são capturados. Esta sessão permite consulta.'
        : 'A simulação identifica o instalador e seus processos filhos. As evidências de autoria, os estados anteriores e os conflitos aparecem na revisão.'
    );
    const detalhes = real ? rel?.sessao || s : null;
    const obs = real ? [...(detalhes.avisos || [])] : [];
    if (real && Number(detalhes.perdidos) > 0)
      obs.unshift('Foram sinalizadas perdas de eventos. O intervalo tem cobertura incompleta.');
    if (real && detalhes.cobertura?.length) obs.push('Cobertura · ' + detalhes.cobertura.join(' · '));
    tx($('#ei-cobertura'), obs.join(' '));
    $('#ei-cobertura').hidden = !obs.length;
    const key = JSON.stringify([s.id, modo, total, offset, eventos, s.revertidos]);
    if (fingerprint === key) return;
    fingerprint = key;
    const resumo = { criado: 0, alterado: 0, removido: 0, renomeado: 0 };
    if (real && s.resumo) Object.assign(resumo, s.resumo);
    else
      eventos.forEach((e) => {
        if (e.acao in resumo) resumo[e.acao]++;
      });
    $('#ei-totais').replaceChildren(
      ...[
        ['criado', 'Criados'],
        ['alterado', 'Alterados'],
        ['renomeado', 'Renomeados'],
        ['removido', 'Excluídos']
      ].map(([k, v]) => {
        const d = criar('div');
        d.append(
          criar('span', 'ei-marca ei-' + k),
          criar('span', '', v),
          criar('strong', '', real && !s.resumo ? '—' : resumo[k])
        );
        return d;
      })
    );
    $('#ei-linhas').replaceChildren(
      ...eventos.map((e) => {
        const tr = criar('tr'),
          tipo = criar('td'),
          c = criar('td', 'ei-caminho');
        tipo.append(
          criar('span', 'ei-tipo ei-' + (e.acao in acoes ? e.acao : ''), acoes[e.acao] || 'Observado')
        );
        c.append(criar('span', '', e.caminho));
        if (e.anterior) c.append(criar('small', '', 'Anterior · ' + e.anterior));
        if (!real)
          c.append(
            criar('small', '', (e.alvo || 'Arquivo') + ' · ' + (e.processo || 'Autoria desconhecida'))
          );
        tr.append(criar('td', 'ei-hora', hora(e.hora, hh)), tipo, c);
        return tr;
      })
    );
    $('#ei-sem-eventos').hidden = eventos.length > 0;
    tx($('#ei-sem-eventos'), real && !rel ? 'Carregando eventos…' : 'Nenhum evento registrado.');
    $('#ei-pagina').hidden = !real || total <= 50;
    tx($('#ei-intervalo'), offset + 1 + '–' + (offset + eventos.length) + ' de ' + total);
    $('#ei-ant').disabled = !offset;
    $('#ei-prox').disabled = rel?.proximo == null;
  }
  function desenhar() {
    if (!tela) return;
    const bandeja = tela === 'bandeja';
    $('#ei-inst').hidden = bandeja;
    $('#ei-tray').hidden = !bandeja;
    tx($('#ei-title'), bandeja ? 'Bandeja do sistema' : 'Instalações');
    tx(
      $('#ei-sub'),
      bandeja ? 'Utilitário do Windows' : 'Acompanhe cada sessão e revise as alterações observadas.'
    );
    $('#ei-tray-on').hidden = !conectado;
    $('#ei-tray-off').hidden = conectado;
    if (bandeja) {
      tx(
        $('#ei-tray-status'),
        estado?.ativa ? 'Sessão em andamento · ' + estado.sessao.nome : 'Coletor local disponível'
      );
      return;
    }
    const real = modo === 'real',
      a = ativa();
    $('#ei-demo').setAttribute('aria-pressed', String(!real));
    $('#ei-real').setAttribute('aria-pressed', String(real));
    $('#ei-controle').hidden = real && !conectado;
    $('#ei-abrir-assistente').hidden = !conectado;
    $('#ei-abrir-manualmente').hidden = conectado;
    $('#ei-titulo-observacao').textContent = real ? 'Observar os arquivos do disco' : 'Sessão demonstrativa';
    $('#ei-off').hidden = !real || conectado;
    $('#ei-relatorios').hidden = real && !estado;
    $('#ei-nome').disabled = Boolean(a) || rodando;
    $('#ei-acao').disabled = rodando || (real && !conectado);
    $('#ei-acao').classList.toggle('ei-parar', Boolean(a));
    $('#ei-status').classList.toggle('ei-ativo', Boolean(a));
    tx(
      $('#ei-acao'),
      rodando
        ? 'Aguarde…'
        : a
          ? 'Encerrar sessão'
          : real
            ? 'Iniciar coleta real'
            : 'Iniciar demonstração'
    );
    tx($('#ei-status'), a ? 'Em andamento · ' + a.nome : real ? 'Coletor local' : 'Dados simulados');
    tx(
      $('#ei-coleta'),
      real
        ? 'Até o encerramento, o coletor registra nomes, caminhos, horários e operações nos discos locais fixos acessíveis. Os relatórios ficam neste computador.'
        : 'A demonstração reproduz alterações de arquivo e Registro de um instalador fictício. A simulação funciona sem acessar o disco ou o Registro.'
    );
    const avisosPainel = mensagem ? [mensagem] : [];
    if (real && Array.isArray(estado?.avisos)) avisosPainel.push(...estado.avisos);
    if (!real && memoria) avisosPainel.push('O navegador permite guardar esta simulação somente nesta janela.');
    tx($('#ei-aviso'), avisosPainel.join(' '));
    $('#ei-aviso').hidden = !$('#ei-aviso').textContent;
    desenharRelatorio();
  }
  async function atualizar() {
    const demonstracaoSelecionada = modo === 'demo' && escolhido && tela === 'instalacoes';
    if (!local || !credencial || !dialog.open || !tela || demonstracaoSelecionada) {
      desenhar();
      return;
    }
    if (emConsulta || rodando) {
      refazer = true;
      return;
    }
    emConsulta = true;
    const v = consulta;
    try {
      const info = await api('/api/status');
      if (v !== consulta) return;
      salvarEstado(info);
      if (!escolhido) {
        modo = 'real';
        if (!seletor) limpar();
      }
      if (modo === 'real' && tela === 'instalacoes') {
        const s = escolherSessao();
        if (
          s &&
          (!rel ||
            rel.sessao.id !== s.id ||
            rel.offset !== offset ||
            s.ativa ||
            Boolean(rel.sessao.ativa) !== Boolean(s.ativa))
        ) {
          const dados = await api(
            '/api/relatorio?id=' + encodeURIComponent(s.id) + '&offset=' + offset + '&limite=50'
          );
          if (v !== consulta) return;
          if (!Array.isArray(dados.eventos)) throw Error('Relatório inválido.');
          rel = dados;
        }
      }
      if (mensagem.startsWith('Não foi possível atualizar o coletor.')) mensagem = '';
    } catch (e) {
      if (v === consulta) {
        conectado = false;
        if (estado || modo === 'real') mensagem = 'Não foi possível atualizar o coletor. ' + e.message;
      }
    } finally {
      emConsulta = false;
      if (v === consulta) desenhar();
      if (refazer && !rodando && dialog.open) {
        refazer = false;
        void atualizar();
      }
    }
  }
  async function alternar() {
    if (rodando) return;
    const a = ativa(),
      nome =
        $('#ei-nome').value.trim() || (modo === 'real' ? 'Instalação local' : 'Instalação simulada');
    mensagem = '';
    if (modo === 'demo') {
      if (a) {
        a.quantidade = qtd(a);
        a.fim = new Date().toISOString();
      } else {
        const s = { id: 'demo-' + Date.now(), nome, inicio: new Date().toISOString(), fim: null };
        salvas.unshift(s);
        seletor = s.id;
      }
      salvar();
      limpar();
      desenhar();
      return;
    }
    if (!estado || !conectado) return;
    rodando = true;
    iniciarRevisao();
    desenhar();
    try {
      const info = await api(a ? '/api/encerrar' : '/api/iniciar', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Estrato-Token': estado.token },
        body: JSON.stringify(a ? {} : { nome })
      });
      salvarEstado(info);
      seletor = a?.id || estado.sessao?.id || '';
      limpar();
    } catch (e) {
      mensagem = 'Não foi possível confirmar a operação. ' + e.message;
    } finally {
      rodando = false;
      desenhar();
      await atualizar();
    }
  }
  function abrir(n) {
    tela = n;
    mensagem = '';
    iniciarRevisao();
    desenhar();
    if (!dialog.open) dialog.showModal();
    clearInterval(timer);
    void atualizar();
    timer = setInterval(() => {
      if (document.hidden || !dialog.open) return;
      if (modo === 'demo' && tela === 'instalacoes') {
        if (ativa()) desenhar();
      } else void atualizar();
    }, 2000);
  }
  function fonte(n) {
    if (rodando) return;
    escolhido = true;
    modo = n;
    seletor = '';
    mensagem = '';
    iniciarRevisao();
    limpar();
    desenhar();
    if (n === 'real') void atualizar();
  }

  let sessaoRev = null;
  function escolherItens() {
    return [...revDialog.querySelectorAll('input[data-evento]:checked:not(:disabled)')].map(
      (no) => no.dataset.evento
    );
  }
  function atualizarEscolha() {
    const n = escolherItens().length;
    tx(R('#er-aplicar'), 'Simular reversão de ' + n + (n === 1 ? ' item' : ' itens'));
    R('#er-aplicar').disabled = !n;
  }
  function pintarRevisao() {
    const s = sessaoRev;
    if (!s?.fim) return;
    const ev = demoEventos(s),
      feitos = new Set(s.revertidos || []);
    tx(R('#er-sessao'), s.nome + ' · ' + hora(s.inicio));
    const cards = ev.map((e) => {
      const ok = feitos.has(e.id);
      const bloqueio = e.impedimento;
      const item = criar('article', 'ei-item' + (ok || bloqueio ? ' ei-inativo' : ''));
      const head = criar('label', 'ei-check');
      const caixa = criar('input');
      caixa.type = 'checkbox';
      caixa.dataset.evento = e.id;
      caixa.disabled = ok || Boolean(bloqueio);
      caixa.checked = !caixa.disabled;
      caixa.addEventListener('change', atualizarEscolha);
      const titulo = criar('span', '');
      titulo.append(
        criar('strong', '', e.operacao || 'Reverter alteração'),
        criar('small', '', e.caminho)
      );
      head.append(caixa, titulo);
      item.append(head);
      const badge = criar('div', 'ei-chips');
      badge.append(
        criar('span', 'ei-tipo', e.tipoRegistro ? 'Registro · ' + e.tipoRegistro : e.alvo || 'Arquivo'),
        criar('span', 'ei-tipo', e.processo || 'Autoria desconhecida')
      );
      item.append(badge);
      const estado = criar(
        'p',
        'ei-rev-status',
        ok ? 'Revertido nesta simulação' : bloqueio ? 'Bloqueado · ' + bloqueio : 'Elegível'
      );
      item.append(estado);
      const detalhe = criar('details', 'ei-detalhes');
      detalhe.append(criar('summary', '', 'Estados e evidências'));
      const dl = criar('dl');
      const lista = [
        ['Antes da instalação', e.antes],
        ['Depois da instalação', e.depois]
      ];
      if (e.anterior) lista.push(['Caminho anterior', e.anterior]);
      if (e.atual !== undefined) lista.push(['Atual', e.atual]);
      if (ok && s.resultados?.[e.id]) {
        const res = s.resultados[e.id];
        lista.push(['Antes da reversão', res.estadoAntes], ['Após a reversão', res.estadoDepois]);
      }
      for (const [label, valor] of lista) {
        dl.append(criar('dt', '', label), criar('dd', '', normalizarTexto(valor)));
      }
      detalhe.append(dl);
      item.append(detalhe);
      return item;
    });
    R('#er-itens').replaceChildren(...cards);
    tx(
      R('#er-resumo'),
      feitos.size
        ? feitos.size +
            (feitos.size === 1 ? ' item revertido' : ' itens revertidos') +
            ' · Trilha de eventos preservada'
        : ev.length + ' eventos na sessão'
    );
    atualizarEscolha();
  }
  function revisar() {
    const s = selecionada();
    if (modo !== 'demo' || !s?.fim) return;
    sessaoRev = s;
    pintarRevisao();
    if (!revDialog.open) revDialog.showModal();
  }
  function simular() {
    const s = sessaoRev;
    if (!s?.fim || modo !== 'demo' || !window.EstratoReversao?.simular) return;
    const feitos = new Set(s.revertidos || []),
      ids = new Set(escolherItens());
    const permitidos = demoEventos(s)
      .filter((e) => ids.has(e.id) && !e.impedimento && !feitos.has(e.id))
      .map((e) => e.id);
    if (!permitidos.length) return;
    const r = window.EstratoReversao.simular(permitidos);
    s.resultados = s.resultados || {};
    for (const item of r.resultados || [])
      if (item.aplicado && permitidos.includes(item.id)) {
        feitos.add(item.id);
        s.resultados[item.id] = item;
      }
    s.revertidos = [...feitos];
    salvar();
    pintarRevisao();
    desenhar();
  }
  function clicarFora(dlg, e) {
    if (e.target !== dlg) return;
    const b = dlg.getBoundingClientRect();
    if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom)
      dlg.close();
  }
  function inicializar() {
    if (document.getElementById('estrato-instalacoes')) return;
    const estilo = criar('style');
    estilo.textContent = css;
    document.head.append(estilo);
    dialog = criar('dialog', 'ei-dialog');
    dialog.id = 'estrato-instalacoes';
    dialog.setAttribute('aria-labelledby', 'ei-title');
    dialog.innerHTML = estrutura;
    revDialog = criar('dialog', 'ei-dialog');
    revDialog.id = 'estrato-revisao';
    revDialog.setAttribute('aria-labelledby', 'er-title');
    revDialog.innerHTML = revisao;
    document.body.append(dialog, revDialog);
    document.getElementById('nav-installs')?.addEventListener('click', () => abrir('instalacoes'));
    document.getElementById('nav-tray')?.addEventListener('click', () => abrir('bandeja'));
    $('#ei-real').addEventListener('click', () => fonte('real'));
    $('#ei-abrir-assistente').addEventListener('click', async () => {
      const button = $('#ei-abrir-assistente');
      button.disabled = true;
      try {
        await api('/api/assistente', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' });
        mensagem = 'Assistente solicitado. Confirme a elevação do Windows para abrir a sessão.';
      } catch (error) {
        mensagem = error.message;
      } finally {
        button.disabled = false;
        desenhar();
      }
    });
    $('#ei-demo').addEventListener('click', () => fonte('demo'));
    $('#ei-revisar').addEventListener('click', revisar);
    R('#er-aplicar').addEventListener('click', simular);
    R('#er-fechar').addEventListener('click', () => revDialog.close());
    $('#ei-fechar').addEventListener('click', () => dialog.close());
    $('#ei-form').addEventListener('submit', (e) => {
      e.preventDefault();
      void alternar();
    });
    $('#ei-sessoes').addEventListener('change', (e) => {
      seletor = e.target.value;
      limpar();
      iniciarRevisao();
      desenhar();
      if (modo === 'real') void atualizar();
    });
    $('#ei-ant').addEventListener('click', () => {
      offset = Math.max(0, offset - 50);
      rel = null;
      iniciarRevisao();
      desenhar();
      void atualizar();
    });
    $('#ei-prox').addEventListener('click', () => {
      if (rel?.proximo == null) return;
      offset = Number(rel.proximo);
      rel = null;
      iniciarRevisao();
      desenhar();
      void atualizar();
    });
    $('#ei-tentar').addEventListener('click', () => {
      if (!local || !credencial)
        mensagem = 'Abra o painel pelo ícone iniciado por Iniciar DatFrag.cmd para conectar ao coletor.';
      void atualizar();
    });
    $('#ei-ver').addEventListener('click', () => {
      if (conectado) fonte('real');
      abrir('instalacoes');
    });
    dialog.addEventListener('click', (e) => clicarFora(dialog, e));
    revDialog.addEventListener('click', (e) => clicarFora(revDialog, e));
    dialog.addEventListener('close', () => {
      clearInterval(timer);
      tela = '';
      consulta++;
      refazer = false;
    });
    const painelInicial = new URLSearchParams(location.search).get('painel');
    if (painelInicial === 'reversao') {
      escolhido = true;
      modo = 'demo';
      seletor = base.id;
      abrir('instalacoes');
      revisar();
    } else if (painelInicial === 'instalacoes') {
      abrir('instalacoes');
    }
  }

  const estrutura = `<header class="ei-head"><div><h2 id="ei-title">Instalações</h2><p id="ei-sub"></p></div><button id="ei-fechar" class="ei-fechar" type="button" aria-label="Fechar painel" autofocus>×</button></header>
<div class="ei-body"><div id="ei-inst">
<section class="ei-box"><h3>Instalar ou desfazer um programa</h3><p>Escolha o instalador e siga as telas dele. O DatFrag registra o antes e o depois dos arquivos e do Registro. Se a instalação falhar ou o programa der problema depois, reabra a sessão para revisar as mudanças, limpar os itens confirmados ou acessar a desinstalação do Windows.</p><button id="ei-abrir-assistente" type="button" class="ei-primaria" hidden>Abrir assistente do Windows</button><p id="ei-abrir-manualmente">Na bandeja, escolha <strong>Instalar ou desfazer um programa</strong>. Você também pode abrir <strong>Instalacao monitorada.cmd</strong> na pasta do DatFrag.</p><p><a href="qa-7zip.html">Ver o raio-X do 7-Zip no Windows Sandbox</a></p></section>
<div class="ei-modos" aria-label="Fonte dos dados"><button id="ei-real" type="button">Neste computador</button><button id="ei-demo" type="button">Demonstração</button></div>
<section id="ei-off" class="ei-box" hidden><h3>Conectar o coletor local</h3><p>Na pasta do aplicativo, execute <strong>Iniciar DatFrag.cmd</strong>. Abra o painel pelo ícone do DatFrag na bandeja do Windows.</p><button id="ei-tentar" type="button" class="ei-btn">Verificar conexão</button></section>
<section id="ei-controle" class="ei-box"><div class="ei-flex"><h3 id="ei-titulo-observacao">Sessão demonstrativa</h3><span id="ei-status" class="ei-status"></span></div><p id="ei-coleta"></p>
<form id="ei-form"><label>Nome da instalação<input id="ei-nome" type="text" maxlength="80" placeholder="Ex.: Editor de áudio" autocomplete="off"></label><button class="ei-primaria" id="ei-acao" type="submit">Iniciar demonstração</button></form></section>
<p id="ei-aviso" class="ei-alerta" role="status" hidden></p>
<section id="ei-relatorios"><h3 class="ei-tit-rel">Relatórios de sessões</h3><p id="ei-sem-sessao" class="ei-nota">Inicie uma sessão para ver as alterações aqui.</p>
<div id="ei-historico"><label class="ei-label">Sessão<select id="ei-sessoes"></select></label><div class="ei-flex ei-periodo"><span id="ei-periodo"></span><b id="ei-contagem"></b></div><div id="ei-totais"></div>
<p id="ei-aviso-rel" class="ei-nota"></p><p id="ei-cobertura" class="ei-nota"></p><button id="ei-revisar" class="ei-btn ei-review" type="button">Revisar reversão</button>
<div class="ei-lista"><table><thead><tr><th>Hora</th><th>Operação</th><th>Caminho observado</th></tr></thead><tbody id="ei-linhas"></tbody></table><p id="ei-sem-eventos" class="ei-nota"></p></div><div id="ei-pagina" class="ei-flex" hidden><span id="ei-intervalo"></span><button id="ei-ant" class="ei-btn" type="button">Anterior</button><button id="ei-prox" class="ei-btn" type="button">Próxima</button></div></div></section></div>
<div id="ei-tray" hidden><div id="ei-tray-on" class="ei-box" hidden><h3>Coletor em segundo plano</h3><p id="ei-tray-status"></p><p>Você pode fechar a aba. O ícone e a coleta ativa continuam na bandeja. Dê dois cliques no ícone ou escolha <strong>Discos e fotografias diárias…</strong> no menu para voltar.</p></div>
<div id="ei-tray-off" class="ei-box"><h3>Abrir na bandeja do Windows</h3><p>Na pasta do aplicativo, execute <strong>Iniciar DatFrag.cmd</strong>. O ícone aparece na área de notificação. Se estiver agrupado, abra os ícones ocultos ao lado do relógio.</p><p>Dê dois cliques no ícone para abrir o painel. Depois, você pode fechar a aba e manter o coletor em segundo plano.</p></div><button id="ei-ver" type="button" class="ei-primaria">Ver instalações</button></div></div>`;
  const revisao = `<header class="ei-head"><div><h2 id="er-title">Revisar reversão</h2><p id="er-sessao"></p></div><button id="er-fechar" type="button" class="ei-fechar" aria-label="Voltar ao relatório" autofocus>×</button></header>
<div class="ei-body"><div class="ei-box"><div class="ei-flex"><h3>Mudanças da sessão</h3><span class="ei-status">Simulação</span></div><p>Revise os arquivos e os valores do Registro atribuídos ao instalador. Mudanças posteriores e itens de terceiros permanecem protegidos. Cada item mostra o estado anterior e o registrado após a instalação.</p></div><div class="ei-flex ei-bar"><b id="er-resumo" role="status"></b><button class="ei-primaria" id="er-aplicar" type="button">Simular reversão</button></div><div id="er-itens"></div></div>`;
  const css = `
.ei-dialog{--line:#d5dfe6;--ink:#101820;--muted:#485968;width:min(720px,calc(100vw - 28px));max-width:calc(100vw - 28px);max-height:min(88vh,860px);padding:0;border:1px solid #cbd6df;border-radius:15px;margin:auto;background:#f4f7f9;color:var(--ink);box-shadow:0 24px 90px #17231945;overflow:auto;font:inherit;text-align:left;scrollbar-gutter:stable}
.ei-dialog::backdrop{background:#14221b72;backdrop-filter:blur(2px)}
.ei-dialog [hidden]{display:none!important}.ei-dialog *{box-sizing:border-box}.ei-dialog h2,.ei-dialog h3,.ei-dialog p{margin:0}.ei-dialog button,.ei-dialog input,.ei-dialog select{font:inherit}.ei-dialog button{cursor:pointer}.ei-dialog button:disabled{opacity:.53;cursor:default}
.ei-dialog :is(button,input,select,summary):focus-visible{outline:2px solid #9d6043;outline-offset:2px}
.ei-dialog .ei-head{position:sticky;z-index:3;top:0;display:flex;justify-content:space-between;align-items:flex-start;padding:23px 25px 17px;border-bottom:1px solid var(--line);background:#f4f7f9}
.ei-dialog .ei-head h2{font-size:25px;line-height:1.2;letter-spacing:-.055em;font-weight:700}.ei-dialog .ei-head p,.ei-dialog .ei-box p{font-size:13px;line-height:1.5;color:var(--muted);margin-top:5px}
.ei-dialog .ei-fechar{border:1px solid var(--line);background:#fff;color:var(--ink);border-radius:8px;font-size:22px;line-height:26px;width:31px;height:31px;display:grid;place-items:center}
.ei-dialog .ei-body{padding:18px 25px 25px}
.ei-dialog .ei-modos{display:inline-flex;gap:2px;padding:3px;border:1px solid var(--line);border-radius:8px;background:#eef1ea;margin-bottom:14px}
.ei-dialog .ei-modos button{background:transparent;padding:6px 12px;border:0;border-radius:5px;font-size:12px;font-weight:600;color:#59655a}.ei-dialog .ei-modos [aria-pressed=true]{background:#fff;box-shadow:0 1px 3px #18291b28;color:#24332a}
.ei-dialog .ei-box{border:1px solid var(--line);padding:15px 17px;background:#fff;border-radius:10px}.ei-dialog h3{font-size:16px;font-weight:650;letter-spacing:-.03em}.ei-dialog .ei-flex{display:flex;justify-content:space-between;align-items:center;gap:9px;flex-wrap:wrap}
.ei-dialog .ei-status{border-radius:12px;background:#eef0e8;padding:4px 9px;font-size:11px;color:#536058;overflow-wrap:anywhere}.ei-dialog .ei-ativo{color:#26664b;background:#e2eee5}
#ei-form{display:flex;gap:10px;align-items:end;margin-top:13px}#ei-form label{flex:1;min-width:0}#ei-form label,.ei-dialog .ei-label{display:flex;flex-direction:column;gap:5px;font-size:11px;font-weight:650;color:#515c54}
#ei-form input,#ei-sessoes{border:1px solid #cdd3c8;border-radius:6px;background:#fff;line-height:1.3;color:#28362c;padding:8px 10px;width:100%;min-height:35px;font-size:13px;font-weight:500}
.ei-dialog .ei-primaria,.ei-dialog .ei-btn{border-radius:6px;font-weight:650;font-size:12px;min-height:35px;padding:7px 12px;border:1px solid #101820;background:#101820;color:#fff}
.ei-dialog .ei-primaria:hover{background:#24414a}.ei-dialog .ei-parar{color:#853d2b;background:#faebe4;border-color:#dcb8a7}.ei-dialog .ei-btn{background:#fff;color:#354637;border-color:#cbd2c6}.ei-dialog .ei-review{color:#284e36;background:#e8eee3;border-color:#b9c8b9}
#ei-tentar,#ei-ver,#ei-revisar{margin-top:10px}.ei-dialog .ei-tit-rel{margin:18px 0 9px}.ei-dialog .ei-periodo{font-size:11px;color:#59655d;margin:8px 0 11px}
#ei-totais{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:6px}#ei-totais>div{background:#fff;border:1px solid var(--line);border-radius:7px;display:grid;grid-template-columns:7px 1fr;align-items:center;gap:4px;padding:8px 9px;font-size:11px}#ei-totais strong{grid-column:1/-1;font-size:18px;font-variant-numeric:tabular-nums;font-weight:650}
.ei-dialog .ei-marca{width:6px;height:6px;border-radius:50%;background:var(--tipo)}.ei-criado{--tipo:#43775e;--tint:#e6f0e8}.ei-alterado{--tipo:#96542e;--tint:#f8ebe0}.ei-removido{--tipo:#964e4b;--tint:#f7e7e6}.ei-renomeado{--tipo:#555e86;--tint:#eaeaf3}
.ei-dialog .ei-nota,.ei-dialog .ei-alerta{font-size:11px;color:#57655b;line-height:1.5;margin-top:8px}.ei-dialog .ei-alerta{padding:8px 11px;color:#754922;background:#fbf0dc;border-radius:6px}
.ei-dialog .ei-lista{border:1px solid var(--line);border-radius:8px;overflow:auto;background:white;margin-top:11px;max-height:301px}.ei-dialog .ei-lista table{width:100%;border-collapse:collapse;border:0;min-width:0;table-layout:auto;line-height:1.35}
.ei-dialog .ei-lista :is(th,td){border:0;border-bottom:1px solid #e6e9e1;padding:7px 8px;vertical-align:top;text-align:left;height:auto;white-space:normal;font-size:11px}
.ei-dialog .ei-lista th{position:sticky;top:0;z-index:1;background:#edf3f6;color:#48574b;font-size:10px}.ei-dialog .ei-lista tr:last-child td{border:0}.ei-dialog .ei-hora{width:65px;font-variant-numeric:tabular-nums;color:#57635a}
.ei-dialog .ei-tipo{display:inline-block;background:var(--tint,#edf1e9);color:var(--tipo,#425343);border-radius:4px;padding:2px 5px;font-size:10px;white-space:nowrap}
.ei-dialog .ei-caminho{overflow-wrap:anywhere;font-family:Consolas,monospace}.ei-dialog .ei-caminho small{display:block;color:#606d63;font:10px/1.5 system-ui}
#ei-pagina{margin-top:7px;font-size:11px}.ei-dialog .ei-bar{position:sticky;top:74px;z-index:2;padding:12px 0;background:#f4f7f9;font-size:12px}
#er-itens{display:grid;gap:7px}.ei-dialog .ei-item{padding:12px;border:1px solid var(--line);border-radius:9px;background:#fff}.ei-dialog .ei-inativo{background:#f0f2ec}
.ei-dialog .ei-check{display:flex;align-items:flex-start;gap:9px;cursor:pointer}.ei-dialog .ei-check input{margin:2px 0;accent-color:#087568;flex-shrink:0;width:15px;height:15px}
.ei-dialog .ei-check strong{display:block;font-size:13px}.ei-dialog .ei-check small{display:block;font:11px/1.4 Consolas,monospace;overflow-wrap:anywhere}
.ei-dialog .ei-chips{display:flex;gap:5px;margin:6px 0 0 24px;flex-wrap:wrap}.ei-dialog .ei-rev-status,.ei-dialog .ei-detalhes{margin:5px 0 0 24px;font-size:11px;line-height:1.4;color:#415a48}
.ei-dialog .ei-inativo .ei-rev-status{color:#805738}.ei-dialog .ei-detalhes summary{cursor:pointer;color:#55645a}.ei-dialog .ei-detalhes dl{display:grid;grid-template-columns:minmax(95px,27%) 1fr;gap:3px 6px;margin:7px 0}.ei-dialog .ei-detalhes dt{font-weight:600}.ei-dialog .ei-detalhes dd{margin:0;overflow-wrap:anywhere}
@media(max-width:530px){.ei-dialog .ei-head{padding:15px 13px 11px}.ei-dialog .ei-body{padding:12px 13px}.ei-dialog .ei-box{padding:12px}#ei-form{flex-wrap:wrap}#ei-form label{flex-basis:100%}#ei-totais{grid-template-columns:repeat(2,minmax(0,1fr))}.ei-dialog .ei-lista :is(th,td){padding:6px 4px}.ei-dialog .ei-bar{top:64px}}`;
  if (document.readyState === 'loading')
    document.addEventListener('DOMContentLoaded', inicializar, { once: true });
  else inicializar();
})();
