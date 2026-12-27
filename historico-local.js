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
