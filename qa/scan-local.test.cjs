'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
const { criar } = require('../scan-local.js');

function handle(directory) {
  return {
    kind: 'directory', name: path.basename(directory),
    async *entries() {
      const dir = await fs.opendir(directory);
      for await (const item of dir) {
        const p = path.join(directory, item.name);
        if (item.isDirectory()) yield [item.name, handle(p)];
        if (item.isFile()) yield [item.name, { kind: 'file', getFile: () => fs.stat(p) }];
      }
    }
  };
}
function input(webkitRelativePath, size) { return { webkitRelativePath, size }; }
function simulated(name, entries) {
  return { kind: 'directory', name, async *entries() { yield* entries; } };
}

test('mede pasta real com raiz, diretório vazio, arquivos individuais e paginação', async t => {
  const base = await fs.realpath(os.tmpdir());
  const root = await fs.mkdtemp(path.join(base, 'estrato-scan-'));
  t.after(async () => {
    const actual = await fs.realpath(root);
    assert.equal(path.dirname(actual), base);
    assert.match(path.basename(actual), /^estrato-scan-[a-zA-Z0-9]+$/);
    await fs.rm(actual, { recursive: true });
  });
  await fs.mkdir(path.join(root, 'target', 'debug'), { recursive: true });
  await fs.mkdir(path.join(root, 'vazio'));
  await fs.writeFile(path.join(root, 'Cargo.toml'), '12345');
  await fs.writeFile(path.join(root, 'target', 'debug', 'exemplo.exe'), Buffer.alloc(4096));
  await fs.writeFile(path.join(root, 'target', 'debug', 'vazio.bin'), Buffer.alloc(0));
  const progress = [];
  const scan = criar({ aoAtualizar: snapshot => progress.push(snapshot) });
  const result = await scan.lerHandle(handle(root));
  assert.equal(result.fase, 'concluido');
  assert.equal(result.parcial, false);
  assert.equal(result.bytes, 4101);
  assert.equal(result.arquivos, 3);
  assert.equal(result.pastas, 3);
  assert.equal(scan.pasta().total, 3);
  const [target, cargo, vazio] = scan.pasta().filhos;
  assert.deepEqual([target.nome, cargo.nome, vazio.nome], ['target', 'Cargo.toml', 'vazio']);
  assert.deepEqual(scan.pasta(0, { offset: 1, limite: 1 }).filhos, [cargo]);
  assert.equal(scan.pasta(vazio.id).total, 0);
  assert.equal(scan.pasta(cargo.id), null);
  const debug = scan.pasta(target.id).filhos[0];
  assert.equal(scan.pasta(debug.id).pai, target.id);
  assert.deepEqual(scan.pasta(debug.id).filhos.map(f => f.bytes), [4096, 0]);
  assert.deepEqual([progress[0].fase, progress.at(-1).fase], ['lendo', 'concluido']);
});

test('input reconstrói caminhos sem confundir filhos, nomes especiais ou tamanhos inválidos', async () => {
  const scan = criar();
  const files = [input('A/projeto/__proto__', 8), input('A/projeto/toString', 2),
    input('A/segundo/__proto__', 20), input('A/zero', 0), input('A/escape/../erro', 64),
    input('B/outra-raiz', 100), input('A/defeito', NaN)];
  const result = await scan.lerArquivos(files);
  assert.equal(result.origem, 'input');
  assert.equal(result.bytes, 30);
  assert.equal(result.erros, 3);
  assert.equal(result.parcial, true);
  assert.equal(result.arquivos, 4);
  assert.deepEqual(scan.pasta().filhos.map(n => n.bytes), [20, 10, 0]);
});

test('leitura negada mantém os totais validados e exibe condição parcial', async () => {
  const scan = criar();
  const forbidden = { kind: 'directory', async *entries() { throw new Error('acesso negado'); } };
  const result = await scan.lerHandle(simulated('A', [
    ['acessível', { kind: 'file', getFile: async () => ({ size: 16 }) }],
    ['apagado', { kind: 'file', getFile: async () => { throw new Error('mudou'); } }],
    ['subpasta', forbidden]
  ]));
  assert.equal(result.parcial, true);
  assert.equal(result.bytes, 16);
  assert.equal(result.erros, 2);
});

test('não perde o mapa novo quando uma operação pendente termina depois de cancelar', async () => {
  let started, finish;
  const ready = new Promise(resolve => { started = resolve; });
  const wait = new Promise(resolve => { finish = resolve; });
  const scan = criar();
  const abandoned = scan.lerHandle(simulated('velha', [['atrasado', { kind: 'file', async getFile() { started(); return wait; } }]]));
  await ready;
  const next = scan.lerArquivos([input('nova/unico', 12)]);
  assert.equal((await abandoned).fase, 'cancelado');
  assert.equal((await next).bytes, 12);
  finish({ size: 900 });
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(scan.estado().nome, 'nova');
  assert.equal(scan.estado().bytes, 12);
  assert.equal(scan.pasta().total, 1);
});

test('publica progresso parcial, limita a memória e ordena a primeira página pelos maiores', async () => {
  const snapshots = [];
  const scan = criar({ limiteItens: 1001, aoAtualizar: s => snapshots.push(s) });
  const files = Array.from({ length: 1200 }, (_, i) => input('grande/n' + i, i));
  const result = await scan.lerArquivos(files);
  assert.equal(result.limitado, true);
  assert.equal(result.parcial, true);
  assert.equal(result.arquivos, 1000);
  assert.equal(result.bytes, 999 * 1000 / 2);
  assert.equal(scan.pasta().total, 1000);
  assert.deepEqual(scan.pasta(0, { offset: 3, limite: 2 }).filhos.map(n => n.bytes), [996, 995]);
  assert.ok(snapshots.length >= 2);
});

test('progresso crescente e cancelamento no meio da leitura assíncrona', async () => {
  let scan;
  let received = 0;
  const file = { kind: 'file', async getFile() { await new Promise(r => setTimeout(r, 20)); return { size: 1 }; } };
  scan = criar({ aoAtualizar(s) {
    if (s.fase === 'lendo' && s.bytes > 0) { received = s.bytes; scan.cancelar(); }
  } });
  const root = simulated('amostra', Array.from({ length: 480 }, (_, i) => ['f' + i, file]));
  const result = await scan.lerHandle(root);
  assert.equal(result.fase, 'cancelado');
  assert.ok(received > 0 && received < 480);
  assert.equal(result.bytes, received);
  assert.equal(result.parcial, true);
});

test('input vazio identifica a restrição de pastas vazias', async () => {
  const result = await criar().lerArquivos([]);
  assert.equal(result.parcial, true);
  assert.equal(result.bytes, 0);
  assert.match(result.mensagem, /não informou/);
});
