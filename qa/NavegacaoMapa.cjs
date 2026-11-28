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
      await block('target').click();
      await folder('target');
      const layers = page.locator('#scan-map .scan-ramo');
      assert.equal(await layers.count(),1);
      sameRect(await relativeRect(layers.first()), targetBox, 'a pasta deve abrir no próprio retângulo');
      sameRect(await relativeRect(block('manifesto.toml')), rootSiblingBox, 'um irmão externo não deve se mover');
      const debugBox = await relativeRect(block('debug'));
      const logBox = await relativeRect(block('build.log'));
      inside(debugBox,targetBox);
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
      sameRect(await relativeRect(block('manifesto.toml')),rootSiblingBox,'o irmão na raiz deve continuar estável');
      inside(await relativeRect(block('lib.rlib')),debugBox);
      await block('lib.rlib').click();
      assert.equal(await details.isVisible(), true);
      assert.equal(await page.locator('#scan-name').textContent(), 'lib.rlib');
      assert.equal(await page.locator('#scan-path').textContent(), 'projeto / target / debug / lib.rlib');
      assert.equal(await page.locator('#scan-item-size').textContent(), '64 KiB');
      assert.equal(await page.locator('#scan-open').isHidden(), true);
      await up.click();
      await folder('target');
      assert.equal(await layers.count(),1);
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
    await testViewport(1400,960);
    await testViewport(960,760);
    await testViewport(390,844);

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
