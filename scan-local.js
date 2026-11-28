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
