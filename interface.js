/* mapa-blocos.js */
/* Treemap local. Os retângulos incluem o próprio relevo e não recebem área mínima. */
(function (raiz) {
  'use strict';

  const numero = new Intl.NumberFormat('pt-BR', { maximumFractionDigits: 1 });
  const percentual = new Intl.NumberFormat('pt-BR', { style: 'percent', maximumFractionDigits: 1 });
  const finito = valor => typeof valor === 'number' && Number.isFinite(valor);
  const limitar = valor => Math.max(0, Math.min(1, valor));

  function bytes(valor) {
    const unidades = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
    if (!finito(valor) || valor === 0) return '0 B';
    const escala = Math.max(0, Math.min(unidades.length - 1, Math.floor(Math.log2(Math.abs(valor)) / 10)));
    return numero.format(valor / Math.pow(1024, escala)) + ' ' + unidades[escala];
  }

  function calcular(lista, largura, altura, modo = 'tamanho') {
    if (!finito(largura) || !finito(altura) || largura <= 0 || altura <= 0) return [];
    const pesos = new Map();
    for (const item of lista || []) {
      if (!item || item.id === undefined || item.id === null) continue;
      const valor = modo === 'variacao' ? item.delta : item.bytes;
      const peso = modo === 'variacao' ? Math.abs(valor) : valor;
      const id = String(item.id);
      if (finito(valor) && peso > 0) pesos.set(id, { id, item, peso });
      else pesos.delete(id);
    }
    const blocos = Array.from(pesos.values()).sort((a, b) => b.peso - a.peso || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    if (!blocos.length) return blocos;
    const maior = blocos[0].peso;
    const relativo = blocos.reduce((soma, bloco) => soma + bloco.peso / maior, 0);
    for (const bloco of blocos) {
      bloco.parcela = (bloco.peso / maior) / relativo;
      bloco.area = bloco.parcela * largura * altura;
    }

    let x = 0, y = 0, w = largura, h = altura, inicio = 0;
    while (inicio < blocos.length) {
      const lado = Math.min(w, h);
      let fim = inicio + 1;
      let soma = blocos[inicio].area;
      const maiorDaFaixa = soma;
      // Worst aspect ratio of a candidate row (Bruls, Huizing & van Wijk).
      const forma = (total, minimo) => {
        if (!total || !minimo || !lado) return Infinity;
        const quadrado = Math.pow(total / lado, 2);
        return Math.max(maiorDaFaixa / quadrado, quadrado / minimo);
      };
      let custo = forma(soma, maiorDaFaixa);
      while (fim < blocos.length) {
        const proxima = blocos[fim].area;
        const novoCusto = forma(soma + proxima, proxima);
        if (novoCusto > custo) break;
        soma += proxima;
        custo = novoCusto;
        fim++;
      }
      const vertical = w >= h;
      const disponivel = vertical ? w : h;
      const espessura = fim === blocos.length ? disponivel : Math.min(disponivel, lado > 0 ? soma / lado : 0);
      let andamento = 0;
      for (let i = inicio; i < fim; i++) {
        const bloco = blocos[i];
        const resto = Math.max(0, lado - andamento);
        const comprimento = i === fim - 1 ? resto : Math.min(resto, espessura > 0 ? bloco.area / espessura : 0);
        bloco.x = vertical ? x : x + andamento;
        bloco.y = vertical ? y + andamento : y;
        bloco.largura = vertical ? espessura : comprimento;
        bloco.altura = vertical ? comprimento : espessura;
        andamento += comprimento;
      }
      if (vertical) { x += espessura; w = Math.max(0, largura - x); }
      else { y += espessura; h = Math.max(0, altura - y); }
      inicio = fim;
    }
    return blocos;
  }

  // Each cell is a 7 px square on a 9 px grid; a 3 px gutter separates sibling blocks.
  const PASSO = 9;
  const tonsPorNivel = [
    ['#2f9e4f', '#2a8f47', '#36ab58', '#26833f', '#319a52', '#2c9349'],
    ['#3f7fb8', '#356fa3', '#4a8cc4'],
    ['#b8893f', '#a37734', '#c4964d'],
    ['#8a6bb3', '#775aa0', '#9879c0'],
    ['#6f9a5b', '#5f874c', '#7da869'],
    ['#b0707f', '#9c6070', '#bd8190']
  ];
  const variacoes = { cresce: '#c9714d', diminui: '#3f9f72', estavel: '#6f7d7b', incerto: '#8a7aa8' };
  function cor(id, nivel = 0) {
    const tons = tonsPorNivel[nivel % tonsPorNivel.length];
    let indice = 0;
    for (let i = 0; i < id.length; i++) indice = (indice * 31 + id.charCodeAt(i)) >>> 0;
    return tons[indice % tons.length];
  }
  function sinal(delta) { return !finito(delta) ? 'incerto' : delta > 0 ? 'cresce' : delta < 0 ? 'diminui' : 'estavel'; }
  function criar(container, callbacks = {}) {
    if (!container || !container.ownerDocument) throw new TypeError('Informe o elemento do mapa.');
    const doc = container.ownerDocument;
    const win = doc.defaultView;
    const criarEl = (tag, classe) => {
      const el = doc.createElement(tag);
      el.className = classe;
      return el;
    };
    const plano = criarEl('div', 'mb-plano');
    const canvas = criarEl('canvas', 'mb-miudos');
    const dica = criarEl('div', 'mb-dica');
    const vazio = criarEl('div', 'mb-vazio');
    dica.hidden = true;
    dica.setAttribute('aria-hidden', 'true');
    canvas.setAttribute('aria-hidden', 'true');
    plano.setAttribute('role', 'group');
    plano.setAttribute('aria-label', 'Mapa de ocupação');
    plano.append(canvas, vazio, dica);
    container.classList.add('estrato-mapa');
    container.append(plano);

    const botoes = new Map();
    const formatar = callbacks.formatarBytes || bytes;
    let lista = [], opcoes = {}, blocos = [], porId = new Map(), selecionado = null;
    let foco = null, sobCursor = null, quadro = 0, encerrado = false;
    let quadroCelulas = 0;
    const pulsos = new Map();
    const reduzir = win.matchMedia?.('(prefers-reduced-motion: reduce)');
    // Each measured increment lights a short run of cells, in row-major order.
    // A paused reader never keeps painting the same block.
    function animarCelulas(t) {
      quadroCelulas=0;
      for(const [id,pulso] of pulsos) {
        const ref=botoes.get(id), bloco=porId.get(id);
        const fracao=limitar((t-pulso.inicio)/350);
        if(!ref || !bloco || fracao>=1 || reduzir?.matches || !opcoes.emLeitura) {
          if(ref){ref.cursor.hidden=true;ref.pendente.hidden=true;}
          pulsos.delete(id);continue;
        }
        const col=Math.max(1,Math.floor((bloco.largura-3)/PASSO));
        const rows=Math.max(1,Math.floor((bloco.altura-3)/PASSO));
        const count=col*rows;
        const cell=Math.min(count-1,Math.floor(count*(pulso.de+(1-pulso.de)*fracao)));
        ref.cursor.hidden=false;
        const x=3+PASSO*(cell%col),y=3+PASSO*Math.floor(cell/col);
        ref.cursor.style.transform='translate('+x+'px,'+y+'px)';
        ref.pendente.hidden=false;
        ref.pendente.style.clipPath='polygon('+x+'px '+y+'px,100% '+y+'px,100% 100%,0 100%,0 '+(y+PASSO)+'px,'+x+'px '+(y+PASSO)+'px)';
      }
      if(pulsos.size)quadroCelulas=win.requestAnimationFrame(animarCelulas);
    }
    let ctx = null;
    try { ctx = canvas.getContext('2d'); } catch {}
    const emComparacao = () => opcoes.comparacao === true || opcoes.destaqueVariacao === true || opcoes.modo === 'variacao';
    const deltaTexto = valor => (valor < 0 ? '−' : valor > 0 ? '+' : '') + formatar(Math.abs(valor || 0));
    function dados(bloco) {
      const item = bloco.item;
      const emDelta = opcoes.modo === 'variacao';
      const valor = emDelta ? deltaTexto(item.delta) : formatar(item.bytes);
      const nome = String(item.nome || item.id);
      const temProgresso = finito(item.progresso);
      const parcela = finito(opcoes.pesoTotal) && opcoes.pesoTotal > 0
        ? limitar(bloco.peso / opcoes.pesoTotal) : bloco.parcela;
      const preenchido = temProgresso ? limitar(item.progresso) : parcela;
      const porcentagem = percentual.format(preenchido);
      const medida = porcentagem + (temProgresso ? ' lido' : emDelta ? ' da variação' : ' do total');
      const detalhe = emComparacao() ? ' · ' + (emDelta ? 'tamanho ' + formatar(item.bytes || 0) : finito(item.delta) ? 'variação ' + deltaTexto(item.delta) : 'variação indeterminada') : '';
      return { nome, valor, porcentagem, preenchido, descricao: nome + ' · ' + valor + detalhe + ' · ' + medida };
    }
    function criarBotao(id) {
      const el = criarEl('button', 'mb-bloco');
      el.type = 'button';
      el.dataset.mbId = id;
      const marca = criarEl('span', 'mb-marca');
      const rotulo = criarEl('span', 'mb-rotulo');
      const nome = criarEl('span', 'mb-nome');
      const valor = criarEl('span', 'mb-valor');
      const parcela = criarEl('span', 'mb-parcela');
      rotulo.setAttribute('aria-hidden', 'true');
      rotulo.append(nome, valor, parcela);
      const leitura = criarEl('span', 'mb-leitura');
      leitura.setAttribute('aria-hidden', 'true');
      const cursor=criarEl('span','mb-cursor');
      cursor.hidden=true;cursor.setAttribute('aria-hidden','true');
      const pendente=criarEl('span','mb-pendente');
      pendente.hidden=true;pendente.setAttribute('aria-hidden','true');
      el.append(pendente,cursor,marca,leitura,rotulo);
      plano.insertBefore(el, dica);
      const referencia = { el, cursor, pendente, rotulo, nome, valor, parcela, medido:0 };
      botoes.set(id, referencia);
      return referencia;
    }
    function pintarBotao(bloco) {
      const ref = botoes.get(bloco.id) || criarBotao(bloco.id);
      const el = ref.el;
      const info = dados(bloco);
      const item = bloco.item;
      if(opcoes.emLeitura && item.active && !reduzir?.matches && bloco.peso>ref.medido) {
        pulsos.set(bloco.id,{inicio:win.performance.now(),de:limitar(ref.medido/bloco.peso)});
        if(!quadroCelulas)quadroCelulas=win.requestAnimationFrame(animarCelulas);
      }
      ref.medido=bloco.peso;
      el.dataset.tipo = ['file', 'folder', 'group'].includes(item.kind) ? item.kind : 'folder';
      el.dataset.sinal = sinal(item.delta);
      el.dataset.ativo = String(!!opcoes.emLeitura && !!item.active);
      el.style.left = bloco.x + 'px';
      el.style.top = bloco.y + 'px';
      el.style.width = bloco.largura + 'px';
      el.style.height = bloco.altura + 'px';
      el.style.setProperty('--mb-tom', cor(bloco.id, opcoes.nivel));
      el.style.setProperty('--mb-sinal', variacoes[sinal(item.delta)]);
      el.style.setProperty('--mb-fracao', info.preenchido.toFixed(6));
      ref.rotulo.hidden = bloco.largura < 24 || bloco.altura < (emComparacao() ? 18 : 14);
      ref.valor.hidden = bloco.largura < 64;
      ref.parcela.hidden = bloco.largura < 125;
      ref.nome.textContent = info.nome;
      ref.valor.textContent = info.valor;
      ref.parcela.textContent = info.porcentagem;
      el.setAttribute('aria-label', info.descricao);
      el.setAttribute('aria-pressed', String(bloco.id === selecionado));
      if (callbacks.pastasExpansiveis && item.kind === 'folder') {
        const submapa = opcoes.submapa;
        const aberto = !!submapa && bloco.id === String(submapa.id);
        el.dataset.aberto = String(aberto);
        el.setAttribute('aria-expanded', String(aberto));
        if (aberto) el.setAttribute('aria-controls', submapa.camada.id);
        else el.removeAttribute('aria-controls');
      }
      el.tabIndex = bloco.id === foco ? 0 : -1;
    }
    const corDivisa = win.getComputedStyle(container).getPropertyValue('--mb-divisa').trim();
    // A block smaller than this has no room for the contents of its folder.
    function comporta(id) {
      const bloco = porId.get(String(id));
      return !!bloco && bloco.largura >= 34 && bloco.altura >= 36;
    }
    function pintar() {
      if (encerrado) return;
      const w = plano.clientWidth, h = plano.clientHeight;
      if (w <= 0 || h <= 0) return;
      blocos = calcular(lista, w, h, opcoes.modo);
      porId = new Map(blocos.map(b => [b.id, b]));
      // Position the nested map beside this plane, so its clicks reach only its own buttons.
      if (opcoes.submapa) {
        const {id, camada} = opcoes.submapa;
        const pai = porId.get(String(id));
        camada.hidden = !comporta(id);
        if (pai && !camada.hidden) {
          camada.style.left = pai.x + 'px';
          camada.style.top = pai.y + 'px';
          camada.style.width = pai.largura + 'px';
          camada.style.height = pai.altura + 'px';
        }
      }
      if (!porId.has(foco)) foco = porId.has(selecionado) ? selecionado : (blocos[0] || {}).id;
      plano.dataset.comparacao = String(emComparacao());
      plano.dataset.leitura = String(!!opcoes.emLeitura);
      vazio.hidden = blocos.length > 0;
      if (!vazio.hidden) vazio.textContent = opcoes.emLeitura ? 'Aguardando os primeiros bytes.' :
        opcoes.modo === 'variacao' ? 'Sem variação no período.' : 'Nenhum item com tamanho medido.';
      if (ctx) {
        const dpr = Math.min(2, win.devicePixelRatio || 1);
        const cw = Math.round(w * dpr), ch = Math.round(h * dpr);
        if (canvas.width !== cw || canvas.height !== ch) { canvas.width = cw; canvas.height = ch; }
        ctx.setTransform(cw / w, 0, 0, ch / h, 0, 0);
        ctx.clearRect(0, 0, w, h);
      }
      const visiveis = new Set();
      for (const bloco of blocos) {
        // Subpixel entries share a bitmap, preserving their real areas. They
        // remain selectable via hit-testing, arrow keys or the companion list.
        if (ctx && (bloco.largura < 22 || bloco.altura < 16) && bloco.id !== selecionado && bloco.id !== foco) {
          ctx.fillStyle = emComparacao() ? variacoes[sinal(bloco.item.delta)] : cor(bloco.id, opcoes.nivel);
          ctx.fillRect(bloco.x, bloco.y, bloco.largura, bloco.altura);
          ctx.fillStyle = corDivisa;
          if (bloco.largura >= 2) ctx.fillRect(bloco.x, bloco.y, 1, bloco.altura);
          if (bloco.altura >= 2) ctx.fillRect(bloco.x, bloco.y, bloco.largura, 1);
        } else {
          visiveis.add(bloco.id);
          pintarBotao(bloco);
        }
      }
      for (const [id, ref] of botoes) {
        if (!visiveis.has(id)) { ref.el.remove(); botoes.delete(id); }
      }
      mostrarDica(porId.get(sobCursor));
    }
    function mostrarDica(bloco) {
      if (!bloco) { dica.hidden = true; return; }
      dica.textContent = dados(bloco).descricao;
      dica.hidden = false;
      const w = plano.clientWidth, h = plano.clientHeight;
      const topAbaixo = bloco.y + bloco.altura + 4;
      const top = topAbaixo + dica.offsetHeight <= h ? topAbaixo :
        Math.max(0, Math.min(h - dica.offsetHeight, bloco.y - dica.offsetHeight - 4));
      dica.style.left = Math.max(0, Math.min(w - dica.offsetWidth, bloco.x + 3)) + 'px';
      dica.style.top = top + 'px';
    }
    function alvo(evt) {
      const el = evt.target.closest && evt.target.closest('[data-mb-id]');
      if (el) return porId.get(el.dataset.mbId);
      if (evt.target !== canvas) return null;
      const rect = plano.getBoundingClientRect();
      const x = evt.clientX - rect.left, y = evt.clientY - rect.top;
      return blocos.find(b => x >= b.x && x < b.x + b.largura && y >= b.y && y < b.y + b.altura);
    }
    function selecionar(id) {
      const valor = id == null ? null : String(id);
      if (selecionado === valor) return;
      const anterior = botoes.get(selecionado);
      selecionado = valor;
      if (anterior) anterior.el.setAttribute('aria-pressed', 'false');
      const bloco = porId.get(valor);
      if (bloco) pintarBotao(bloco);
    }
    function focar(bloco) {
      if (!bloco) return;
      const anterior = botoes.get(foco);
      if (anterior) anterior.el.tabIndex = -1;
      foco = bloco.id;
      pintarBotao(bloco);
      botoes.get(foco).el.focus({ preventScroll: true });
    }
    function vizinho(atual, tecla) {
      if (tecla === 'Home') return blocos[0];
      if (tecla === 'End') return blocos[blocos.length - 1];
      const horizontal = tecla === 'ArrowRight' || tecla === 'ArrowLeft';
      const direcao = tecla === 'ArrowLeft' || tecla === 'ArrowUp' ? -1 : 1;
      const cx = atual.x + atual.largura / 2, cy = atual.y + atual.altura / 2;
      let custo = Infinity, escolha = null;
      for (const b of blocos) {
        if (b === atual) continue;
        const dx = b.x + b.largura / 2 - cx, dy = b.y + b.altura / 2 - cy;
        const frente = direcao * (horizontal ? dx : dy), lateral = Math.abs(horizontal ? dy : dx);
        if (frente <= 0) continue;
        const valor = frente + lateral * 2 + lateral * lateral / frente;
        if (valor < custo) { escolha = b; custo = valor; }
      }
      return escolha;
    }
    function chamar(bloco, abrir) {
      if (!bloco) return;
      selecionar(bloco.id);
      const callback = abrir && callbacks.aoAbrir ? callbacks.aoAbrir : callbacks.aoSelecionar;
      if (callback) callback(bloco.item);
    }
    plano.addEventListener('click', e => { const b = alvo(e); if (b) { focar(b); chamar(b, false); } });
    if (callbacks.aoSubir) plano.addEventListener('contextmenu', e => {
      if (e.button !== 2 || e.pointerType === 'touch') return;
      e.preventDefault();
      callbacks.aoSubir();
    });
    plano.addEventListener('dblclick', e => { const b = alvo(e); if (b && callbacks.aoAbrir) chamar(b, true); });
    plano.addEventListener('pointermove', e => {
      if (e.pointerType === 'touch') return;
      const b = alvo(e), id = b && b.id;
      if (sobCursor !== id) { sobCursor = id; mostrarDica(b); }
    });
    plano.addEventListener('pointerleave', () => { sobCursor = null; mostrarDica(null); });
    plano.addEventListener('focusin', e => {
      const b = alvo(e);
      if (b && e.target.matches(':focus-visible')) { sobCursor = b.id; mostrarDica(b); }
    });
    plano.addEventListener('focusout', () => { sobCursor = null; mostrarDica(null); });
    plano.addEventListener('keydown', e => {
      const b = alvo(e);
      if (!b) return;
      if (['ArrowDown','ArrowUp','ArrowLeft','ArrowRight','Home','End'].includes(e.key)) {
        e.preventDefault(); focar(vizinho(b, e.key));
      } else if (e.key === ' ' && callbacks.aoAbrir) {
        e.preventDefault(); chamar(b, true);
      } else if (e.key === 'Escape') { sobCursor = null; mostrarDica(null); }
    });
    function agendar() {
      if (!quadro) quadro = win.requestAnimationFrame(() => { quadro = 0; pintar(); });
    }
    const observador = win.ResizeObserver && new win.ResizeObserver(agendar);
    if (observador) observador.observe(container);
    else win.addEventListener('resize', agendar);
    function atualizar(entradas, novas = {}) {
      lista = entradas || [];
      if (novas.submapa?.id !== opcoes.submapa?.id) sobCursor = null;
      opcoes = novas;
      if (Object.prototype.hasOwnProperty.call(novas, 'selecionado')) {
        selecionado = novas.selecionado == null ? null : String(novas.selecionado);
      } else {
        const marcado = lista.find(item => item && item.selecionado);
        if (marcado) selecionado = String(marcado.id);
      }
      pintar();
    }
    return {
      renderizar: atualizar, atualizar, selecionar, comporta,
      destruir() {
        encerrado = true;
        if (quadro) win.cancelAnimationFrame(quadro);
        if (quadroCelulas) win.cancelAnimationFrame(quadroCelulas);
        pulsos.clear();
        if (observador) observador.disconnect(); else win.removeEventListener('resize', agendar);
        plano.remove();
        container.classList.remove('estrato-mapa');
        botoes.clear(); porId.clear(); lista = []; blocos = [];
      }
    };
  }
  const api = { criar, calcular };
  raiz.EstratoMapaBlocos = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : window);

/* scan-local.js */
(function (platform) {
  'use strict';
  const MAX_NODES = 150000;
  const MAX_DEPTH = 128;
  const BATCH = 24;
  const now = () => (platform.performance || Date).now();
  const yieldUI = () => new Promise(resolve => setTimeout(resolve, 0));
  const collator = new Intl.Collator('pt-BR', { numeric: true, sensitivity: 'base' });
  const stop = Symbol('cancelado');
  const limit = Symbol('limite');

  function criar({ aoAtualizar = () => {}, limiteItens = MAX_NODES } = {}) {
    const max = Math.max(2, Math.min(MAX_NODES, Number(limiteItens) || MAX_NODES));
    let active = null;
    let nodes = [];
    let stats;
    let timer = null;
    let viewCache = null;
    let revision = 0;
    function reset(nome, origem) {
      nodes = [{ id: 0, pai: null, nome, tipo: 'pasta', bytes: 0, children: new Map() }];
      revision++;
      viewCache = null;
      stats = { fase: 'ocioso', raiz: 0, nome, bytes: 0, arquivos: 0, pastas: 0, erros: 0,
        parcial: false, limitado: false, origem, mensagem: '' };
    }
    reset('', '');
    function estado() { return { ...stats }; }
    function publish(immediate = false) {
      if (!immediate && timer !== null) return;
      if (timer !== null) clearTimeout(timer);
      timer = null;
      if (immediate) aoAtualizar(estado());
      else timer = setTimeout(() => { timer = null; aoAtualizar(estado()); }, 150);
    }
    function assertActive(run) { if (active !== run) throw stop; }
    function checkName(name) { return typeof name === 'string' && !!name && name !== '.' && name !== '..' && !name.includes('/') && !name.includes('\0'); }
    function partial() { stats.erros++; stats.parcial = true; }
    function insert(parent, name, type) {
      const siblings = nodes[parent].children;
      if (siblings.has(name)) {
        const known = nodes[siblings.get(name)];
        if (type === 'pasta' && known.tipo === type) return known;
        return null;
      }
      if (nodes.length >= max) throw limit;
      const entry = { id: nodes.length, pai: parent, nome: name, tipo: type, bytes: 0 };
      if (type === 'pasta') { entry.children = new Map(); stats.pastas++; }
      nodes.push(entry);
      siblings.set(name, entry.id);
      revision++;
      return entry;
    }
    function file(parent, name, size) {
      if (!checkName(name) || !Number.isSafeInteger(size) || size < 0) { partial(); return; }
      if (!Number.isSafeInteger(stats.bytes + size)) throw limit;
      const entry = insert(parent, name, 'arquivo');
      if (!entry) { partial(); return; }
      entry.bytes = size;
      for (let dir = nodes[parent]; dir; dir = nodes[dir.pai]) dir.bytes += size;
      stats.bytes += size;
      stats.arquivos++;
    }
    async function checkpoint(run) {
      assertActive(run);
      if (now() - run.lastYield >= 13) {
        publish();
        await yieldUI();
        assertActive(run);
        run.lastYield = now();
      }
    }
    async function fromHandle(handle, run) {
      async function walk(dir, parent, depth) {
        let pending = [];
        async function flush() {
          if (!pending.length) return;
          const sizes = await Promise.all(pending);
          pending = [];
          assertActive(run);
          for (const item of sizes) {
            if (item.ok) file(parent, item.name, item.size);
            else partial();
          }
          await checkpoint(run);
        }
        try {
          for await (const [name, child] of dir.entries()) {
            await checkpoint(run);
            if (!checkName(name)) { partial(); continue; }
            if (child.kind === 'directory') {
              await flush();
              const folder = insert(parent, name, 'pasta');
              if (!folder || depth >= MAX_DEPTH) { partial(); continue; }
              await walk(child, folder.id, depth + 1);
            } else if (child.kind === 'file') {
              // File metadata is transient. Never read, retain or send file contents.
              pending.push(Promise.resolve().then(() => child.getFile())
                .then(f => ({ ok: true, name, size: f.size }), () => ({ ok: false })));
              if (pending.length >= BATCH) await flush();
            } else partial();
          }
        } catch (error) {
          if (error === stop || error === limit) throw error;
          assertActive(run);
          partial();
        }
        await flush();
      }
      await walk(handle, 0, 0);
    }
    async function fromFiles(files, run) {
      if (files.length === 0) {
        stats.parcial = true;
        stats.mensagem = 'O navegador não informou arquivos nem o nome da pasta.';
      }
      for (let i = 0; i < files.length; i++) {
        if ((i & 63) === 0) await checkpoint(run);
        const item = files[i];
        const parts = typeof item.webkitRelativePath === 'string' ? item.webkitRelativePath.split('/') : [];
        if (parts.length < 2 || parts.length > MAX_DEPTH + 2 || !parts.every(checkName) || parts[0] !== stats.nome) {
          partial(); continue;
        }
        let folder = nodes[0];
        for (let j = 1; j < parts.length - 1 && folder; j++) folder = insert(folder.id, parts[j], 'pasta');
        if (folder) file(folder.id, parts[parts.length - 1], item.size);
        else partial();
      }
    }
    function cancelar() {
      if (!active) return;
      const run = active;
      active = null;
      run.abort();
      if (run.cleanup) run.cleanup();
      stats.fase = 'cancelado';
      if (run.started) stats.parcial = true;
      stats.mensagem = run.started ? 'Leitura cancelada. Os totais incluem os itens já medidos.' : 'Seleção cancelada.';
      run.result = estado();
      publish(true);
    }
    function start() {
      if (active) cancelar();
      const run = { lastYield: now(), started: false, cleanup: null };
      run.aborted = new Promise(resolve => { run.abort = () => resolve(stop); });
      active = run;
      return run;
    }
    async function execute(run, selected) {
      try {
        const source = await Promise.race([selected, run.aborted]);
        assertActive(run);
        if (source === stop) throw stop;
        const { handle, files } = source;
        const origin = handle ? 'handle' : 'input';
        if (handle && (handle.kind !== 'directory' || typeof handle.entries !== 'function')) throw new Error('Selecione um diretório.');
        const name = handle ? handle.name : (files.length ? String(files[0].webkitRelativePath || '').split('/')[0] : '');
        reset(name || 'Pasta selecionada', origin);
        stats.fase = 'lendo'; run.started = true;
        publish(true);
        const reading = handle ? fromHandle(handle, run) : fromFiles(files, run);
        await Promise.race([reading, run.aborted]);
        assertActive(run);
        stats.fase = 'concluido';
        if (stats.erros) stats.mensagem = 'Alguns itens ficaram inacessíveis ou mudaram durante a leitura.';
        else if (origin === 'input' && !stats.mensagem) stats.mensagem = 'A seleção do navegador inclui apenas pastas com arquivos.';
      } catch (error) {
        if (active !== run) return run.result || { ...estado(), fase: 'cancelado' };
        if (error === limit) {
          stats.fase = 'concluido'; stats.parcial = true; stats.limitado = true;
          stats.mensagem = 'Limite de detalhamento atingido. Os totais são parciais. Selecione uma subpasta para continuar.';
        } else if (error === stop || (error && error.name === 'AbortError')) {
          stats.fase = 'cancelado'; stats.mensagem = 'Seleção cancelada.';
        } else {
          stats.fase = 'erro'; stats.mensagem = error && error.message ? error.message : 'Não foi possível abrir a pasta.';
          throw error;
        }
      } finally {
        if (active === run) { active = null; if (run.cleanup) run.cleanup(); publish(true); }
      }
      return estado();
    }
    function inputSelection(run) {
      return new Promise((resolve, reject) => {
        const input = platform.document.createElement('input');
        if (!('webkitdirectory' in input)) { reject(new Error('Este navegador não oferece seleção de pastas.')); return; }
        input.type = 'file'; input.webkitdirectory = true; input.multiple = true; input.hidden = true;
        platform.document.body.appendChild(input);
        run.cleanup = () => input.remove();
        input.addEventListener('change', () => resolve({ files: input.files }), { once: true });
        input.addEventListener('cancel', () => resolve(stop), { once: true });
        input.click();
      });
    }
    function escolher({ alternativo = false } = {}) {
      const run = start();
      stats.fase = 'escolhendo'; stats.mensagem = ''; publish(true);
      let selection;
      try {
        selection = !alternativo && platform.isSecureContext !== false && typeof platform.showDirectoryPicker === 'function'
          ? platform.showDirectoryPicker({ mode: 'read' }).then(handle => ({ handle })).catch(error => {
              if (error.name !== 'SecurityError' || active !== run) throw error;
              if (platform.navigator && platform.navigator.userActivation && !platform.navigator.userActivation.isActive) {
                throw new Error('O navegador bloqueou este seletor. Abra a análise em uma aba própria ou use o seletor alternativo.');
              }
              return inputSelection(run);
            })
          : inputSelection(run);
      } catch (error) { selection = Promise.reject(error); }
      return execute(run, selection);
    }
    function compare(a, b) {
      return b.bytes - a.bytes || collator.compare(a.nome, b.nome) || a.id - b.id;
    }
    function pasta(id = 0, { offset = 0, limite = 100 } = {}) {
      const dir = nodes[id];
      if (!dir || dir.tipo !== 'pasta') return null;
      offset = Math.min(dir.children.size, Math.max(0, Math.trunc(Number(offset)) || 0));
      limite = Math.min(2000, Math.max(1, Math.trunc(Number(limite)) || 100));
      const count = offset + limite;
      if (!viewCache || viewCache.id !== id || viewCache.rev !== revision || viewCache.count < count) {
        let top = [];
        for (const child of dir.children.values()) {
          top.push(nodes[child]);
          if (top.length >= count * 2 + 128) { top.sort(compare); top.length = count; }
        }
        top.sort(compare); if (top.length > count) top.length = count;
        viewCache = { id, rev: revision, count, top };
      }
      const filhos = viewCache.top.slice(offset, count).map(({ id, pai, nome, tipo, bytes }) => ({ id, pai, nome, tipo, bytes }));
      return { id: dir.id, pai: dir.pai, nome: dir.nome, bytes: dir.bytes, filhos, total: dir.children.size, offset };
    }
    return { escolher, cancelar, estado, pasta,
      lerHandle: handle => execute(start(), { handle }),
      lerArquivos: files => execute(start(), { files }) };
  }

  const api = Object.freeze({ criar });
  if (typeof module === 'object' && module.exports) module.exports = api;
  else platform.EstratoScan = api;
})(globalThis);

/* comparacao.js */
(function iniciarInterface(){
  'use strict';
  const D = window.PulsoDados;
  const G = window.PulsoGraficos;
  const el = id => document.getElementById(id);
  const formas = {
    map:'<rect x="3" y="3" width="18" height="18" rx="3"/><path d="M13 3v18m0-11h8M3 15h10"/>',
    photos:'<rect x="6" y="6" width="15" height="15" rx="3"/><path d="M3 16V5a2 2 0 0 1 2-2h11m-7 13 3-4 3 3 2-2 2 3"/>',
    pulse:'<path d="M2 12h4l3-7 5 14 3-8h5"/>',
    monitor:'<rect x="3" y="3" width="18" height="14" rx="2"/><path d="M12 17v4m-4 0h8"/>',
    panel:'<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
    drive:'<path d="M4 13 6.5 5h11L20 13"/><rect x="3" y="13" width="18" height="6" rx="2"/><path d="M15 16h.01m3 0h.01"/>',
    calendar:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v4m10-4v4M3 10h18"/>',
    'chevron-down':'<path d="m6 9 6 6 6-6"/>',
    up:'<path d="M12 20V5m-6 6 6-6 6 6"/>',right:'<path d="m9 6 6 6-6 6"/>',x:'<path d="m6 6 12 12M18 6 6 18"/>',
    clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    last:'<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M7 15h2m3-3h5m-5 3h5"/>',
    rise:'<path d="m3 16 6-6 4 4 8-9m-6 0h6v6"/>',fall:'<path d="m3 8 6 6 4-4 8 9m-6 0h6v-6"/>',
    folder:'<path d="M3 7a2 2 0 0 1 2-2h5l2 2h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    focus:'<path d="M3 9V4h5m8 0h5v5m0 7v5h-5M8 21H3v-5"/><circle cx="12" cy="12" r="3"/>',
    search:'<circle cx="10" cy="10" r="6.5"/><path d="m15 15 5 5"/>',
    check:'<path d="m4 12 5 5L20 6"/>', package:'<path d="m3 7 9-5 9 5v11l-9 5-9-5zM3 7l9 5 9-5m-9 5v11M7.5 4.5l9 5"/>',
    tray:'<path d="m3 12 4-8h10l4 8v7H3zM3 12h5l2 3h4l2-3h5"/>',
    archive:'<rect x="3" y="3" width="18" height="5" rx="1"/><path d="M5 8v12h14V8m-10 4h6"/>',
    layers:'<path d="m2 7 10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5"/>',
    download:'<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>',
    database:'<ellipse cx="12" cy="5" rx="8" ry="3"/><path d="M4 5v14c0 4 16 4 16 0V5M4 12c0 4 16 4 16 0"/>',
    file:'<path d="M5 2h9l5 5v15H5zM14 2v6h5"/>',
    'more-horizontal':'<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>'
  };
  function icone(nome){ return `<i data-i="${nome}" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">${formas[nome] || formas.folder}</svg></i>`; }
  document.querySelectorAll('i[data-i]').forEach(i=>i.outerHTML=icone(i.dataset.i));
  document.querySelectorAll('.nav-btn').forEach(b=>{b.setAttribute('aria-label',b.textContent.trim());b.title=b.textContent.trim()});
  const S = {volume:'C',inicio:23,fim:29,pasta:'target',dia:29,modo:'size',aba:'history',ordem:-1,busca:''};
  const num = n=>Math.abs(n).toLocaleString('pt-BR',{minimumFractionDigits:1,maximumFractionDigits:1});
  const label = n=>`${num(n)} GiB`;
  const delta = n=>(n>0?'+':n<0?'−':'')+label(n);
  const data = D.formatarData;
  const corTipo = n=>n>0?'pos':n<0?'neg':'zero';
  const iconeTipo = n=>n<0?'fall':'rise';
  const badge = n=>`<span class="badge ${corTipo(n)}">${delta(n)}</span>`;
  const hora = minuto=>`${String(Math.floor(minuto/60)).padStart(2,'0')}h${String(minuto%60).padStart(2,'0')}`;
  const arred = n=>Math.round(n*10)/10;
  const volume = ()=>D.volumes.find(v=>v.id===S.volume);
  function lista(){ return volume().pastas.map(p=>{const valores=D.serie(S.volume,p.id);return {...p,valores,antes:valores[S.inicio],depois:valores[S.fim],dif:arred(valores[S.fim]-valores[S.inicio])};}); }
  function periodo(){return `${data(S.inicio)} – ${data(S.fim)}`;}
  function escolherPasta(id,aba,rolar=true){
    el('detail').hidden=false;
    S.pasta=id;S.aba=aba || S.aba;renderMapa();renderDetalhe();renderTabela();
    el('announce').textContent=`Pasta selecionada: ${el('folder-title').textContent}`;
    if(rolar&&matchMedia('(max-width:760px)').matches)el('detail').scrollIntoView({block:'start',behavior:'instant'});
  }
  function renderVolumes(){
    el('volumes').innerHTML=D.volumes.map(v=>`<button class="volume-btn" data-volume="${v.id}" aria-pressed="${S.volume===v.id}" aria-label="${v.nome} (${v.id}:)" title="${v.nome} (${v.id}:)">${icone('drive')}<span>${v.nome} (${v.id}:)</span><span class="volume-dot"></span></button>`).join('');
  }
  function renderResumo(){
    const valores=D.serie(S.volume,null),a=valores[S.inicio],b=valores[S.fim],dif=arred(b-a),percent=a?(dif/a*100):0;
    const nome=`${volume().nome} (${S.volume}:)`;
    el('crumb-volume').textContent=nome;el('subtitle').textContent=`${S.fim-S.inicio+1} fotografias de ${nome} · ${D.dias[S.fim].slice(0,4)}`;
    el('period-label').textContent=periodo();
    function card(titulo,icon,valor,meta,classe='',extra=''){return `<article class="metric ${classe}"><div class="metric-label">${icone(icon)}${titulo}</div><div class="metric-value">${valor} <small>GiB</small></div><div class="metric-meta">${meta}</div>${extra}</article>`;}
    el('metrics').innerHTML=card('Ocupação inicial','clock',num(a),`Antes · ${data(S.inicio)}`)+card('Ocupação final','last',num(b),`Depois · ${data(S.fim)}`)+card('Variação no período',iconeTipo(dif),(dif>0?'+':dif<0?'−':'')+num(dif),`${dif>0?'+':dif<0?'−':''}${num(percent)}% no período`,'delta '+(dif>0?'positive':dif<0?'negative':''),'<div id="metric-spark" class="metric-spark"></div>');
    G.sparkline(el('metric-spark'),valores.slice(S.inicio,S.fim+1),dif<0?'#48786c':'#bf6848');
  }
  const mapaHistorico=window.EstratoMapaBlocos.criar(el('treemap'),{
    aoSelecionar:item=>escolherPasta(item.id),
    formatarBytes:valor=>label(valor/(1024**3))
  });
  let previa=0;
  function renderMapa(){
    if(previa){clearTimeout(previa);previa=0;}
    const replay=el('map-replay');
    replay.setAttribute('aria-pressed','false');replay.textContent='Prévia da varredura';
    const tamanho=S.modo==='size';
    el('mode-change').setAttribute('aria-pressed',!tamanho);
    el('mode-size').setAttribute('aria-pressed',tamanho);
    el('map-sub').textContent=tamanho?'Área proporcional ao tamanho na fotografia final':'Área proporcional à variação absoluta no período';
    const children=lista().map(p=>({id:p.id,nome:p.nome,kind:p.id==='outros'?'group':'folder',
      bytes:Math.round(p.depois*1024**3),delta:Math.round(p.dif*1024**3),selecionado:p.id===S.pasta}));
    mapaHistorico.atualizar(children,{modo:tamanho?'tamanho':'variacao',comparacao:true,emLeitura:false,selecionado:S.pasta});
  }
  el('map-replay').onclick=()=>{
    if(previa){renderMapa();return;}
    const variation=S.modo==='change';
    const items=lista().map(p=>({id:p.id,nome:p.nome,kind:p.id==='outros'?'group':'folder',bytes:p.depois*1024**3,delta:p.dif*1024**3}));
    const opts={modo:variation?'variacao':'tamanho',comparacao:true,emLeitura:true,selecionado:S.pasta};
    const replay=el('map-replay');
    replay.textContent='Encerrar prévia';replay.setAttribute('aria-pressed','true');
    el('map-sub').textContent='Reprodução da fotografia com dados simulados';
    mapaHistorico.atualizar([],opts);
    const start=performance.now();
    function passo(){
      if(el('comparison-view').hidden){renderMapa();return;}
      const t=(performance.now()-start)/1000;
      if(t>=4.6){renderMapa();return;}
      const leitura=items.map((item,i)=>{
        const p=Math.min(1,Math.max(0,(t-i*0.34)/1.9));
        return {...item,bytes:Math.round(item.bytes*p),delta:Math.round(item.delta*p),active:p>0&&p<1};
      });
      mapaHistorico.atualizar(leitura,opts);
      previa=setTimeout(passo,180);
    }
    passo();
  };
  function renderDetalhe(){
    const p=lista().find(p=>p.id===S.pasta), isHist=S.aba==='history', pontos=D.pontosBuild(S.volume,S.pasta,S.dia);
    const pico=pontos.reduce((max,v)=>v.valor>max.valor?v:max,pontos[0]);
    el('folder-title').textContent=p.nome;el('folder-path').textContent=p.caminho;el('folder-badge').innerHTML=badge(p.dif);
    el('tab-history').setAttribute('aria-pressed',isHist);el('tab-build').setAttribute('aria-pressed',!isHist);
    const intro=el('chart-intro'),foot=el('chart-foot'),chart=el('chart');
    // A chart observes its host for resize. Give a new state its own host.
    const novo=chart.cloneNode(false);chart.replaceWith(novo);
    const ink=p.dif<0?'#4b8775':'#b65f42';
    if(isHist){
      intro.innerHTML=`<span>Ocupação no fim do dia</span><strong>${label(p.valores[S.dia])} · ${data(S.dia)}</strong>`;
      G.historico(novo,{dias:D.dias,valores:p.valores,inicio:S.inicio,fim:S.fim,selecionado:S.dia,cor:ink,onSelect:idx=>{S.dia=idx;renderDetalhe();}});
      foot.innerHTML=p.monitorada?`<button class="chart-link" id="jump-build"><span class="inline">${icone('pulse')}<span>Pico em ${data(S.dia)} · <strong>${label(pico.valor)}</strong></span></span>${icone('right')}</button>`:`<p class="chart-note">Fotografias diárias · ${periodo()}</p>`;
      if(p.monitorada)el('jump-build').onclick=()=>{S.aba='build';renderDetalhe();};
    }else if(p.monitorada){
      const options=D.dias.slice(S.inicio,S.fim+1).map((_,i)=>`<option value="${S.inicio+i}" ${S.inicio+i===S.dia?'selected':''}>${data(S.inicio+i)}</option>`).join('');
      intro.innerHTML=`<strong>Máximo de ${label(pico.valor)}</strong><select class="day-select" id="peak-day" aria-label="Dia dos picos de build">${options}</select>`;
      el('peak-day').onchange=e=>{S.dia=+e.target.value;renderDetalhe();el('peak-day').focus();};
      G.build(novo,{pontos,cor:'#ac603e'});
      foot.innerHTML=`<p class="chart-note">Pico às <strong>${hora(pico.minuto)}</strong> · Fim do dia <strong>${label(p.valores[S.dia])}</strong></p>`;
    }else{
      intro.textContent='Cobertura da pasta';novo.innerHTML='<div class="no-build"><strong>Apenas fotografias diárias</strong><span>Esta pasta não tem medições durante builds.</span></div>';
      foot.innerHTML='<button class="chart-link" id="see-history"><strong>Ver histórico diário</strong>'+icone('right')+'</button>';el('see-history').onclick=()=>{S.aba='history';renderDetalhe();};
    }
  }
  function renderTabela(){
    const f=S.busca.trim().toLocaleLowerCase('pt-BR');
    const itens=lista().filter(p=>(p.nome+' '+p.caminho).toLocaleLowerCase('pt-BR').includes(f)).sort((a,b)=>S.ordem*(a.dif-b.dif)||a.nome.localeCompare(b.nome));
    el('count').textContent=itens.length;el('sort-arrow').textContent=S.ordem<0?'↓':'↑';el('sort-change').closest('th').setAttribute('aria-sort',S.ordem<0?'descending':'ascending');
    el('rows').innerHTML=itens.map(p=>`<tr data-id="${p.id}"><td><div class="folder-cell"><span class="folder-icon ${corTipo(p.dif)}">${icone(p.icone)}</span><div><button class="folder-btn" data-id="${p.id}" aria-label="Investigar ${p.nome}">${p.nome}</button><small title="${p.caminho}">${p.caminho}</small></div></div></td><td class="num">${label(p.antes)}</td><td class="num">${label(p.depois)}</td><td class="num">${badge(p.dif)}</td><td class="trend"><span class="table-spark" data-spark="${p.id}"></span></td></tr>`).join('')||'<tr><td colspan="5" class="table-empty">Nenhuma pasta encontrada.</td></tr>';
    for(const p of itens)G.sparkline(el('rows').querySelector(`[data-spark="${p.id}"]`),p.valores.slice(S.inicio,S.fim+1),p.dif<0?'#679483':p.dif>0?'#bf8060':'#9ca79a');
  }
  function render(){renderVolumes();renderResumo();renderDetalhe();renderMapa();renderTabela();}
  function setPeriodo(inicio,fim){S.inicio=inicio;S.fim=fim;S.dia=fim;render();}
  function preencherDatas(inicio,fim){el('start').value=D.dias[inicio];el('end').value=D.dias[fim];atualizarPresets();}
  function atualizarPresets(){
    const a=D.dias.indexOf(el('start').value),b=D.dias.indexOf(el('end').value);
    const valores=D.serie(S.volume,null),min=Math.min(...valores),max=Math.max(...valores);
    el('strip-extent').textContent=num(min)+' – '+label(max);
    el('strip-bars').innerHTML=valores.map((v,i)=>'<span class="'+(i>=a&&i<=b?'chosen':'')+'" style="height:'+(14+86*(v-min)/(max-min||1))+'%" title="'+data(i)+' · '+label(v)+'"></span>').join('');
    if(a>=0){el('range-left').value=a;el('range-left').setAttribute('aria-valuetext',data(a));}
    if(b>=0){el('range-right').value=b;el('range-right').setAttribute('aria-valuetext',data(b));}
    el('presets').innerHTML=[7,14,30].map(n=>`<button type="button" data-days="${n}" aria-pressed="${b===D.dias.length-1&&b-a+1===n}">${n} dias</button>`).join('');
    el('range-note').textContent=`Fotografias disponíveis de ${data(0)} a ${data(D.dias.length-1)} de 2026.`;
    el('end').setCustomValidity(a>=b?'Escolha uma data final posterior à inicial.':'');
  }
  function abrirFotos(){
    const v=D.serie(S.volume,null);
    el('photos-sub').textContent=`${volume().nome} (${S.volume}:) · Selecione um dia para comparar com a fotografia anterior.`;
    el('photos-list').innerHTML=D.dias.map((_,i)=>`<button class="browse-row" data-day="${i}" ${i===0?'disabled':''}><span><strong>${data(i,{day:'numeric',month:'long'})}</strong><small>Fotografia de fim de dia</small></span><span class="right"><strong>${label(v[i])}</strong><small>${i?delta(arred(v[i]-v[i-1])):'Primeira fotografia'}</small></span></button>`).reverse().join('');el('photos-dialog').showModal();
  }
  function abrirBuild(){
    el('build-sub').textContent=`Pastas monitoradas em ${volume().nome} (${S.volume}:) · ${data(S.dia)}`;
    el('build-list').innerHTML=lista().filter(p=>p.monitorada).map(p=>{const max=Math.max(...D.pontosBuild(S.volume,p.id,S.dia).map(x=>x.valor));return `<button class="browse-row" data-id="${p.id}"><span><strong>${p.nome}</strong><small>${p.caminho}</small></span><span class="right"><strong>${label(max)}</strong><small>Pico observado</small></span></button>`;}).join('');
    el('build-dialog').showModal();
  }
  el('volumes').onclick=e=>{const b=e.target.closest('[data-volume]');if(!b)return;S.volume=b.dataset.volume;S.pasta=lista().sort((a,b)=>b.dif-a.dif)[0].id;S.busca='';el('filter').value='';render();};
  el('period-open').onclick=()=>{preencherDatas(S.inicio,S.fim);el('period-dialog').showModal();};
  function moverExtremo(esquerda,indice){
    let a=D.dias.indexOf(el('start').value),b=D.dias.indexOf(el('end').value);
    if(a<0||b<0||a>=b){a=S.inicio;b=S.fim;}
    preencherDatas(esquerda?Math.min(indice,b-1):a,esquerda?b:Math.max(indice,a+1));
  }
  el('range-left').oninput=e=>moverExtremo(true,+e.target.value);
  el('range-right').oninput=e=>moverExtremo(false,+e.target.value);
  el('strip-bars').onclick=e=>{
    const r=el('strip-bars').getBoundingClientRect(),i=Math.max(0,Math.min(D.dias.length-1,Math.floor((e.clientX-r.left)*D.dias.length/r.width)));
    moverExtremo(Math.abs(i-el('range-left').value)<=Math.abs(i-el('range-right').value),i);
  };
  for(const id of ['start','end']){el(id).min=D.dias[0];el(id).max=D.dias.at(-1);el(id).oninput=atualizarPresets;}
  el('presets').onclick=e=>{const b=e.target.closest('[data-days]');if(b)preencherDatas(D.dias.length-Number(b.dataset.days),D.dias.length-1);};
  el('range-form').onsubmit=e=>{e.preventDefault();const a=D.dias.indexOf(el('start').value),b=D.dias.indexOf(el('end').value);if(a<0||b<=a)return;el('period-dialog').close();setPeriodo(a,b);};
  el('rows').onclick=e=>{const row=e.target.closest('tr[data-id]');if(row)escolherPasta(row.dataset.id);};
  el('mode-change').onclick=()=>{S.modo='change';renderMapa();};el('mode-size').onclick=()=>{S.modo='size';renderMapa();};
  el('tab-history').onclick=()=>{S.aba='history';renderDetalhe();};el('tab-build').onclick=()=>{S.aba='build';renderDetalhe();};
  el('filter').oninput=e=>{S.busca=e.target.value;renderTabela();};el('sort-change').onclick=()=>{S.ordem*=-1;renderTabela();};
  el('demo-detail-close').onclick=()=>{el('detail').hidden=true;(el('treemap').querySelector('[tabindex="0"]') || el('mode-size')).focus({preventScroll:true});};
  el('nav-compare').onclick=()=>{el('principal').scrollIntoView({block:'start',behavior:'instant'});};
  el('nav-photos').onclick=abrirFotos;el('nav-build').onclick=abrirBuild;
  el('photos-list').onclick=e=>{const b=e.target.closest('[data-day]');if(b){el('photos-dialog').close();setPeriodo(+b.dataset.day-1,+b.dataset.day);}};
  el('build-list').onclick=e=>{const b=e.target.closest('[data-id]');if(b){el('build-dialog').close();escolherPasta(b.dataset.id,'build');}};
  document.querySelectorAll('dialog').forEach(d=>d.addEventListener('click',e=>{if(e.target.closest('[data-close]'))d.close();else if(e.target===d){const r=d.getBoundingClientRect();if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)d.close();}}));
  render();
  if(location.hash==='#previa'){
    el('treemap').scrollIntoView({block:'center',behavior:'instant'});
    if(!matchMedia('(prefers-reduced-motion: reduce)').matches)el('map-replay').click();
  }
})();

/* varredura.js */
(function () {
  'use strict';
  const byId = id => document.getElementById(id);
  const quantity = new Intl.NumberFormat('pt-BR');
  const percent = new Intl.NumberFormat('pt-BR', { style: 'percent', maximumFractionDigits: 1 });
  function formatBytes(bytes) {
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'];
    const power = bytes > 0 ? Math.min(units.length - 1, Math.floor(Math.log2(bytes) / 10)) : 0;
    return new Intl.NumberFormat('pt-BR', { maximumFractionDigits: power ? 2 : 0 }).format(bytes / 1024 ** power) + ' ' + units[power];
  }
  const pageSize = 50;
  const view = byId('scan-view');
  const badge = document.querySelector('.topbar .demo');
  const scanner = window.EstratoScan.criar({ aoAtualizar: update });
  const levels = [];
  let mapRoot = 0;
  let current = 0, page = 0, selection = null, frame = 0, lastPhase = '', lastPath = '';
  let fallback = false;
  let detailsOpen = false;
  function make(tag, text, className) {
    const e = document.createElement(tag);
    if (text !== undefined) e.textContent = text;
    if (className) e.className = className;
    return e;
  }
  function setPage(scan) {
    window.dispatchEvent(new Event('estrato:sair-historico'));
    if (scan && view.hidden) lastPath = byId('crumb-volume').textContent;
    view.hidden = !scan;
    byId('comparison-view').hidden = scan;
    byId('volumes').hidden=scan;
    byId('volume-heading').textContent=scan?'Pasta escolhida':'Volumes';
    byId('volume-heading').hidden=scan && !scanner.estado().nome;
    byId('scan-sidebar-root').hidden=!scan || !scanner.estado().nome;
    for (const [id, active] of [['nav-scan', scan], ['nav-compare', !scan]]) {
      const nav = byId(id);
      nav.classList.toggle('active', active);
      if (active) nav.setAttribute('aria-current', 'page'); else nav.removeAttribute('aria-current');
    }
    badge.lastChild.textContent = scan ? 'Leitura local' : 'Discos simulados';
    if (scan) {
      byId('crumb-volume').textContent = scanner.estado().nome || 'Varredura';
      draw();
    } else if (lastPath) byId('crumb-volume').textContent = lastPath;
  }
  function update(state) {
    if (state.fase === 'lendo' && lastPhase !== 'lendo') {
      current = mapRoot = 0; page = 0; selection = null; detailsOpen = false;
      trimLevels(0);
    }
    lastPhase = state.fase;
    if (!view.hidden && !frame) frame = requestAnimationFrame(() => { frame = 0; draw(); });
  }
  function focusMap(scroll=false) {
    const level=levels.at(-1);
    const block=level && level.host.clientWidth && level.host.querySelector(':scope > .mb-plano > button[tabindex="0"]');
    const target=block || (!byId('scan-zoom').hidden ? byId('scan-zoom') : byId('scan-toggle-details'));
    target.focus({preventScroll:!scroll});
  }
  function browse(id) {
    if (!scanner.pasta(id,{limite:1})) return;
    const devolverFoco=document.activeElement?.closest('#scan-map, #scan-crumbs, #scan-up, #scan-open');
    current = id; page = 0; selection = null; detailsOpen = false; draw();
    if(devolverFoco)focusMap();
  }
  function select(item) {
    if (!item) return;
    if (item.kind === 'group') {
      page = 1; selection = null; detailsOpen = true; draw(); byId('scan-rows').closest('section').scrollIntoView({block:'nearest'}); return;
    }
    selection = item; detailsOpen = true; draw();
  }
  function openItem(item, parent=current, fromMap=false) {
    if (!item) return;
    if (item.kind === 'folder') {
      browse(item.id===current && fromMap ? parent : item.id);
      return;
    }
    if(current!==parent){current=parent;page=0;}
    select(item);
    if(fromMap && item.kind==='file')byId('scan-name').scrollIntoView({block:'nearest'});
  }
  function normalized(e) {
    return { id:e.id, nome:e.nome, kind:e.tipo === 'pasta' ? 'folder' : 'file', bytes:e.bytes };
  }
  function chainFor(dir) {
    const chain=[];
    while (dir) {
      chain.unshift(dir);
      dir = dir.pai === null ? null : scanner.pasta(dir.pai, {limite:pageSize});
    }
    return chain;
  }
  function drawCrumbs(chain) {
    const el=byId('scan-crumbs');
    if (el.dataset.chain === chain.map(x=>x.id+':'+x.nome).join('/')) return;
    el.dataset.chain=chain.map(x=>x.id+':'+x.nome).join('/');
    el.replaceChildren();
    chain.forEach((entry, i) => {
      if (i) el.append(make('span','›'));
      if (i === chain.length-1) el.append(make('strong',entry.nome));
      else { const b=make('button',entry.nome); b.onclick=()=>browse(entry.id); el.append(b); }
    });
    el.scrollLeft=el.scrollWidth;
  }
  function trimLevels(count) {
    while(levels.length>count) {
      const level=levels.pop();
      level.map.destruir();
      if(level.overlay)level.overlay.remove();
    }
  }
  function createLevel(dir) {
    const parent=levels.at(-1);
    let host=byId('scan-map'), overlay=null;
    if(parent){
      overlay=make('div',undefined,'scan-ramo');
      overlay.id='scan-ramo-'+dir.id;
      overlay.dataset.pasta=String(dir.id);
      overlay.setAttribute('role','group');
      overlay.setAttribute('aria-label','Conteúdo de '+dir.nome);
      overlay.hidden=true;
      host=make('div',undefined,'scan-ramo-mapa');
      overlay.append(host);
      parent.host.append(overlay);
    }
    const map=window.EstratoMapaBlocos.criar(host,{
      formatarBytes:formatBytes, pastasExpansiveis:true,
      aoSelecionar:item=>openItem(item,dir.id,true), aoSubir:subir
    });
    levels.push({id:dir.id,host,overlay,map,measurements:new Map()});
  }
  function drawMaps(chain,live) {
    let start=chain.findIndex(entry=>entry.id===mapRoot);
    if(start<0){mapRoot=chain[0].id;start=0;}
    const path=chain.slice(start);
    let keep=0;
    while(keep<levels.length && keep<path.length && levels[keep].id===path[keep].id)keep++;
    trimLevels(keep);
    for(const dir of path.slice(keep))createLevel(dir);
    const now=performance.now();
    for(const [index,dir] of path.entries()) {
      const level=levels[index], child=levels[index+1];
      const items=dir.filhos.map(normalized);
      if(dir.total>items.length){
        const bytes=dir.bytes-items.reduce((sum,item)=>sum+item.bytes,0);
        items.push({id:'resto',nome:'Demais itens',kind:'group',bytes:Math.max(0,bytes)});
      }
      const measurements=new Map();
      for(const item of items){
        const last=level.measurements.get(item.id);
        const lastChange=live && item.bytes>(last?.bytes || 0) ? now : (last?.lastChange ?? -Infinity);
        item.active=live && now-lastChange<500;
        measurements.set(item.id,{bytes:item.bytes,lastChange});
      }
      level.measurements=measurements;
      if(!child && selection)selection=items.find(item=>item.id===selection.id) || selection;
      level.map.atualizar(items,{
        modo:'tamanho', nivel:start+index, emLeitura:live, selecionado:child ? child.id : selection?.id,
        submapa:child && {id:child.id,camada:child.overlay}
      });
    }
    byId('scan-zoom').hidden=current===mapRoot;
  }
  function draw() {
    const state=scanner.estado(), live=state.fase === 'lendo', hasRoot=Boolean(state.nome);
    byId('scan-details').hidden=!hasRoot || !detailsOpen;
    byId('scan-toggle-details').setAttribute('aria-expanded',String(hasRoot && detailsOpen));
    byId('scan-empty').hidden=hasRoot;
    byId('scan-results').hidden=!hasRoot;
    byId('scan-map-tools').hidden=!hasRoot;
    byId('scan-counters').hidden=!hasRoot;
    byId('scan-stop').hidden=!live;
    byId('scan-choose').disabled=state.fase === 'escolhendo';
    const note=state.mensagem || '';
    byId('scan-note').hidden=!note;
    byId('scan-note').textContent=note;
    byId('scan-alternative').hidden=!fallback;
    byId('scan-state').textContent=({lendo:'Leitura em andamento',concluido:state.parcial?'Leitura parcial':'Leitura concluída',cancelado:'Leitura interrompida',erro:'Falha na leitura',escolhendo:'Selecionando pasta'})[state.fase] || '';
    if (!hasRoot) return;
    byId('volume-heading').hidden=false;
    byId('scan-sidebar-root').hidden=false;
    byId('scan-sidebar-name').textContent=state.nome;
    byId('scan-sidebar-root').title='Voltar para '+state.nome;
    byId('scan-bytes').textContent=formatBytes(state.bytes);
    byId('scan-files').textContent=quantity.format(state.arquivos);
    byId('scan-dirs').textContent=quantity.format(state.pastas);
    byId('scan-light').classList.toggle('reading', live);
    byId('crumb-volume').textContent=state.nome;
    let dir=scanner.pasta(current,{limite:pageSize});
    if (!dir) { current=0; dir=scanner.pasta(0,{limite:pageSize}); }
    const chain=chainFor(dir);
    byId('scan-up').disabled=dir.pai === null;
    byId('scan-map-total').hidden=dir.pai === null;
    byId('scan-map-total').textContent=formatBytes(dir.bytes);
    drawMaps(chain,live);
    drawCrumbs(chain);
    byId('scan-count').textContent=quantity.format(dir.total);
    page=Math.min(page,Math.max(0,Math.ceil(dir.total/pageSize)-1));
    const list=page?scanner.pasta(current,{offset:page*pageSize,limite:pageSize}):dir;
    const table=byId('scan-rows');
    const existing=new Map(Array.from(table.rows,row=>[row.dataset.id,row]));
    let index=0;
    const focus=document.activeElement?.closest('#scan-rows button');
    for(const entry of list.filhos){
      const item=normalized(entry);
      if(selection?.id===item.id)selection=item;
      const key=String(item.id);
      let tr=existing.get(key);
      if(!tr){
        tr=make('tr');tr.dataset.id=key;
        const td=make('td'),button=make('button',item.nome,'scan-file-name');
        button.dataset.id=key;td.append(button);tr.append(td,make('td'),make('td','','num'));
      }
      existing.delete(key);
      const button=tr.cells[0].firstChild;
      button.textContent=item.nome;button.title=item.nome;
      button.onclick=()=>select(item);button.ondblclick=()=>openItem(item);
      tr.classList.toggle('chosen',selection?.id===item.id);
      tr.cells[1].textContent=item.kind==='folder'?'Pasta':'Arquivo';tr.cells[2].textContent=formatBytes(item.bytes);
      if(table.rows[index]!==tr)table.insertBefore(tr,table.rows[index]||null);
      index++;
    }
    for(const stale of existing.values())stale.remove();
    if(!list.filhos.length){const tr=make('tr'),cell=make('td',live?'Lendo as primeiras entradas…':'Pasta sem itens visíveis.');cell.colSpan=3;tr.append(cell);table.append(tr);}
    if(focus && focus!==document.activeElement)table.querySelector('button[data-id="'+focus.dataset.id+'"]')?.focus({preventScroll:true});
    byId('scan-prev').parentElement.hidden=dir.total<=pageSize;
    byId('scan-prev').disabled=page===0;byId('scan-next').disabled=(page+1)*pageSize>=dir.total;
    byId('scan-page').textContent=quantity.format(page+1)+' de '+quantity.format(Math.ceil(dir.total/pageSize));
    const chosen=selection || {id:dir.id,nome:dir.nome,bytes:dir.bytes,kind:'folder'};
    byId('scan-name').textContent=chosen.nome;
    byId('scan-path').textContent=chain.map(e=>e.nome).concat(selection?[chosen.nome]:[]).join(' / ');
    byId('scan-item-size').textContent=formatBytes(chosen.bytes);
    const parentBytes=selection || dir.pai===null ? dir.bytes : chain.at(-2).bytes;
    byId('scan-share').textContent=parentBytes?percent.format(chosen.bytes/parentBytes):'—';
    byId('scan-open').hidden=chosen.kind!=='folder' || chosen.id===dir.id;
  }
  async function choose(alternativo=false) {
    setPage(true); fallback=false;
    try { await scanner.escolher({alternativo}); }
    catch { fallback=!alternativo; }
    if(!view.hidden) draw();
  }
  byId('nav-scan').onclick=()=>setPage(true);
  byId('scan-sidebar-root').onclick=()=>browse(0);
  byId('scan-choose').onclick=byId('scan-start-main').onclick=()=>void choose();
  byId('scan-alternative').onclick=()=>void choose(true);
  byId('scan-stop').onclick=()=>scanner.cancelar();
  byId('scan-open').onclick=()=>openItem(selection);
  byId('scan-toggle-details').onclick=()=>{
    detailsOpen=!detailsOpen;
    draw();
    if(detailsOpen)byId('scan-detail-close').focus();
  };
  byId('scan-detail-close').onclick=()=>{
    detailsOpen=false; draw();
    focusMap(true);
  };
  byId('scan-zoom').onclick=()=>{mapRoot=current;draw();focusMap();};
  function subir() {
    const pai=scanner.pasta(current,{limite:1})?.pai;
    if(pai!=null)browse(pai);
  }
  byId('scan-up').onclick=subir;
  byId('scan-prev').onclick=()=>{page--;draw();};
  byId('scan-next').onclick=()=>{page++;draw();};
  for (const id of ['nav-compare','nav-photos','nav-build','volumes'])
    byId(id).addEventListener('click',()=>{if(!view.hidden || !byId('historico-view').hidden)setPage(false);},true);
  if(location.hash==='#varredura')setPage(true);
  window.addEventListener('hashchange',()=>{
    if(location.hash==='#varredura')setPage(true);
    else if(location.hash==='#previa'){
      if(!view.hidden)setPage(false);
      byId('treemap').scrollIntoView({block:'center',behavior:'instant'});
      if(!matchMedia('(prefers-reduced-motion: reduce)').matches && byId('map-replay').getAttribute('aria-pressed')!=='true')byId('map-replay').click();
    }
  });
})();

/* historico-local.js */
(function () {
  'use strict';
  const el = id => document.getElementById(id);
  const h = id => el('hist-' + id);
  const view = el('historico-view');
  const panelLocal = ['http:', 'https:'].includes(location.protocol) &&
    ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname);
  const root = 'raiz';
  const pageSize = 80;
  const number = new Intl.NumberFormat('pt-BR', {maximumFractionDigits:1});
  const dayPattern = /^\d{4}-\d{2}-\d{2}$/;
  const dayLabel = day => day && dayPattern.test(day) ? day.split('-').reverse().join('/') : '—';
  const localTime = new Intl.DateTimeFormat('pt-BR', {hour:'2-digit', minute:'2-digit', second:'2-digit'});
  const hourLabel = iso => Number.isFinite(Date.parse(iso)) ? localTime.format(new Date(iso)) : '—';
  const bytes = value => {
    if (!Number.isFinite(value)) return '—';
    const units = ['B','KiB','MiB','GiB','TiB','PiB'];
    const unit = Math.min(units.length - 1, Math.floor(Math.log2(Math.max(1,Math.abs(value))) / 10));
    return number.format(value / 1024 ** unit) + ' ' + units[unit];
  };
  const deltaText = v => !Number.isFinite(v) ? '—' : (v > 0 ? '+' : v < 0 ? '−' : '') + bytes(Math.abs(v));
  function node(tag, text, cls) {
    const n = document.createElement(tag);
    if (text != null) n.textContent = text;
    if (cls) n.className = cls;
    return n;
  }
  function note(element, text) {
    element.textContent = text || '';
    element.hidden = !text;
  }
  function options(select, entries, selected) {
    const signature = JSON.stringify(entries);
    if (select.dataset.entries !== signature) {
      select.replaceChildren(...entries.map(([id, label]) => new Option(label, id)));
      select.dataset.entries = signature;
    }
    select.value = selected || '';
  }
  function token() {
    if (!panelLocal) return '';
    let key = new URLSearchParams(location.hash.slice(1)).get('chave');
    try { key ||= sessionStorage.getItem('estrato-chave'); } catch {}
    return /^[\da-f]{64}$/i.test(key || '') ? key : '';
  }
  let credential = token();
  let volumes = [], volumeId = '', dates = [], first = '', last = '', peakDate = '';
  let folder = root, mode = 'tamanho', offset = 0, comparison = null, selected = null;
  let tab = 'fotos', watch = null, pendingWrite = false, timer = 0, lastCapture = '';
  let version = 0, mapRequest = 0, detailRequest = 0, searchRequest = 0, inventoryRequest = 0;
  let viewLoaded = false, peakLoading = false, previousCrumb = '', inspectorOpen = false;
  const volume = () => volumes.find(v => v.id === volumeId);
  const comparing = () => first !== last;
  const liveMap = window.EstratoMapaBlocos.criar(h('mapa-vivo'), {formatarBytes:bytes});
  let measured = new Map();
  // A folder clicked on the map opens inside its own block, one nested map per level,
  // as in Escanear pasta. levels[0] is the folder at the top of the map; the last
  // level is the current folder shown in the table and the details.
  const levels = [];
  // Levels of a reload still in progress. Another change of dates or of mode restarts from them.
  let reloading = null;
  function mapOptions(index) {
    const open = item => openFrom(index, item);
    return {formatarBytes:bytes, pastasExpansiveis:true, aoSelecionar:open, aoAbrir:open, aoSubir:subir};
  }
  const map = window.EstratoMapaBlocos.criar(h('mapa'), mapOptions(0));
  function trimLevels(count) {
    while (levels.length > count) {
      const level = levels.pop();
      if (level.overlay) { level.map.destruir(); level.overlay.remove(); }
    }
  }
  function addLevel(id, name) {
    const index = levels.length, parent = levels[index - 1];
    if (!parent) { const level = {id:String(id), nome:name, map, host:h('mapa'), overlay:null, data:null, offset:0}; levels.push(level); return level; }
    const overlay = node('div', null, 'scan-ramo hist-ramo'), host = node('div', null, 'scan-ramo-mapa');
    overlay.id = 'hist-ramo-' + index;
    overlay.setAttribute('role', 'group');
    overlay.setAttribute('aria-label', 'Conteúdo de ' + (name || 'pasta'));
    overlay.hidden = true;
    overlay.append(host);
    parent.host.append(overlay);
    const level = {id:String(id), nome:name, map:window.EstratoMapaBlocos.criar(host, mapOptions(index)), host, overlay, data:null, offset:0};
    levels.push(level);
    return level;
  }
  function mapItems(data) {
    return (data.itens || []).map(i=>({id:i.id,nome:i.nome,bytes:i.depois,delta:i.delta,kind:i.tipo==='pasta'?'folder':'group',entry:i}));
  }
  function drawLevel(index) {
    const level = levels[index], child = levels[index + 1];
    if (!level?.data) return;
    const data = level.data;
    level.map.atualizar(mapItems(data), {
      modo:mode, comparacao:comparing(), nivel:index, selecionado:child ? child.id : null,
      pesoTotal:mode==='tamanho' ? data.pesoTotalTamanho ?? data.fimBytes : data.pesoTotalVariacao,
      submapa:child ? {id:child.id, camada:child.overlay} : null
    });
  }
  function openFrom(index, item) {
    const entry = item.entry;
    if (entry.tipo === 'pasta') {
      if (String(levels[index + 1]?.id) === String(entry.id)) collapseTo(index);
      else void openChild(index, entry);
      return;
    }
    if (index < levels.length - 1) collapseTo(index);
    selectItem(entry, true);
  }
  function collapseTo(index) {
    if (!levels[index]?.data) return;
    ++mapRequest; ++detailRequest;
    trimLevels(index + 1);
    const level = levels[index];
    folder = level.id; offset = level.offset; comparison = level.data; inspectorOpen = true;
    clearSearch(); drawLevel(index); drawPanel(level.data); showFolder(level.data);
  }
  async function openChild(index, entry) {
    if (!levels[index]?.data) return;
    // Without room inside the block, the folder takes the whole map.
    if (!levels[index].map.comporta(entry.id)) { browse(entry.id); return; }
    trimLevels(index + 1);
    const request = ++mapRequest; ++detailRequest;
    folder = String(entry.id); offset = 0; inspectorOpen = true;
    clearSearch();
    const level = addLevel(entry.id, entry.nome);
    try {
      level.data = await api('discos/comparar', {volume:volumeId, antes:first, depois:last, pasta:folder, offset:0, limite:pageSize, ordem:mode});
      if (view.hidden || request !== mapRequest) return;
      comparison = level.data;
      drawLevel(index); drawLevel(index + 1); drawPanel(level.data); showFolder(level.data);
    } catch (e) {
      if (view.hidden || request !== mapRequest) return;
      trimLevels(index + 1);
      folder = levels[index].id; offset = levels[index].offset; comparison = levels[index].data;
      drawLevel(index); drawPanel(comparison);
      note(h('erro'), e.message);
    }
  }
  async function api(route, query, body) {
    if (!credential || !panelLocal) throw Error('Reabra o painel pelo ícone do DatFrag na bandeja.');
    const path = '/api/' + route + (query ? '?' + new URLSearchParams(query) : '');
    const headers = {'X-Estrato-Token':credential};
    if (body) headers['Content-Type'] = 'application/json';
    const response = await fetch(path, {
      method:body ? 'POST' : 'GET', body:body ? JSON.stringify(body) : undefined,
      headers, credentials:'omit', cache:'no-store', redirect:'error'
    });
    if (response.status === 401 || response.status === 403) {
      credential = '';
      try { sessionStorage.removeItem('estrato-chave'); } catch {}
      clearPrivate();
      h('conexao').hidden = false;
      throw Error('A conexão expirou. Reabra o painel pela bandeja do Windows.');
    }
    let data;
    try { data = await response.json(); } catch { throw Error('O coletor local não respondeu com dados do DatFrag.'); }
    if (!response.ok || data?.ok === false) throw Error(data?.erro || data?.mensagem || 'A operação falhou no coletor local.');
    return data;
  }
  function clearSearch() {
    ++searchRequest;
    h('resultados').replaceChildren();
    h('resultados').hidden = true;
  }
  function clearMap() {
    ++mapRequest;
    ++detailRequest;
    comparison = null;
    selected = null;
    watch = null;
    peakLoading = false;
    trimLevels(0);
    map.atualizar([]);
    h('linhas').replaceChildren();
    h('serie').replaceChildren();
    h('amostras').replaceChildren();
    h('detalhe').hidden = true;
    h('subir').disabled = true;
    for (const id of ['caminho','contagem','nome','selecao','inicial','final','delta','picos-status','estimativa']) h(id).textContent = '';
    h('paginacao').hidden = true;
    note(h('cobertura'), '');
  }
  function clearPrivate() {
    ++version;
    ++inventoryRequest;
    volumes = []; dates = []; volumeId = ''; first = ''; last = ''; peakDate = '';
    folder = root; offset = 0; lastCapture = ''; viewLoaded = false; reloading = null;
    clearMap(); clearSearch();
    for (const id of ['volume','antes','depois']) options(h(id), [], '');
    h('dia-picos').value = ''; h('termo').value = '';
    h('capacidade').textContent = ''; h('agenda').textContent = '';
    h('andamento').textContent = ''; h('dados').hidden = true;
    measured.clear(); liveMap.atualizar([]); h('leitura').hidden = true;
    if (!view.hidden) el('crumb-volume').textContent = 'Meus discos';
  }
  const volumeLabel = v => v.nome && v.nome !== v.raiz ? v.nome + ' (' + v.raiz + ')' : v.raiz;
  function resetFolder() {
    folder = root; offset = 0; inspectorOpen=false; reloading = null;
    clearMap(); clearSearch();
    h('termo').value = '';
  }
  function renderVolume(activeCapture) {
    const v = volume();
    h('dados').hidden = false;
    options(h('volume'), volumes.map(v=>[v.id,volumeLabel(v)]), volumeId);
    h('volume').disabled = !volumes.length || pendingWrite;
    const busy = !!activeCapture && activeCapture.volume === volumeId;
    const ready = v?.disponivel === true;
    el('crumb-volume').textContent = v ? volumeLabel(v) : 'Meus discos';
    h('capacidade').textContent = ready ? bytes(v.livre) + ' livres de ' + bytes(v.capacidade) : v ? 'Volume desconectado' : 'Nenhum volume disponível';
    h('agenda').textContent = v?.monitorado ? 'Fotografias diárias ativas na bandeja' : 'Fotografias diárias desativadas';
    h('monitorar').textContent = v?.monitorado ? 'Pausar fotografias diárias' : 'Ativar fotografias diárias';
    h('monitorar').disabled = pendingWrite || !v || (!ready && !v.monitorado);
    h('capturar').disabled = pendingWrite || !ready || !!activeCapture;
    const progress = busy ? 'Lendo ' + v.raiz + ' · ' + bytes(activeCapture.bytes) + ' · ' +
      number.format(activeCapture.arquivos) + ' arquivos · ' + number.format(activeCapture.pastas) + ' pastas' : '';
    note(h('andamento'), progress || v?.erro || '');
    h('leitura').hidden = !busy;
    h('interromper').hidden = !busy;
    h('interromper').disabled = pendingWrite;
    if (busy) {
      const items = (activeCapture.itens || []).map(i=>({id:i.id, nome:i.nome, bytes:i.bytes, kind:'folder', active:i.bytes > (measured.get(i.id) || 0)}));
      liveMap.atualizar(items,{modo:'tamanho',emLeitura:true,pesoTotal:activeCapture.bytes});
      measured = new Map(items.map(i=>[i.id,i.bytes]));
    } else { measured.clear(); liveMap.atualizar([]); }
    h('analise').hidden = !dates.length;
    note(h('sem-foto'), dates.length ? '' : busy ? 'A primeira fotografia aparecerá aqui ao concluir a leitura.' :
      v ? 'Ainda não há fotografias deste disco. Ative a coleta diária ou escolha Fotografar agora.' : 'Conecte um disco para começar.');
  }
  function renderDates() {
    const entries = dates.map(d=>[d,dayLabel(d)]);
    options(h('antes'), entries, first);
    options(h('depois'), entries, last);
    for (const option of h('depois').options) option.disabled = option.value < first;
    h('variacao').disabled = !comparing();
    if (!comparing()) mode = 'tamanho';
    h('dia-picos').value = peakDate;
  }
  async function inventory(force = false) {
    if (view.hidden || !credential) return;
    const request = ++inventoryRequest;
    try {
      const state = await api('discos');
      if (view.hidden || request !== inventoryRequest) return;
      const oldVolume = volumeId, oldFirst = first, oldLast = last, oldDates = dates.join(',');
      volumes = state.volumes || [];
      if (!volume()) volumeId = (volumes.find(v=>v.monitorado) || volumes[0])?.id || '';
      if (oldVolume !== volumeId) { resetFolder(); first = ''; last = ''; peakDate = ''; }
      dates = [...new Set((volume()?.datas || []).filter(d=>dayPattern.test(d)))].sort();
      if (!dates.includes(last) || (oldFirst === oldLast && dates.length === 2 && dates.join(',') !== oldDates)) last = dates.at(-1) || '';
      if (!dates.includes(first)) first = dates.at(-2) || dates[0] || '';
      if (!peakDate || (peakDate === oldLast && last !== oldLast)) peakDate = last;
      renderVolume(state.captura);
      renderDates();
      const capture = state.captura?.volume || '';
      const changed = force || !viewLoaded || oldVolume !== volumeId || oldDates !== dates.join(',') ||
        (lastCapture === volumeId && !capture);
      lastCapture = capture; viewLoaded = true;
      if (dates.length && changed) await loadMap();
      else if (tab === 'picos' && selected?.tipo === 'pasta' && !pendingWrite && !peakLoading) await loadPeaks(false);
    } catch (e) {
      if (!view.hidden && (request === inventoryRequest || !credential)) note(h('erro'), e.message);
    }
  }
  async function chooseVolume(id) {
    ++version; ++inventoryRequest;
    volumeId = id; dates = []; first = ''; last = ''; peakDate = '';
    resetFolder(); h('analise').hidden = true; h('dia-picos').value = '';
    note(h('erro'), '');
    await inventory(true);
  }
  function setDates(start, end) {
    first = start; last = end;
    if (first > last) last = first;
    peakDate = last; offset = 0;
    clearSearch(); renderDates(); void loadMap();
  }
  function browse(id) {
    if (!id) return;
    trimLevels(0); reloading = null;
    folder = String(id); offset = 0; inspectorOpen=true;
    clearSearch(); void loadMap();
  }
  function showFolder(data) {
    if(inspectorOpen)selectItem({id:data.pasta, nome:data.nome, caminho:data.caminho, tipo:'pasta',
      antes:data.inicioBytes, depois:data.fimBytes, parcialAntes:data.parcialAntes, parcialDepois:data.parcialDepois,
      delta:!data.parcialAntes && !data.parcialDepois && Number.isFinite(data.fimBytes) && Number.isFinite(data.inicioBytes) ?
        data.fimBytes - data.inicioBytes : null}, false);
  }
  // Reloads every open level, so the nesting survives a change of dates or of mode.
  // A level that no longer exists in the chosen photos closes along with those below it.
  async function loadMap() {
    const chain = levels.length ? levels.map(l=>({id:l.id, nome:l.nome, offset:l.offset})) : reloading || [{id:folder}];
    chain.at(-1).offset = offset;
    reloading = chain;
    clearMap();
    if (!volumeId || !first || !last) return;
    const request = mapRequest;
    h('caminho').textContent = 'Carregando fotografia…';
    const results = await Promise.allSettled(chain.map(c=>api('discos/comparar',
      {volume:volumeId, antes:first, depois:last, pasta:c.id, offset:c.offset || 0, limite:pageSize, ordem:mode})));
    if (view.hidden || request !== mapRequest) return;
    for (const [i, result] of results.entries()) {
      if (result.status !== 'fulfilled') {
        if (i === 0) {
          h('caminho').textContent = '';
          note(h('erro'), result.reason?.message || String(result.reason));
          if (folder !== root) { h('subir').disabled = false; h('subir').textContent = 'Voltar à raiz'; }
          return;
        }
        break;
      }
      const level = addLevel(chain[i].id, chain[i].nome);
      level.data = result.value; level.offset = chain[i].offset || 0;
    }
    reloading = null;
    const current = levels.at(-1);
    folder = current.id; offset = current.offset; comparison = current.data;
    levels.forEach((_, i)=>drawLevel(i));
    drawPanel(comparison);
    showFolder(comparison);
  }
  function drawPanel(data) {
    const items = data.itens || [];
    const partial = comparing() && (data.parcialAntes || data.parcialDepois || items.some(i=>!Number.isFinite(i.delta)));
    h('caminho').textContent = data.caminho;
    h('subir').textContent = 'Pasta acima';
    h('subir').disabled = !data.pai && levels.length < 2;
    h('ampliar').hidden = levels.length < 2;
    h('tamanho').setAttribute('aria-pressed', String(mode === 'tamanho'));
    h('variacao').setAttribute('aria-pressed', String(mode === 'variacao'));
    h('legenda').hidden = !comparing();
    const notes = [];
    if (!comparing()) notes.push('Uma fotografia selecionada. A variação aparece ao comparar duas datas.');
    if (partial) notes.push('A leitura foi parcial. O traço indica variação indeterminada.');
    else if (!comparing() && data.parcialDepois) notes.push('Esta fotografia tem leitura parcial.');
    if (data.total > items.length) notes.push('O mapa mostra os itens desta página.');
    note(h('cobertura'), notes.join(' '));
    h('contagem').textContent = number.format(data.total) + (data.total === 1 ? ' item' : ' itens');
    h('linhas').replaceChildren(...items.map(item=>{
      const row = node('tr');
      const cell = node('td'), button = node('button', item.nome);
      button.type = 'button';
      button.onclick = ()=>selectItem(item,true);
      row.dataset.id = String(item.id);
      cell.append(button);
      row.append(cell, node('td',comparing()?bytes(item.antes):'—','num'), node('td',bytes(item.depois),'num'), node('td',comparing()?deltaText(item.delta):'—','num'));
      return row;
    }));
    if (!items.length) {
      const row=node('tr'), cell=node('td','Nenhuma entrada nesta pasta.'); cell.colSpan=4; row.append(cell); h('linhas').append(row);
    }
    h('paginacao').hidden = data.total <= pageSize;
    h('pagina').textContent = number.format(1 + Math.floor(offset/pageSize)) + ' de ' + number.format(Math.ceil(data.total/pageSize));
    h('prev').disabled = offset === 0;
    h('next').disabled = offset + pageSize >= data.total;
  }
  function selectItem(item, scroll) {
    ++detailRequest;
    selected = item; watch = null; peakLoading = false; inspectorOpen=true;
    h('detalhe').hidden = false;
    h('nome').textContent = item.nome || volume()?.raiz;
    h('selecao').textContent = item.caminho || [comparison.caminho.replace(/[\\/]+$/,''),item.nome].join('\\');
    h('inicial').textContent = comparing() ? bytes(item.antes) : '—';
    h('final').textContent = bytes(item.depois);
    h('delta').textContent = comparing() ? deltaText(item.delta) : '—';
    h('delta').dataset.sinal = comparing() && Number.isFinite(item.delta) ?
      item.delta > 0 ? 'positivo' : item.delta < 0 ? 'negativo' : '' : '';
    note(h('estimativa'),item.parcialAntes || item.parcialDepois ? 'Leitura parcial nesta pasta.' : '');
    h('abrir').hidden = item.tipo !== 'pasta' || String(item.id) === String(folder);
    h('tab-picos').disabled = item.tipo !== 'pasta' || String(item.id) === root;
    if (h('tab-picos').disabled) tab = 'fotos';
    (levels.at(-1)?.map || map).selecionar(item.id);
    for (const row of h('linhas').rows) row.classList.toggle('chosen', row.dataset.id === String(item.id));
    void showTab(tab);
    if (scroll) h('detalhe').scrollIntoView({block:'nearest'});
  }
  // Preserve the elapsed time between measurements. A long idle interval stays empty.
  function chart(host, points, format, peak, bounds) {
    if (!points.length) return;
    const start = bounds ? bounds[0] : points[0].x;
    const end = bounds ? bounds[1] : points.at(-1).x;
    const slots = 80, buckets = new Map();
    let max = 0;
    for (const point of points) {
      const bin = end === start ? 0 : Math.max(0, Math.min(slots - 1, Math.round((point.x - start) * (slots - 1) / (end - start))));
      if (!buckets.has(bin) || buckets.get(bin).y < point.y) buckets.set(bin, point);
      max = Math.max(max,point.y);
    }
    const plot = node('div',null,peak ? 'hist-grafico pico' : 'hist-grafico');
    plot.setAttribute('role','img');
    plot.setAttribute('aria-label', points.length + ' medições. Maior tamanho ' + bytes(max) + '.');
    for (const [bin,point] of buckets) {
      const marker = node('i');
      marker.style.left = (100 * bin / slots) + '%';
      marker.style.width = (100 / slots) + '%';
      marker.style.height = (max ? point.y * 100 / max : 0) + '%';
      marker.title = format(point.x) + ' · ' + bytes(point.y) + (point.partial ? ' · parcial' : '');
      plot.append(marker);
    }
    const axis = node('div', null, 'hist-eixo');
    axis.append(node('span',format(start)), node('span',start === end ? '' : format(end)));
    host.append(plot,axis);
  }
  async function showSeries() {
    const request = ++detailRequest;
    const host = h('serie');
    if (selected.tipo !== 'pasta') {
      host.textContent = 'Este grupo reúne os arquivos diretamente nesta pasta. O histórico diário está disponível nas pastas.';
      return;
    }
    host.textContent = 'Carregando medições…';
    try {
      const data = await api('discos/serie',{volume:volumeId,pasta:selected.id});
      if (request !== detailRequest || view.hidden) return;
      const all = (data.pontos || []).filter(p=>dayPattern.test(p.data) && p.data >= first && p.data <= last);
      const points = all.filter(p=>Number.isFinite(p.bytes)).map(p=>({x:Date.parse(p.data+'T00:00:00Z'),y:p.bytes,partial:p.parcial})).sort((a,b)=>a.x-b.x);
      host.replaceChildren(node('p',points.length === 0 ? 'Nenhuma medição diária desta pasta no período.' :
        points.length === 1 ? 'Uma medição no período.' : number.format(points.length) + ' medições no período.'));
      chart(host,points,x=>dayLabel(new Date(x).toISOString().slice(0,10)),false,[Date.parse(first+'T00:00:00Z'),Date.parse(last+'T00:00:00Z')]);
      if (all.some(p=>p.parcial || !Number.isFinite(p.bytes))) host.append(node('p','O período inclui fotografias com cobertura parcial.'));
    } catch (e) { if (request === detailRequest) host.textContent = e.message; }
  }
  async function loadPeaks(loading) {
    if (!selected || selected.tipo !== 'pasta' || String(selected.id) === root || !peakDate) return;
    const request = ++detailRequest;
    const host = h('amostras');
    const query = {volume:volumeId,pasta:selected.id};
    peakLoading = true;
    if (loading) {
      h('picos-status').textContent = 'Consultando monitoramento…';
      h('watch').hidden = true; host.replaceChildren();
    }
    try {
      const [status,day] = await Promise.all([api('picos/estado',query),api('picos/dia',{...query,data:peakDate})]);
      if (request !== detailRequest || view.hidden) return;
      watch = status;
      h('picos-status').textContent = status.ativo ?
        status.pronto ? 'Monitoramento ativo · ' + bytes(status.atualBytes) + ' na última medição.' : 'Monitoramento ativo · medindo a pasta.' :
        'Monitoramento de builds desativado nesta pasta.';
      if (status.mensagem) h('picos-status').textContent += ' ' + status.mensagem;
      h('watch').hidden = false;
      h('watch').disabled = pendingWrite || (!status.ativo && !volume()?.disponivel);
      h('watch').textContent = status.ativo ? 'Pausar monitoramento' : 'Monitorar picos nesta pasta';
      host.replaceChildren();
      const points = (day.pontos || []).filter(p=>Number.isFinite(p.bytes) && Number.isFinite(Date.parse(p.hora)))
        .map(p=>({x:Date.parse(p.hora),y:p.bytes})).sort((a,b)=>a.x-b.x);
      if (Number.isFinite(day.picoBytes)) {
        host.append(node('strong','Pico observado de ' + bytes(day.picoBytes) + ' às ' + hourLabel(day.horaPico)));
        chart(host,points,x=>hourLabel(x),true);
      } else host.append(node('p','Nenhum pico registrado em ' + dayLabel(peakDate) + '.'));
      if (!day.monitorado && !points.length) host.append(node('p','Ative o monitoramento antes do próximo build para registrar o uso temporário.'));
      else if (points.length) host.append(node('p',number.format(points.length) + (points.length === 1 ? ' medição registrada.' : ' medições registradas.')));
      if (day.parcial) host.append(node('p','Cobertura parcial neste dia.'));
      for (const msg of day.avisos || []) if (typeof msg === 'string') host.append(node('p',msg));
      const otherDays = (day.dias || []).map(d=>typeof d === 'string' ? d : d.data).filter(d=>dayPattern.test(d) && d!==peakDate).sort().reverse();
      if (otherDays.length) {
        const label = node('label','Outros dias com medições','hist-campo'), sel=node('select');
        sel.append(new Option('Escolher dia…',''),...otherDays.map(d=>new Option(dayLabel(d),d)));
        sel.onchange=()=>{if(sel.value){peakDate=sel.value; h('dia-picos').value=peakDate; void loadPeaks(true);}};
        label.append(sel); host.append(label);
      }
    } catch (e) {
      if (request === detailRequest) { h('picos-status').textContent=e.message; h('watch').hidden=true; host.replaceChildren(); }
    } finally { if(request===detailRequest)peakLoading=false; }
  }
  async function showTab(which) {
    tab = which;
    const peak = which === 'picos';
    h('tab-picos').setAttribute('aria-pressed',String(peak)); h('tab-fotos').setAttribute('aria-pressed',String(!peak));
    h('serie').hidden = peak; h('picos').hidden = !peak;
    peakLoading = false;
    if (peak) await loadPeaks(true); else await showSeries();
  }
  async function search(e) {
    e.preventDefault();
    clearSearch();
    const term = h('termo').value.trim(), request = searchRequest;
    if (!term) return;
    const host = h('resultados');
    host.hidden=false; host.textContent='Buscando nas fotografias selecionadas…';
    try {
      const results = await Promise.all([...new Set([last,first])].map(data=>api('discos/buscar',{volume:volumeId,data,nome:term,limite:50})));
      if (request!==searchRequest || view.hidden) return;
      const unique = new Map();
      for (const result of results) for (const item of result.itens || []) if(!unique.has(item.id))unique.set(item.id,item);
      const title = unique.size ? (results.some(r=>r.mais) ? 'Primeiros resultados' : 'Pastas encontradas') : 'Nenhuma pasta encontrada nas fotografias selecionadas.';
      host.replaceChildren(node('p',title));
      for (const item of unique.values()) {
        const button=node('button',item.caminho);
        button.onclick=()=>browse(item.id); host.append(button);
      }
    } catch(e) { if(request===searchRequest)host.textContent=e.message; }
  }
  async function findBuildFolder() {
    if (selected?.tipo==='pasta' && String(selected.id)!==root) {
      await showTab('picos');
      h('tab-picos').focus();
      return;
    }
    clearSearch();
    const request=searchRequest, host=h('resultados');
    host.hidden=false; host.textContent='Consultando pastas monitoradas…';
    try {
      const list=await api('picos');
      if(request!==searchRequest || view.hidden)return;
      const folders=list.filter(p=>p.volume===volumeId);
      host.replaceChildren(node('p',folders.length?'Pastas com monitoramento de builds':'Escolha no mapa ou na busca a pasta que recebe os arquivos do build.'));
      for(const f of folders){
        const button=node('button',f.caminho + (f.ativo?' · ativo':' · pausado'));
        button.onclick=()=>{tab='picos';browse(f.relativo);};host.append(button);
      }
      const target=node('button','Localizar pastas target');
      target.onclick=()=>{h('termo').value='target';tab='picos';h('busca').requestSubmit();};
      host.append(target);target.focus();
    } catch(e) { if(request===searchRequest)host.textContent=e.message; }
  }
  async function mutate(route,body,after) {
    if (pendingWrite) return;
    const scope=version;
    pendingWrite=true;
    for(const id of ['capturar','interromper','monitorar','watch','volume'])h(id).disabled=true;
    note(h('erro'),'');
    try {
      await api(route,null,body);
      if (scope===version && !view.hidden && after) await after();
    } catch(e) { if(!view.hidden)note(h('erro'),e.message); }
    finally {
      pendingWrite=false;
      if(!view.hidden && credential)await inventory(false);
    }
  }
  function enter() {
    if(view.hidden) previousCrumb = el('crumb-volume').textContent;
    view.hidden=false; el('comparison-view').hidden=true; el('scan-view').hidden=true;
    for(const id of ['volume-heading','volumes','scan-sidebar-root'])el(id).hidden=true;
    for(const id of ['nav-scan','nav-compare']) { el(id).classList.remove('active'); el(id).removeAttribute('aria-current'); }
    el('nav-historico').classList.add('active'); el('nav-historico').setAttribute('aria-current','page');
    el('crumb-volume').textContent = volume() ? volumeLabel(volume()) : 'Meus discos';
    document.querySelector('.topbar .demo').lastChild.textContent = 'Fotografias locais';
    credential = token() || credential;
    h('conexao').hidden=!!credential;
    if(!credential){ clearPrivate(); return; }
    const ready = inventory(true);
    clearInterval(timer);
    timer=setInterval(()=>{if(!document.hidden)void inventory();},4500);
    return ready;
  }
  window.addEventListener('estrato:sair-historico',()=>{
    if(view.hidden)return;
    view.hidden=true; ++version; ++inventoryRequest; ++mapRequest; ++detailRequest; ++searchRequest; clearInterval(timer);
    el('nav-historico').classList.remove('active'); el('nav-historico').removeAttribute('aria-current');
    el('crumb-volume').textContent=previousCrumb;
  });
  // The disk controls share the top line with the menu and start where it ends.
  const appMenu = document.querySelector('.app-menu');
  const menuEnd = ()=>document.documentElement.style.setProperty('--menu-fim', Math.ceil(appMenu.getBoundingClientRect().right) + 'px');
  if (appMenu && window.ResizeObserver) new ResizeObserver(menuEnd).observe(appMenu);
  h('volume').onchange = ()=>void chooseVolume(h('volume').value);
  h('monitorar').onclick = ()=>void mutate('discos/monitorar',{volume:volumeId,ativo:!volume().monitorado});
  h('capturar').onclick = ()=>void mutate('discos/capturar',{volume:volumeId},()=>inventory(true));
  h('interromper').onclick = ()=>void mutate('discos/interromper',{volume:volumeId},()=>inventory(true));
  h('antes').onchange=()=>setDates(h('antes').value,last);
  h('depois').onchange=()=>setDates(first,h('depois').value);
  h('tamanho').onclick=()=>{if(mode!=='tamanho'){mode='tamanho';offset=0;void loadMap();}};
  h('variacao').onclick=()=>{if(mode!=='variacao'){mode='variacao';offset=0;void loadMap();}};
  function subir() {
    if (levels.length > 1) { collapseTo(levels.length - 2); return; }
    if (!h('subir').disabled) browse(comparison?.pai || root);
  }
  h('subir').onclick=subir;
  h('abrir').onclick=()=>{if(selected?.tipo!=='pasta')return; if(levels.length)void openChild(levels.length-1,selected); else browse(selected.id);};
  h('ampliar').onclick=()=>browse(folder);
  h('fechar').onclick=()=>{
    ++detailRequest; inspectorOpen=false; selected=null; watch=null; peakLoading=false;
    h('detalhe').hidden=true; (levels.at(-1)?.map || map).selecionar(null);
    for(const row of h('linhas').rows)row.classList.remove('chosen');
    (h('mapa').querySelector('button[tabindex="0"]') || h('tamanho')).focus({preventScroll:true});
  };
  h('prev').onclick=()=>{offset=Math.max(0,offset-pageSize);void loadMap();};
  h('next').onclick=()=>{offset+=pageSize;void loadMap();};
  h('busca').onsubmit=search;
  h('termo').addEventListener('input',clearSearch);
  h('tab-fotos').onclick=()=>void showTab('fotos');
  h('tab-picos').onclick=()=>void showTab('picos');
  h('dia-picos').onchange=()=>{if(dayPattern.test(h('dia-picos').value)){peakDate=h('dia-picos').value;void loadPeaks(true);}};
  h('watch').onclick=()=>{if(watch && selected)void mutate('picos/monitorar',{volume:volumeId,pasta:String(selected.id),ativo:!watch.ativo},()=>loadPeaks(true));};
  for(const id of ['nav-historico','hist-do-scan'])el(id).onclick=enter;
  // Demonstration navigation stays in the demonstration. Folder scans and
  // the local dashboard use the tray-backed photo and build shortcuts.
  document.addEventListener('click',async e=>{
    if(view.hidden && !el('comparison-view').hidden)return;
    const button=e.target.closest('#nav-photos,#nav-build');
    if(!button)return;
    e.preventDefault(); e.stopPropagation();
    if(view.hidden)await enter();
    if(view.hidden || !credential)return;
    if(h('analise').hidden) { h('monitorar').focus(); return; }
    if(button.id==='nav-photos')h('antes').focus();
    else await findBuildFolder();
  },true);
  window.addEventListener('hashchange',()=>{
    if(location.hash==='#historico' || new URLSearchParams(location.hash.slice(1)).has('chave'))enter();
    else if(location.hash==='#previa' && !view.hidden)el('nav-compare').click();
  });
  document.addEventListener('visibilitychange',()=>{if(!document.hidden && !view.hidden && credential)void inventory();});
  if(!['#varredura','#previa','#demo'].includes(location.hash)) enter();
})();
