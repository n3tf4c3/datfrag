'use strict';
// Browser integration test. Only the HTTP service uses fixture data.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const {once} = require('node:events');
const {spawn} = require('node:child_process');
const {randomBytes} = require('node:crypto');
const project=path.resolve(__dirname,'..');
const parent=path.join(__dirname,'.temporarios');
const key=randomBytes(32).toString('hex');
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function until(get,what) {
  const timeout=Date.now()+12000;
  while(Date.now()<timeout) {const value=await get();if(value)return value;await delay(80);}
  throw Error('Tempo esgotado em '+what);
}
const days=['2025-03-20','2025-03-22'];
let monitored=false,watch=false,expired=false,slow=0;
const writes=[];
const mb=1024*1024;
const volumes=[{id:'fixture',raiz:'Q:\\',nome:'Laboratório',disponivel:true,capacidade:1024*mb,livre:730*mb,datas:days},
  {id:'one',raiz:'U:\\',nome:'Uma foto',disponivel:true,capacidade:128*mb,livre:64*mb,datas:days.slice(0,1)},
  {id:'new',raiz:'V:\\',nome:'Disco novo',disponivel:true,capacidade:128*mb,livre:128*mb,datas:[]}];
const folders={
  raiz:{nome:'Laboratório',pai:null,caminho:'Q:\\',child:'2',start:10,end:13},
  2:{nome:'Repo',pai:'raiz',caminho:'Q:\\Repo',child:'3',start:10,end:13},
  3:{nome:'target',pai:'2',caminho:'Q:\\Repo\\target',child:'4',small:'5',start:10,end:13},
  5:{nome:'mini',pai:'3',caminho:'Q:\\Repo\\target\\mini',start:0,end:0},
  4:{nome:'debug',pai:'3',caminho:'Q:\\Repo\\target\\debug',start:10,end:13}
};
const server=http.createServer(async(req,res)=>{
  try {
    const url=new URL(req.url,'http://127.0.0.1'), p=url.pathname, q=url.searchParams;
    if(!p.startsWith('/api/')){
      const name=p==='/'?'index.html':p.slice(1);
      const mime={'.html':'text/html','.js':'text/javascript','.css':'text/css','.svg':'image/svg+xml'}[path.extname(name)];
      if(!['index.html','estilo.css','interface.js','graficos.js','dados.js','instalacoes.js','reversao-demo.js','docs/branding/logo.svg'].includes(name)){res.writeHead(404);return res.end();}
      res.writeHead(200,{'Content-Type':mime+'; charset=utf-8'});return res.end(fs.readFileSync(path.join(project,name)));
    }
    function send(data,status=200){res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(data));}
    if(expired || req.headers['x-estrato-token']!==key)return send({erro:'Sessão expirada'},401);
    if(req.method==='POST'){
      let input='';for await (const part of req)input+=part;
      const body=JSON.parse(input);
      writes.push({p,body});
      if(p==='/api/picos/monitorar')watch=body.ativo;
      else if(p==='/api/discos/monitorar')monitored=body.ativo;
      else if(p!=='/api/discos/capturar')return send({},404);
      return send({ok:true});
    }
    if(p==='/api/discos')return send({volumes:volumes.map(v=>({...v,monitorado:v.id==='fixture' && monitored})),captura:null});
    if(p==='/api/discos/comparar'){
      const id=q.get('pasta'), f=folders[id], child=folders[f.child], same=q.get('antes')===q.get('depois');
      if(slow)await delay(slow);
      return send({pasta:id, nome:f.nome, caminho:f.caminho, pai:f.pai, inicioBytes:f.start*mb, fimBytes:(same?f.start:f.end)*mb,
        total:child?(f.small?2:1):0, itens:child?[...(f.small?[{id:f.small,nome:folders[f.small].nome,tipo:'pasta',antes:512,depois:512,delta:0}]:[]),{id:f.child,nome:child.nome,tipo:'pasta',antes:f.start*mb,depois:(same?f.start:f.end)*mb,delta:same?0:3*mb}]:[]});
    }
    if(p==='/api/discos/buscar')return send({itens:[{id:'3',nome:'target',caminho:folders['3'].caminho,bytes:13*mb}],mais:false});
    if(p==='/api/discos/serie')return send({pontos:days.map((data,i)=>({data,bytes:(i?13:10)*mb}))});
    if(p==='/api/picos/estado')return send({ativo:watch,pronto:watch,atualBytes:13*mb});
    if(p==='/api/picos')return send(watch?[{volume:'fixture',relativo:'3',caminho:folders['3'].caminho,ativo:true}]:[]);
    if(p==='/api/picos/dia'){
      const hit=q.get('data')==='2025-03-21', date='2025-03-21T12:00:00-04:00';
      return send({monitorado:watch,dias:['2025-03-21'],pontos:hit?[{hora:date,bytes:20*mb}]:[],picoBytes:hit?20*mb:null,horaPico:hit?date:null});
    }
    send({},404);
  } catch(e){res.writeHead(500);res.end(String(e));}
});
async function main(){
  fs.mkdirSync(parent,{recursive:true});
  const tmp=fs.mkdtempSync(path.join(parent,'painel-'));
  let browser,ws;
  try {
    server.listen(0,'127.0.0.1');await once(server,'listening');
    const origin='http://127.0.0.1:'+server.address().port;
    const edge=path.join(process.env['ProgramFiles(x86)'],'Microsoft','Edge','Application','msedge.exe');
    const profile=path.join(tmp,'perfil');
    browser=spawn(edge,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check',
      '--disable-background-networking','--disable-component-update','--disable-extensions','--disable-breakpad',
      '--disable-crash-reporter','--disable-sync','--window-size=1300,900','--remote-debugging-port=0',
      '--user-data-dir='+profile,'--disk-cache-dir='+path.join(tmp,'cache'),'about:blank'],{
      windowsHide:true,stdio:'ignore',cwd:tmp,env:{...process.env,TMP:tmp,TEMP:tmp,LOCALAPPDATA:tmp,APPDATA:tmp}});
    const activePort=path.join(profile,'DevToolsActivePort');
    const port=await until(()=>fs.existsSync(activePort)&&fs.readFileSync(activePort,'utf8').split(/\s/)[0],'inicialização do navegador');
    const tabs=await fetch('http://127.0.0.1:'+port+'/json/list').then(r=>r.json());
    const target=tabs.find(t=>t.type==='page');
    ws=new WebSocket(target.webSocketDebuggerUrl);await once(ws,'open');
    let seq=0;
    const pending=new Map(), errors=[];
    ws.onmessage=event=>{
      const msg=JSON.parse(event.data);
      if(msg.method==='Runtime.exceptionThrown')errors.push(msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text);
      if(pending.has(msg.id)){const {resolve,reject}=pending.get(msg.id);pending.delete(msg.id);if(msg.error)reject(Error(msg.error.message));else resolve(msg.result);}
    };
    function cmd(method,params={}){ const id=++seq;return new Promise((resolve,reject)=>{pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params}));});}
    async function js(expression){const r=await cmd('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||r.exceptionDetails.text);return r.result.value;}
    const wait=(expr,step)=>until(()=>js(expr),step);
    const click=id=>js('document.getElementById('+JSON.stringify(id)+').click()');
    const change=(id,v)=>js('(()=>{const el=document.getElementById('+JSON.stringify(id)+');el.value='+JSON.stringify(v)+';el.dispatchEvent(new Event("change"));})()');
    const isText=(id,text)=>'document.getElementById('+JSON.stringify(id)+')?.textContent.includes('+JSON.stringify(text)+')';
    await cmd('Runtime.enable');
    await cmd('Page.navigate',{url:origin});
    await wait("document.querySelector('#hist-conexao')?.offsetHeight > 0",'tela desconectada');
    assert.equal(await js("document.querySelector('#hist-dados').offsetHeight"),0);
    await cmd('Page.navigate',{url:origin+'/?qa#chave='+key});
    await wait(isText('hist-caminho','Q:'),'fotografias do volume');
    assert.equal(writes.length,0);
    assert.equal(await js("document.querySelector('#hist-detalhe').offsetHeight"),0);
    const desktop=await js("(()=>{const menu=document.querySelector('.app-menu').getBoundingClientRect(),map=document.querySelector('#hist-mapa').getBoundingClientRect();const nav=[...document.querySelectorAll('.app-menu .nav-btn')].map(b=>Math.round(b.getBoundingClientRect().top));return {h:menu.height,w:map.width/vp(),rows:new Set(nav).size};function vp(){return document.documentElement.clientWidth}})()");
    assert(desktop.h<65 && desktop.w>.85 && desktop.rows===1,'Barra compacta horizontal e mapa inteiro em desktop');
    await click('nav-build');await wait(isText('hist-resultados','Localizar pastas target'),'atalho de picos');
    await js("document.querySelector('#hist-mapa button[data-mb-id=\"2\"]').click()");
    await wait(isText('hist-nome','Repo'),'abrir Repo no mapa');
    await js("document.querySelector('#hist-mapa button[data-mb-id=\"3\"]').click()");
    await wait(isText('hist-nome','target'),'abrir target dentro do bloco de Repo');
    assert.equal(await js("document.querySelector('#hist-ramo-1:not([hidden]) button[data-mb-id=\"3\"]')?.getAttribute('aria-label').startsWith('target')"),true,'target aberto dentro do bloco de Repo');
    assert.equal(await js("document.querySelector('#hist-mapa button[data-mb-id=\"2\"]').getAttribute('aria-expanded')"),'true');
    await wait(isText('hist-serie','2 medições'),'histórico de target');
    slow=300;
    await click('hist-variacao');await delay(60);await click('hist-tamanho');
    await wait("document.querySelector('#hist-tamanho').getAttribute('aria-pressed')==='true' && document.querySelector('#hist-nome').textContent==='target'",'duas trocas seguidas de modo');
    slow=0;
    assert.equal(await js("!!document.querySelector('#hist-ramo-1:not([hidden]) button[data-mb-id=\"3\"]') && !!document.querySelector('#hist-ramo-2:not([hidden])')"),true,'Níveis abertos conservados depois de duas trocas seguidas');
    await js("[...document.querySelectorAll('#hist-linhas button')].find(b=>b.textContent==='mini').click()");
    await click('hist-abrir');
    await wait("document.querySelector('#hist-caminho').textContent.endsWith('mini') && !document.querySelector('#hist-ramo-1')",'pasta sem espaço no bloco ocupa o mapa inteiro');
    await click('hist-subir');await wait("document.querySelector('#hist-caminho').textContent.endsWith('target')",'volta da pasta pequena');
    await click('hist-subir');await wait("document.querySelector('#hist-caminho').textContent.endsWith('Repo')",'volta a Repo');
    await js("document.querySelector('#hist-mapa button[data-mb-id=\"3\"]').click()");
    await wait("document.querySelector('#hist-nome').textContent==='target' && !!document.querySelector('#hist-ramo-1:not([hidden])')",'reabrir target dentro de Repo');
    await wait(isText('hist-serie','2 medições'),'histórico de target reaberto');
    assert.equal(await js("document.querySelector('#hist-nome').textContent"),'target');
    assert.equal(await js("document.querySelector('#hist-delta').textContent"),'+3 MiB');
    assert(await js("document.querySelector('#hist-detalhe').getBoundingClientRect().top >= document.querySelector('#hist-mapa').getBoundingClientRect().bottom"));
    await click('hist-tab-picos');await wait(isText('hist-amostras','Nenhum pico'),'dia sem medição');
    await click('hist-watch');await wait(isText('hist-watch','Pausar'),'ativação do monitor de picos');
    await change('hist-dia-picos','2025-03-21');await wait(isText('hist-amostras','20 MiB'),'pico entre fotografias');
    await click('hist-watch');await wait(isText('hist-watch','Monitorar picos'),'pausa do monitor');
    await click('hist-subir');await wait(isText('hist-nome','Repo'),'retorno à pasta superior');
    assert.equal(await js("document.querySelector('#hist-mapa .mb-bloco').dispatchEvent(new MouseEvent('contextmenu',{button:2,bubbles:true,cancelable:true}))"),false);
    await wait(isText('hist-nome','Laboratório'),'botão direito volta da pasta ao volume');
    await js("document.querySelector('#hist-termo').value='target';document.querySelector('#hist-busca').requestSubmit()");
    await wait("document.querySelector('#hist-resultados button')?.textContent.includes('target')",'busca');
    await js("document.querySelector('#hist-resultados button').click()");
    await wait(isText('hist-nome','target'),'abrir resultado');
    await click('hist-fechar');assert.equal(await js("document.querySelector('#hist-detalhe').offsetHeight"),0);
    await js("document.querySelector('#hist-mapa button[data-mb-id=\"4\"]').click()");
    await wait(isText('hist-nome','debug'),'reabrir detalhe clicando no bloco seguinte');
    await cmd('Emulation.setDeviceMetricsOverride',{width:375,height:740,deviceScaleFactor:1,mobile:false});
    const narrow=await js("({w:document.documentElement.scrollWidth,menu:document.querySelector('.app-menu').getBoundingClientRect().height,map:document.querySelector('#hist-mapa').getBoundingClientRect().width,over:[...document.querySelectorAll('body *')].filter(e=>e.offsetWidth>0 && e.getBoundingClientRect().right>375).slice(0,8).map(e=>[e.tagName,e.id,e.className])})");
    assert(narrow.w<=375 && narrow.menu<58 && narrow.map>300,JSON.stringify(narrow));
    assert.equal(await js("[...document.querySelectorAll('.app-menu .nav-btn')].every(b=>!!b.getAttribute('aria-label') && b.getBoundingClientRect().width>24)"),true);
    await cmd('Emulation.clearDeviceMetricsOverride');
    await click('hist-monitorar');await wait(isText('hist-monitorar','Pausar'),'coleta diária');
    await click('hist-capturar');await until(()=>writes.some(w=>w.p.endsWith('capturar')),'captura manual');
    await wait("!document.querySelector('#hist-volume').disabled",'alternar disco');
    await change('hist-volume','one');await wait(isText('hist-cobertura','Uma fotografia'),'primeiro dia');
    assert.equal(await js("document.querySelector('#hist-variacao').disabled"),true);
    // Sample a small unobstructed region from the actual compositor output.
    const style=await js("(()=>{const el=document.querySelector('#hist-mapa .mb-bloco');el.scrollIntoView({block:'center'});const r=el.getBoundingClientRect(),s=getComputedStyle(el,'::before');return {mask:s.maskImage,size:s.maskSize,color:s.backgroundColor,base:getComputedStyle(el).backgroundColor,x:Math.floor(r.x+r.width/2+scrollX),y:Math.floor(r.y+r.height/2+scrollY)};})()");
    assert.equal(style.size,'9px 9px');
    assert.match(style.mask,/image\/svg/);
    const rgb=s=>s.match(/\d+/g).slice(0,3).map(Number);
    const color=rgb(style.color),background=rgb(style.base);
    assert(color[1]>color[0] && color[2]>color[0]);
    const snap=await cmd('Page.captureScreenshot',{format:'png',clip:{x:style.x,y:style.y,width:42,height:42,scale:1},captureBeyondViewport:true});
    const stats=await js("(async()=>{const i=new Image();i.src="+JSON.stringify('data:image/png;base64,'+snap.data)+";await i.decode();const c=document.createElement('canvas');c.width=i.width;c.height=i.height;const x=c.getContext('2d');x.drawImage(i,0,0);const d=x.getImageData(0,0,c.width,c.height).data,m={};for(let p=0;p<d.length;p+=4){const k=[d[p],d[p+1],d[p+2]].join(',');m[k]=(m[k]||0)+1;}return m;})()");
    assert((stats[color.join(',')]??0)>40,'Quadrados verdes visíveis no render');
    assert((stats[background.join(',')]??0)>20,'Intervalos do fundo escuro visíveis no render');
    console.log('Textura renderizada em 42 × 42 px. Cor dos quadrados '+style.color+' ('+stats[color.join(',')]+' px), fundo '+style.base+' ('+stats[background.join(',')]+' px).');
    await change('hist-volume','new');await wait(isText('hist-sem-foto','Ainda não há'),'disco sem fotografias');
    await click('nav-scan');await wait("!document.querySelector('#scan-view').hidden && document.querySelector('#historico-view').hidden",'escaneamento local');
    await click('hist-do-scan');await wait("!document.querySelector('#historico-view').hidden",'disco inteiro');
    await click('nav-compare');await wait("!document.querySelector('#comparison-view').hidden && document.querySelector('#historico-view').hidden",'demonstração');
    expired=true;await click('nav-historico');await wait("document.querySelector('#hist-conexao').offsetHeight && document.querySelector('#hist-dados').hidden",'chave expirada');
    assert.equal(writes.filter(w=>w.p==='/api/picos/monitorar').every(w=>w.body.pasta==='3'),true);
    assert.deepEqual(errors,[]);
    console.log('Painel aprovado no Edge. Conexão e expiração, volumes, comparação, navegação de dois níveis, busca, dia sem foto, pico transitório, iniciar/pausar picos, captura manual, agendamento, primeira foto, disco vazio e navegação da aplicação.');
    await cmd('Browser.close').catch(()=>{});
  } finally {
    if(ws?.readyState===1)ws.close();
    if(browser && browser.exitCode===null){await Promise.race([once(browser,'exit'),delay(1500)]);if(browser.exitCode===null)browser.kill();}
    server.close();server.closeAllConnections();
    if(path.dirname(tmp)!==parent || !path.basename(tmp).startsWith('painel-'))throw Error('Diretório temporário inesperado.');
    fs.rmSync(tmp,{recursive:true,force:true,maxRetries:8,retryDelay:200});
  }
}
main().catch(e=>{console.error(e);process.exitCode=1;});
