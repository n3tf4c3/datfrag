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
