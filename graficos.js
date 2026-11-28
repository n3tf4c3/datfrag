(function () {
  'use strict';

  const ns = 'http://www.w3.org/2000/svg';
  const desenhos = new WeakMap();
  const formatador = new Intl.NumberFormat('pt-BR', { maximumFractionDigits: 1 });
  const formatoEixo = new Intl.NumberFormat('pt-BR', { maximumFractionDigits: 3 });
  const dataCurta = new Intl.DateTimeFormat('pt-BR', { day: '2-digit', month: 'short', timeZone: 'UTC' });
  const dataCompleta = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'long', timeZone: 'UTC' });
  const corPadrao = '#cf6b48';
  const tinta = '#3c423c';
  const secundaria = '#666e66';
  const grade = '#d4d9cf';
  let contadorId = 0;

  const observador = typeof ResizeObserver === 'function' ? new ResizeObserver((entradas) => {
    for (const entrada of entradas) {
      const desenho = desenhos.get(entrada.target);
      if (!desenho) continue;
      const largura = Math.round(entrada.target.clientWidth);
      if (largura > 0 && largura !== desenho.largura) desenho.renderizar(largura);
    }
  }) : null;

  function svgElemento(tag, atributos, texto) {
    const elemento = document.createElementNS(ns, tag);
    for (const [nome, valor] of Object.entries(atributos || {})) {
      if (valor != null) elemento.setAttribute(nome, String(valor));
    }
    if (texto !== undefined) elemento.textContent = texto;
    return elemento;
  }

  function adicionar(pai, tag, atributos, texto) {
    const elemento = svgElemento(tag, atributos, texto);
    pai.appendChild(elemento);
    return elemento;
  }

  function desenharEm(container, funcao) {
    if (!container) return;
    const desenho = {
      largura: 0,
      renderizar(largura) {
        desenho.largura = largura;
        funcao(largura);
      }
    };
    desenhos.set(container, desenho);
    desenho.renderizar(Math.round(container.clientWidth) || 420);
    if (observador) observador.observe(container);
  }

  function bytes(valor) { return formatador.format(valor) + ' GiB'; }

  function data(iso, longa) {
    const instante = new Date(iso + 'T12:00:00Z');
    if (!Number.isFinite(instante.getTime())) return String(iso);
    if (longa) return dataCompleta.format(instante);
    return dataCurta.format(instante).replace(' de ', ' ').replace('.', '');
  }

  function hora(minuto) {
    return String(Math.floor(minuto / 60)).padStart(2, '0') + ':' + String(Math.round(minuto % 60)).padStart(2, '0');
  }

  function dominio(valores) {
    let minimo = Infinity;
    let maximo = -Infinity;
    for (const valor of valores) {
      minimo = Math.min(minimo, valor);
      maximo = Math.max(maximo, valor);
    }
    const amplitude = maximo - minimo;
    const margem = Math.max(amplitude * 0.08, maximo * 0.012, 0.1);
    const base = Math.max(0, minimo - margem);
    const topo = maximo + margem;
    const passoBruto = (topo - base) / 3;
    const unidade = 10 ** Math.floor(Math.log10(passoBruto));
    const passo = ([1, 2, 2.5, 5, 10].find(v => v * unidade >= passoBruto) || 10) * unidade;
    const inferior = Math.floor(base / passo) * passo;
    const superior = Math.max(inferior + passo, Math.ceil(topo / passo) * passo);
    const linhas = Math.round((superior - inferior) / passo);
    return { inferior, superior, ticks: Array.from({ length: linhas + 1 }, (_, i) => inferior + i * passo) };
  }

  function linha(pontos, suave) {
    let caminho = 'M ' + pontos[0].x + ' ' + pontos[0].y;
    for (let i = 1; i < pontos.length; i++) {
      const atual = pontos[i];
      if (suave) {
        const anterior = pontos[i - 1];
        const distancia = (atual.x - anterior.x) * 0.35;
        caminho += ' C ' + (anterior.x + distancia) + ' ' + anterior.y + ' ' + (atual.x - distancia) + ' ' + atual.y + ' ' + atual.x + ' ' + atual.y;
      } else {
        caminho += ' L ' + atual.x + ' ' + atual.y;
      }
    }
    return caminho;
  }

  function criarRaiz(container, largura, altura, descricao) {
    const svg = svgElemento('svg', {
      xmlns: ns, viewBox: '0 0 ' + largura + ' ' + altura,
      width: '100%', height: altura, role: 'group', 'aria-label': descricao,
      style: 'display:block;width:100%;overflow:visible;font-family:inherit;font-variant-numeric:tabular-nums;user-select:none'
    });
    container.replaceChildren(svg);
    return svg;
  }

  function rotulo(svg, x, y, texto, ancora) {
    return adicionar(svg, 'text', { x, y, fill: secundaria, 'font-size': 10, 'font-weight': 500, 'text-anchor': ancora || 'middle' }, texto);
  }

  function vazio(container, largura, altura, mensagem) {
    const svg = criarRaiz(container, largura, altura, mensagem);
    rotulo(svg, largura / 2, altura / 2, mensagem);
  }

  function desenhar(container, largura, config) {
    const { itens, modoBuild, cor } = config;
    const altura = Math.max(95, Number(container.dataset.height) || (modoBuild ? 154 : 184));
    if (!itens.length) return vazio(container, largura, altura, 'Sem medições no período');
    const svg = criarRaiz(container, largura, altura, config.descricao);
    const grupoY = dominio(itens.map(item => item.valor));
    const rotulosY = grupoY.ticks.map(v => formatoEixo.format(v) + ' GiB');
    const caracteres = Math.max(...rotulosY.map(texto => texto.length));
    const esquerda = Math.max(44, caracteres * 5.6 + 11);
    const direita = Math.max(esquerda + 1, largura - 10);
    const topo = modoBuild ? 32 : 16;
    const fundo = altura - 23;
    const larguraUtil = direita - esquerda;
    const menorX = itens[0].tempo;
    const maiorX = itens[itens.length - 1].tempo;
    const x = t => maiorX === menorX ? (esquerda + direita) / 2 : esquerda + larguraUtil * (t - menorX) / (maiorX - menorX);
    const y = valor => fundo - (fundo - topo) * (valor - grupoY.inferior) / (grupoY.superior - grupoY.inferior);
    const pontos = itens.map(item => ({ x: x(item.tempo), y: y(item.valor) }));
    for (const [indice, tick] of grupoY.ticks.entries()) {
      const nivel = y(tick);
      adicionar(svg, 'line', { x1: esquerda, x2: direita, y1: nivel, y2: nivel, stroke: grade, 'stroke-dasharray': '2 4' });
      rotulo(svg, esquerda - 8, nivel + 3, rotulosY[indice], 'end');
    }

    const limiteRotulos = Math.max(2, Math.min(7, Math.floor(larguraUtil / 65) + 1));
    let ticks;
    if (modoBuild && itens.length > 1 && maiorX - menorX >= 600) {
      const passo = limiteRotulos >= 5 ? 360 : limiteRotulos >= 3 ? 720 : 1440;
      ticks = [{ tempo: menorX, texto: hora(menorX) }];
      for (let tempo = Math.ceil((menorX + 1) / passo) * passo; tempo < maiorX; tempo += passo) {
        if (x(tempo) - x(menorX) > 42 && x(maiorX) - x(tempo) > 42) ticks.push({ tempo, texto: hora(tempo) });
      }
      ticks.push({ tempo: maiorX, texto: hora(maiorX) });
    } else {
      const quantidade = Math.min(itens.length, limiteRotulos);
      ticks = Array.from({ length: quantidade }, (_, i) => {
        const item = itens[Math.round(i * (itens.length - 1) / Math.max(1, quantidade - 1))];
        return { tempo: item.tempo, texto: item.rotulo };
      });
    }
    ticks.forEach((tick, i) => {
      const ancora = ticks.length === 1 ? 'middle' : i === 0 ? 'start' : i === ticks.length - 1 ? 'end' : 'middle';
      rotulo(svg, x(tick.tempo), altura - 5, tick.texto, ancora);
    });

    const id = 'pulso-preenchimento-' + (++contadorId);
    const defs = adicionar(svg, 'defs');
    const gradiente = adicionar(defs, 'linearGradient', { id, x1: '0', x2: '0', y1: '0', y2: '1' });
    adicionar(gradiente, 'stop', { offset: '0%', 'stop-color': cor, 'stop-opacity': '.22' });
    adicionar(gradiente, 'stop', { offset: '100%', 'stop-color': cor, 'stop-opacity': '.025' });
    const curva = linha(pontos, !modoBuild);
    adicionar(svg, 'path', { d: curva + ' L ' + pontos[pontos.length - 1].x + ' ' + fundo + ' L ' + pontos[0].x + ' ' + fundo + ' Z', fill: 'url(#' + id + ')' });
    adicionar(svg, 'path', { d: curva, fill: 'none', stroke: cor, 'stroke-width': 2.5, 'stroke-linejoin': 'round', 'stroke-linecap': 'round' });

    let indiceDestaque = Math.max(0, itens.findIndex(i => i.tempo === config.selecionado));
    if (modoBuild) indiceDestaque = itens.reduce((melhor, v, i) => v.valor > itens[melhor].valor ? i : melhor, 0);
    const destaque = pontos[indiceDestaque];
    adicionar(svg, 'line', { x1: destaque.x, x2: destaque.x, y1: destaque.y, y2: fundo, stroke: cor, 'stroke-opacity': '.5', 'stroke-dasharray': '3 4' });
    adicionar(svg, 'circle', { cx: destaque.x, cy: destaque.y, r: 5, fill: cor, stroke: '#fff', 'stroke-width': 2 });
    if (modoBuild) {
      const titulo = 'Pico ' + itens[indiceDestaque].rotulo;
      const caixa = 75;
      const posX = Math.max(esquerda, Math.min(direita - caixa, destaque.x - caixa / 2));
      const posY = Math.max(1, destaque.y - 27);
      adicionar(svg, 'rect', { x: posX, y: posY, width: caixa, height: 19, rx: 5, fill: '#fcfcf8', stroke: cor, 'stroke-opacity': '.55' });
      adicionar(svg, 'text', { x: posX + caixa / 2, y: posY + 13, fill: tinta, 'font-size': 10, 'font-weight': 650, 'text-anchor': 'middle' }, titulo);
    }

    const dica = adicionar(svg, 'g', { visibility: 'hidden', 'pointer-events': 'none', 'aria-hidden': 'true' });
    const agulha = adicionar(dica, 'line', { y1: topo, y2: fundo, stroke: tinta, 'stroke-opacity': '.42', 'stroke-dasharray': '3 4' });
    const bola = adicionar(dica, 'circle', { r: 4.5, fill: cor, stroke: '#fff', 'stroke-width': 2 });
    const cartao = adicionar(dica, 'rect', { height: 21, rx: 5, fill: '#29322b' });
    const texto = adicionar(dica, 'text', { fill: '#fff', 'font-size': 10.5, 'font-weight': 550, 'text-anchor': 'middle' });
    const controle = adicionar(svg, 'rect', {
      x: esquerda, y: 0, width: larguraUtil, height: altura, fill: 'transparent', tabindex: 0,
      role: 'slider', 'aria-label': modoBuild ? 'Explorar medições por hora' : 'Selecionar um dia do histórico',
      'aria-orientation': 'horizontal', 'aria-valuemin': 1, 'aria-valuemax': itens.length,
      style: 'cursor:' + (modoBuild ? 'crosshair' : 'pointer') + ';outline-offset:-3px'
    });
    let ativo = indiceDestaque;
    function atualizarAria() {
      controle.setAttribute('aria-valuenow', String(ativo + 1));
      controle.setAttribute('aria-valuetext', itens[ativo].descricao + ', ' + bytes(itens[ativo].valor));
    }
    function revelar(indice) {
      ativo = indice;
      const p = pontos[indice];
      agulha.setAttribute('x1', p.x);
      agulha.setAttribute('x2', p.x);
      bola.setAttribute('cx', p.x);
      bola.setAttribute('cy', p.y);
      const legenda = itens[indice].rotulo + ' · ' + bytes(itens[indice].valor);
      const caixa = legenda.length * 6.25 + 14;
      const px = Math.max(1, Math.min(largura - caixa - 1, p.x - caixa / 2));
      const py = Math.max(1, p.y - 32);
      cartao.setAttribute('x', px);
      cartao.setAttribute('y', py);
      cartao.setAttribute('width', caixa);
      texto.setAttribute('x', px + caixa / 2);
      texto.setAttribute('y', py + 14);
      texto.textContent = legenda;
      dica.setAttribute('visibility', 'visible');
      atualizarAria();
    }
    function apontar(evento) {
      const zona = svg.getBoundingClientRect();
      if (!zona.width) return;
      const alvo = (evento.clientX - zona.left) * largura / zona.width;
      let maisPerto = 0;
      for (let i = 1; i < pontos.length; i++) {
        if (Math.abs(pontos[i].x - alvo) < Math.abs(pontos[maisPerto].x - alvo)) maisPerto = i;
      }
      revelar(maisPerto);
    }
    function escolher(reporFoco) {
      if (!config.onSelect) return;
      config.onSelect(itens[ativo].tempo);
      if (reporFoco && !controle.isConnected) {
        const atual = container.isConnected ? container : (container.id ? document.getElementById(container.id) : null);
        const novoControle = atual && atual.querySelector('[role=\"slider\"]');
        if (novoControle) novoControle.focus({ preventScroll: true });
      }
    }
    controle.addEventListener('pointermove', apontar);
    controle.addEventListener('pointerleave', () => { if (document.activeElement !== controle) dica.setAttribute('visibility', 'hidden'); });
    controle.addEventListener('focus', () => revelar(ativo));
    controle.addEventListener('blur', () => dica.setAttribute('visibility', 'hidden'));
    controle.addEventListener('click', evento => { apontar(evento); escolher(false); });
    controle.addEventListener('keydown', evento => {
      let proximo = ativo;
      if (evento.key === 'ArrowRight' || evento.key === 'ArrowUp') proximo++;
      else if (evento.key === 'ArrowLeft' || evento.key === 'ArrowDown') proximo--;
      else if (evento.key === 'Home') proximo = 0;
      else if (evento.key === 'End') proximo = itens.length - 1;
      else if (evento.key !== 'Enter' && evento.key !== ' ') return;
      evento.preventDefault();
      revelar(Math.min(itens.length - 1, Math.max(0, proximo)));
      escolher(true);
    });
    atualizarAria();
  }

  function historico(container, { dias, valores, inicio = 0, fim = dias.length - 1, cor, onSelect, selecionado = fim }) {
    const itens = [];
    for (let i = Math.max(0, inicio); i <= Math.min(dias.length - 1, fim); i++) {
      if (Number.isFinite(valores[i])) itens.push({ tempo: i, valor: valores[i], rotulo: data(dias[i], false), descricao: data(dias[i], true) });
    }
    desenharEm(container, largura => desenhar(container, largura, {
      itens, selecionado, onSelect, cor: cor || corPadrao, descricao: 'Histórico do espaço ocupado em GiB'
    }));
  }

  function build(container, { pontos = [], cor }) {
    const itens = pontos.filter(p => Number.isFinite(p.minuto) && Number.isFinite(p.valor)).map(p => ({
      tempo: p.minuto, valor: p.valor, rotulo: hora(p.minuto), descricao: hora(p.minuto)
    }));
    desenharEm(container, largura => desenhar(container, largura, {
      itens, modoBuild: true, cor: cor || corPadrao, descricao: 'Espaço observado durante o dia e pico de build'
    }));
  }

  function sparkline(container, valores, cor) {
    if (!container) return;
    const validos = valores.filter(Number.isFinite);
    desenhos.delete(container);
    if (observador) observador.unobserve(container);
    if (!validos.length) { container.replaceChildren(); return; }
    const largura = 76;
    const altura = 26;
    const min = Math.min(...validos);
    const max = Math.max(...validos);
    const pontos = validos.map((v, i) => ({
      x: validos.length > 1 ? 2 + (largura - 4) * i / (validos.length - 1) : largura / 2,
      y: min === max ? altura / 2 : 3 + (altura - 6) * (max - v) / (max - min)
    }));
    const svg = svgElemento('svg', { viewBox: '0 0 76 26', width: '100%', height: '100%', preserveAspectRatio: 'none', 'aria-hidden': 'true', style: 'display:block' });
    adicionar(svg, 'path', { d: linha(pontos, false), fill: 'none', stroke: cor || corPadrao, 'stroke-width': 1.7, 'vector-effect': 'non-scaling-stroke', 'stroke-linecap': 'round', 'stroke-linejoin': 'round' });
    if (pontos.length === 1) adicionar(svg, 'circle', { cx: pontos[0].x, cy: pontos[0].y, r: 2, fill: cor || corPadrao });
    container.replaceChildren(svg);
  }

  window.PulsoGraficos = { historico, build, sparkline };
})();
