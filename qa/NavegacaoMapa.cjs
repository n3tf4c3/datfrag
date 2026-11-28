'use strict';
// Run with playwright-core installed, or DATFRAG_PLAYWRIGHT pointing to the module.
// DATFRAG_BROWSER can select a local Chromium-compatible binary.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { randomUUID } = require('node:crypto');

async function run() {
  const temporary = path.resolve(__dirname, '.temporarios');
  const name = 'navegacao-' + randomUUID();
  const lab = path.join(temporary, name);
  const createdParent = await fs.mkdir(temporary, { recursive: true });
  await fs.mkdir(lab);
  let browser;
  try {
    // Playwright itself creates scratch paths using the parent process environment.
    process.env.TMP = process.env.TEMP = process.env.TMPDIR = lab;
    process.env.PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = '1';
    const { chromium } = require(process.env.DATFRAG_PLAYWRIGHT || 'playwright-core');
    const root = path.join(lab, 'projeto');
    const debug = path.join(root, 'target', 'debug');
    await fs.mkdir(debug, { recursive: true });
    await fs.writeFile(path.join(root, 'manifesto.toml'), Buffer.alloc(8192));
    await fs.writeFile(path.join(root, 'target', 'build.log'), Buffer.alloc(16384));
    await fs.writeFile(path.join(debug, 'lib.rlib'), Buffer.alloc(65536));
    await fs.writeFile(path.join(debug, 'programa.exe'), Buffer.alloc(32768));

    browser = await chromium.launchPersistentContext(path.join(lab, 'perfil'), {
      executablePath: process.env.DATFRAG_BROWSER ||
        path.join(process.env['ProgramFiles(x86)'], 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
      downloadsPath: path.join(lab, 'downloads'),
      tracesDir: path.join(lab, 'rastreios'),
      viewport: { width: 1400, height: 960 },
      headless: true,
      env: {...process.env, LOCALAPPDATA:lab, APPDATA:lab},
      args: ['--disable-breakpad', '--no-first-run', '--disable-background-networking']
    });
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    // Exercise the webkitdirectory picker in the shipping app with a real directory.
    await page.addInitScript(() => { delete window.showDirectoryPicker; });
    const url = pathToFileURL(path.resolve(__dirname, '..', 'index.html')).href + '#varredura';
    async function chooseFolder(directory) {
      const choose = page.waitForEvent('filechooser');
      await page.locator('#scan-choose').click();
      await (await choose).setFiles(directory);
    }
    async function completed() {
      await page.waitForFunction(() => document.querySelector('#scan-state').textContent === 'Leitura concluída');
    }
    const block = name => page.locator('#scan-map').getByRole('button', { name: new RegExp('^' + name + ' ·') });
    async function folder(name) {
      await page.waitForFunction(name => document.querySelector('#scan-crumbs strong').textContent === name, name);
      assert.equal(await page.locator('#scan-name').textContent(), name);
    }
    const up = page.locator('#scan-up');
    const details = page.locator('#scan-details');
    const close = page.locator('#scan-detail-close');
    async function tileStyle(button) {
      const style=await button.evaluate(el=>{
        const edge=getComputedStyle(el,'::after');
        return {
          tile:getComputedStyle(el,'::before').backgroundColor, edge:edge.borderTopColor,
          left:edge.borderLeftColor, widths:[edge.borderTopWidth,edge.borderRightWidth,edge.borderBottomWidth,edge.borderLeftWidth]
        };
      });
      const [red,green,blue]=style.edge.match(/\d+/g).map(Number);
      assert.ok(green>red && green>blue && green<=135, 'a divisória deve ser verde escura: '+style.edge);
      assert.deepEqual(style.widths,['1px','0px','0px','1px']);
      assert.equal(style.left,style.edge);
      return style;
    }
    async function compactLabelAndTip(button) {
      await button.scrollIntoViewIfNeeded();
      const accessible = await button.getAttribute('aria-label');
      assert.match(accessible, / · .*B.*%/);
      const [name,value] = accessible.split(' · ');
      const label = await button.evaluate(block => {
        const box=block.querySelector('.mb-rotulo'), name=box.querySelector('.mb-nome'), value=box.querySelector('.mb-valor');
        const pct=box.querySelector('.mb-parcela'), rect=box.getBoundingClientRect(), tile=block.getBoundingClientRect();
        const r1=name.getBoundingClientRect(), r2=value.getBoundingClientRect();
        const edge=getComputedStyle(block,'::after');
        return {
          name:name.innerText, value:value.innerText, text:block.innerText, fonts:[name,value].map(n=>parseFloat(getComputedStyle(n).fontSize)),
          tileWidth:tile.width, x:rect.left-tile.left, y:rect.top-tile.top, height:rect.height,
          centers:[name,value,pct].filter(n=>n && n.getClientRects().length)
            .map(n=>{const r=n.getBoundingClientRect();return r.top+r.height/2;}),
          nameWidth:r1.width, valueWidth:r2.width, inOrder:!r2.width || r2.left>=r1.right-1,
          clickThrough:document.elementFromPoint(rect.left+rect.width/2,rect.top+rect.height/2)===block,
          border:[edge.borderTopWidth,edge.borderRightWidth,edge.borderBottomWidth,edge.borderLeftWidth]
        };
      });
      assert.equal(label.name,name);
      assert.equal(label.value,value);
      const percent = accessible.match(/[\d.,]+\s*%/)[0];
      assert.equal(label.text.includes(percent),label.tileWidth>=125);
      assert.ok(label.fonts.every(n=>n>=8 && n<=10));
      assert.equal(label.valueWidth>0,label.tileWidth>=64);
      assert.ok(label.nameWidth>0 && label.inOrder && Math.max(...label.centers)-Math.min(...label.centers)<=1, JSON.stringify(label));
      assert.ok(label.x>=0 && label.y>=0 && label.x<=6 && label.y<=8 && label.height>0 && label.height<=16, JSON.stringify(label));
      assert.ok(label.clickThrough,'o rótulo precisa aceitar o mesmo clique do bloco');
      assert.deepEqual(label.border,['1px','0px','0px','1px'],'divisórias de 1 px sem somar as bordas de vizinhos');
      const tip = button.locator('..').locator(':scope > .mb-dica');
      await button.hover();
      await tip.waitFor({state:'visible'});
      assert.equal(await tip.innerText(), accessible);
      await page.mouse.move(0,0);
      await tip.waitFor({state:'hidden'});
      await page.locator('#nav-scan').focus();
      await page.keyboard.press('Tab');
      await button.focus();
      await tip.waitFor({state:'visible'});
      assert.equal(await tip.innerText(), accessible);
      await page.keyboard.press('Escape');
      await tip.waitFor({state:'hidden'});
    }
    function relativeRect(locator) {
      return locator.evaluate(el => {
        const r = el.getBoundingClientRect(), map = document.getElementById('scan-map').getBoundingClientRect();
        return {x:r.x-map.x, y:r.y-map.y, w:r.width, h:r.height};
      });
    }
    function sameRect(actual, expected, label) {
      for (const key of ['x','y','w','h'])
        assert.ok(Math.abs(actual[key]-expected[key]) <= 2, label + ' ' + key + ' ' + JSON.stringify(actual));
    }
    function inside(child, parent) {
      assert.ok(child.w > 0 && child.h > 0 && child.x >= parent.x-1 && child.y > parent.y &&
        child.x+child.w <= parent.x+parent.w+1 && child.y+child.h <= parent.y+parent.h+1,
        'o filho deve ficar dentro do bloco pai: ' + JSON.stringify({child,parent}));
    }
    async function testViewport(width, height) {
      await page.setViewportSize({width, height});
      await page.goto(url);
      await chooseFolder(root);
      await completed();
      await folder('projeto');
      assert.equal(await details.isHidden(), true);
      const geometry = await page.evaluate(() => {
        const nav = document.querySelector('.app-menu').getBoundingClientRect();
        const map = document.querySelector('#scan-map').getBoundingClientRect();
        const footer = document.querySelector('.scan-footer').getBoundingClientRect();
        const controls = ['#scan-choose','#hist-do-scan','#scan-state','#scan-bytes','#scan-files','#scan-dirs']
          .map(id => document.querySelector(id).getBoundingClientRect())
          .every(rect => rect.height > 0 && rect.top >= footer.top && rect.bottom <= footer.bottom + 1);
        const buttons = [...document.querySelectorAll('.app-menu .nav-btn')].map(button => {
          const r = button.getBoundingClientRect();
          return {center: r.y + r.height / 2, name: button.getAttribute('aria-label')};
        });
        return {barWidth:nav.width,barHeight:nav.height,mapTop:map.top+scrollY,mapBottom:map.bottom+scrollY,
          footerTop:footer.top+scrollY,footerHeight:footer.height,controls, mapWidth:map.width,mapHeight:map.height, buttons,
          pageWidth:document.documentElement.scrollWidth, windowWidth:window.innerWidth};
      });
      assert.ok(geometry.barWidth >= width - 2 && geometry.barHeight < 65, JSON.stringify(geometry));
      assert.ok(geometry.buttons.every(b => b.name && Math.abs(b.center-geometry.buttons[0].center) <= 2));
      assert.ok(geometry.mapWidth > width * 0.85 && geometry.mapHeight > height * 0.45, JSON.stringify(geometry));
      assert.equal(geometry.pageWidth, geometry.windowWidth, 'o layout deve caber na janela');
      assert.ok(geometry.mapTop < geometry.barHeight + 115, 'mapa deve aparecer logo abaixo do menu');
      assert.ok(geometry.footerTop >= geometry.mapBottom - 1 && geometry.controls, 'varredura deve ficar abaixo do mapa');
      assert.ok(geometry.footerHeight <= (width > 760 ? 64 : 118), 'a faixa de varredura deve permanecer compacta');
      const large = await block('target').boundingBox();
      const small = await block('manifesto.toml').boundingBox();
      assert.ok(Math.abs(large.width * large.height / (small.width * small.height) - 14) < 0.1);
      assert.equal(await up.isDisabled(), true);
      assert.equal(await page.locator('#scan-files').textContent(), '4');
      assert.equal(await page.locator('#scan-bytes').textContent(), '120 KiB');
      const targetBox = await relativeRect(block('target'));
      const rootSiblingBox = await relativeRect(block('manifesto.toml'));
      const rootStyle=await tileStyle(block('manifesto.toml'));
      if(width===960)await compactLabelAndTip(block('target'));
      if(width===960 || width===1400)await compactLabelAndTip(block('manifesto.toml'));
      await block('target').click();
      await folder('target');
      const layers = page.locator('#scan-map .scan-ramo');
      assert.equal(await layers.count(),1);
      sameRect(await relativeRect(layers.first()), targetBox, 'a pasta deve abrir no próprio retângulo');
      sameRect(await relativeRect(block('manifesto.toml')), rootSiblingBox, 'um irmão externo não deve se mover');
      assert.equal((await tileStyle(block('manifesto.toml'))).tile,rootStyle.tile);
      const childStyle=await tileStyle(block('build.log'));
      const debugBox = await relativeRect(block('debug'));
      const logBox = await relativeRect(block('build.log'));
      inside(debugBox,targetBox);
      if(width===960){
        const parent=block('target'), rect=await parent.boundingBox();
        await page.mouse.move(rect.x+rect.width/2,rect.y+2);
        const parentTip=page.locator('#scan-map > .mb-plano > .mb-dica');
        await parentTip.waitFor({state:'visible'});
        assert.equal(await parentTip.innerText(),await parent.getAttribute('aria-label'));
        await tileStyle(parent);
        await block('debug').hover();
        await tileStyle(block('debug'));
        await compactLabelAndTip(block('debug'));
      }
      assert.equal(await details.isHidden(), true);
      await page.locator('#scan-toggle-details').click();
      assert.equal(await details.isVisible(), true);
      assert.equal(await close.evaluate(el => {
        const r = el.getBoundingClientRect();
        return document.activeElement === el && r.top >= 0 && r.bottom <= window.innerHeight;
      }),true,'Conteúdo deve revelar o painel e focar Fechar');
      await close.click();
      assert.equal(await details.isHidden(), true);
      assert.equal(await block('debug').evaluate(b => document.activeElement === b), true);
      await block('debug').click();
      await folder('debug');
      const nestedLayer = page.locator('#scan-map .scan-ramo .scan-ramo');
      assert.equal(await nestedLayer.count(), 1);
      sameRect(await relativeRect(nestedLayer), debugBox, 'o segundo nível deve ocupar a própria caixa');
      sameRect(await relativeRect(block('build.log')),logBox,'o irmão interno deve ficar no mesmo lugar');
      assert.equal((await tileStyle(block('build.log'))).tile,childStyle.tile);
      assert.equal((await tileStyle(block('manifesto.toml'))).tile,rootStyle.tile);
      const grandchildStyle=await tileStyle(block('lib.rlib'));
      const layerColors=[rootStyle.tile,childStyle.tile,grandchildStyle.tile];
      assert.equal(new Set(layerColors).size,3,'cores distintas para as três camadas: '+layerColors.join(', '));
      sameRect(await relativeRect(block('manifesto.toml')),rootSiblingBox,'o irmão na raiz deve continuar estável');
      inside(await relativeRect(block('lib.rlib')),debugBox);
      await block('lib.rlib').click();
      assert.equal(await details.isVisible(), true);
      assert.equal(await page.locator('#scan-name').textContent(), 'lib.rlib');
      assert.equal(await page.locator('#scan-path').textContent(), 'projeto / target / debug / lib.rlib');
      assert.equal(await page.locator('#scan-item-size').textContent(), '64 KiB');
      assert.equal(await page.locator('#scan-open').isHidden(), true);
      if(width===960){
        await page.locator('#scan-zoom').click();
        assert.equal((await tileStyle(block('lib.rlib'))).tile,grandchildStyle.tile,'ampliar deve preservar a cor da camada');
        console.log('Cores por camada: '+layerColors.join(' → ')+'. Divisória: '+rootStyle.edge+'.');
      }
      await up.click();
      await folder('target');
      assert.equal(await layers.count(),1);
      assert.equal((await tileStyle(block('build.log'))).tile,childStyle.tile,'Subir deve restaurar a cor do nível anterior');
      assert.equal(await details.isHidden(), true);
      await page.locator('#scan-crumbs').getByRole('button', {name:'projeto'}).click();
      await folder('projeto');
      assert.equal(await layers.count(),0);
      assert.equal(await details.isHidden(), true);
      await block('target').focus();
      await page.keyboard.press('Enter');
      await folder('target');
      assert.equal(await block('debug').evaluate(b => document.activeElement === b), true);
      await page.keyboard.press('Space');
      await folder('debug');
      await page.keyboard.press('End');
      await page.keyboard.press('Enter');
      assert.equal(await page.locator('#scan-name').textContent(), 'programa.exe');
      await block('build.log').click();
      assert.equal(await page.locator('#scan-path').textContent(), 'projeto / target / build.log');
      await block('manifesto.toml').click();
      assert.equal(await page.locator('#scan-path').textContent(), 'projeto / manifesto.toml');
      assert.equal(await layers.count(),0);
      console.log(width + ' × ' + height + ' — barra de ' + geometry.barHeight + ' px, mapa de ' +
        Math.round(geometry.mapWidth) + ' × ' + Math.round(geometry.mapHeight) + ' px em Y=' + Math.round(geometry.mapTop) +
        ', faixa inferior de ' + Math.round(geometry.footerHeight) + ' px, detalhes e navegação aprovados.');
    }
    async function testRightClick() {
      // Keep the real event so its final cancellation can be checked even if a
      // map handler stops propagation or removes the clicked tile while going up.
      await page.evaluate(() => {
        window.qaRightClicks=[];
        window.addEventListener('contextmenu', event => {
          window.qaRightClicks.push({event,inside:!!event.target.closest('#scan-map')});
        }, true);
      });
      async function verifyEvent(click, inside) {
        const before=await page.evaluate(()=>window.qaRightClicks.length);
        await click();
        const actual=await page.evaluate(()=>{
          const {event,inside}=window.qaRightClicks.at(-1);
          return {count:window.qaRightClicks.length,inside,canceled:event.defaultPrevented,trusted:event.isTrusted,button:event.button};
        });
        assert.deepEqual(actual,{count:before+1,inside,canceled:inside,trusted:true,button:2});
      }
      const rightOn=locator=>verifyEvent(()=>locator.click({button:'right'}),true);
      const layers=page.locator('#scan-map .scan-ramo');
      await block('target').click();
      await block('debug').click();
      await folder('debug');
      await verifyEvent(()=>page.locator('.app-menu .brand').click({button:'right'}),false);
      await folder('debug');
      await page.keyboard.press('Escape');

      await block('lib.rlib').scrollIntoViewIfNeeded();
      const file=await block('lib.rlib').boundingBox();
      const atSamePoint=()=>page.mouse.click(file.x+file.width/2,file.y+file.height/2,{button:'right'});
      await verifyEvent(atSamePoint,true);
      await folder('target');
      assert.equal(await layers.count(),1);
      await verifyEvent(atSamePoint,true);
      await folder('projeto');
      assert.equal(await layers.count(),0);
      await verifyEvent(atSamePoint,true);
      await folder('projeto');
      assert.equal(await up.isDisabled(),true);

      await block('target').click();
      await block('debug').click();
      await rightOn(block('manifesto.toml'));
      await folder('target');
      await block('debug').click();
      await page.locator('#scan-zoom').click();
      await rightOn(block('lib.rlib'));
      await folder('target');
      await rightOn(block('build.log'));
      await folder('projeto');
      await block('target').click();
      await folder('target');
      console.log('Clique direito aprovado em camadas aninhadas, no mesmo ponto, em um irmão externo, após ampliar e na raiz. Fora do mapa o evento conservou o padrão do navegador.');
    }
    await testViewport(1400,960);
    await testViewport(960,760);
    await testRightClick();
    await testViewport(390,844);
    await page.locator('#nav-compare').click();
    const demoMap = page.locator('#treemap');
    await compactLabelAndTip(demoMap.locator('button.mb-bloco').first());
    await page.locator('#nav-scan').click();

    const narrow = path.join(lab,'estreito');
    await fs.mkdir(path.join(narrow,'menor'),{recursive:true});
    await fs.writeFile(path.join(narrow,'maior.bin'),Buffer.alloc(256*1024));
    await fs.writeFile(path.join(narrow,'menor','compilado.rlib'),Buffer.alloc(10*1024));
    await page.setViewportSize({width:960,height:760});
    await page.goto(url);
    await chooseFolder(narrow);
    await completed();
    const narrowBox = await relativeRect(block('menor'));
    assert.ok(Math.min(narrowBox.w,narrowBox.h) < 75, 'a fixture precisa de um bloco estreito');
    await block('menor').click();
    await folder('menor');
    assert.equal(await block('maior.bin').isVisible(),true);
    await page.locator('#scan-zoom').click();
    assert.equal(await block('maior.bin').count(),0);
    const enlarged = await relativeRect(block('compilado.rlib'));
    assert.ok(enlarged.w * enlarged.h > narrowBox.w * narrowBox.h * 5, 'ampliação deve dar espaço ao arquivo');
    await up.click();
    await folder('estreito');
    sameRect(await relativeRect(block('menor')),narrowBox,'retorno da ampliação restaura a escala');
    console.log('Bloco estreito, ampliação explícita e retorno à escala original aprovados.');

    // The CPU throttle extends a real scan so several animation frames can be inspected.
    const many = path.join(lab, 'muitos');
    for (let i=0; i<64; i++) {
      const dir = path.join(many, 'build-' + i);
      await fs.mkdir(dir,{recursive:true});
      await Promise.all(Array.from({length:64},(_,j) => fs.writeFile(path.join(dir,'obj-' + j), 'build')));
    }
    await page.setViewportSize({width:1400,height:960});
    await page.goto(url);
    const cdp = await browser.newCDPSession(page);
    await cdp.send('Emulation.setCPUThrottlingRate',{rate:15});
    await page.evaluate(() => {
      window.qaMovimento = {posicoes:new Set(), ativo:true};
      function quadro() {
        const plano = document.querySelector('#scan-map .mb-plano[data-leitura="true"]');
        const cursor = plano?.querySelector('.mb-cursor:not([hidden])');
        if (cursor) window.qaMovimento.posicoes.add(cursor.style.transform);
        if (window.qaMovimento.ativo) requestAnimationFrame(quadro);
      }
      requestAnimationFrame(quadro);
    });
    await chooseFolder(many);
    await completed();
    await cdp.send('Emulation.setCPUThrottlingRate',{rate:1});
    const frames = await page.evaluate(() => {
      window.qaMovimento.ativo = false;
      return window.qaMovimento.posicoes.size;
    });
    assert.ok(frames >= 2, 'a animação deve produzir posições distintas durante a varredura: ' + frames);
    assert.equal(await page.locator('#scan-map .mb-plano').getAttribute('data-leitura'), 'false');
    await page.waitForFunction(() => !document.querySelector('#scan-map .mb-cursor:not([hidden])'));
    assert.equal(await details.isHidden(), true);
    await block('Demais itens').click();
    assert.equal(await details.isVisible(), true, 'clicar no grupo deve abrir a página 2 da tabela');
    assert.equal(await page.locator('#scan-page').textContent(),'2 de 2');
    assert.equal(await page.locator('#scan-rows tr').count(), 14);
    console.log('Varredura real de 4.096 arquivos: ' + frames + ' posições de cursor, painel de itens restantes aprovado.');
    await cdp.send('Emulation.setCPUThrottlingRate',{rate:15});
    await page.evaluate(() => {
      const stop = document.getElementById('scan-stop');
      const whileReading = new MutationObserver(() => {
        if (stop.hidden) return;
        whileReading.disconnect();
        const controls = stop.getBoundingClientRect();
        const map = document.getElementById('scan-map').getBoundingClientRect();
        window.qaStopUnderMap = controls.height > 0 && controls.top >= map.bottom;
        stop.click();
      });
      whileReading.observe(stop,{attributes:true,attributeFilter:['hidden']});
    });
    await chooseFolder(many);
    await page.waitForFunction(() => document.getElementById('scan-state').textContent === 'Leitura interrompida');
    await cdp.send('Emulation.setCPUThrottlingRate',{rate:1});
    assert.equal(await page.evaluate(() => window.qaStopUnderMap),true);
    assert.equal(await page.locator('#scan-stop').isHidden(),true);
    await chooseFolder(root);
    await completed();
    assert.equal(await page.locator('#scan-bytes').textContent(),'120 KiB');
    console.log('Interrupção pela faixa e nova leitura aprovadas.');
    assert.deepEqual(errors, []);
    console.log('Navegação aprovada: pasta de 120 KiB, dois níveis com clique simples, arquivo, Subir, caminho, foco, Enter, Espaço e End.');
  } finally {
    if (browser) await browser.close();
    assert.equal(path.dirname(lab), temporary);
    assert.match(path.basename(lab), /^navegacao-[0-9a-f-]{36}$/);
    await fs.rm(lab, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
    if (createdParent) await fs.rmdir(temporary).catch(e => { if (e.code !== 'ENOTEMPTY' && e.code !== 'ENOENT') throw e; });
  }
}
run().catch(e => { console.error(e); process.exitCode = 1; });
