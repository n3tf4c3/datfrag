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
