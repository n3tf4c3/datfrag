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
