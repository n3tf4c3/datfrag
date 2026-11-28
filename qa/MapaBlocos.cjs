'use strict';
const assert = require('node:assert/strict');
const { calcular } = require('../mapa-blocos.js');

function conferir(itens, largura, altura, modo) {
  const blocos = calcular(itens, largura, altura, modo);
  const total = blocos.reduce((soma, b) => soma + b.peso, 0);
  const area = largura * altura;
  let coberto = 0;
  for (const [indice, b] of blocos.entries()) {
    const esperado = area * b.peso / total;
    assert.ok(Math.abs(b.largura * b.altura - esperado) <= Math.max(1e-7, esperado * 1e-9), 'Área de ' + b.id);
    assert.ok(b.x >= 0 && b.y >= 0 && b.x + b.largura <= largura + 1e-8 && b.y + b.altura <= altura + 1e-8);
    assert.ok(b.largura >= 0 && b.altura >= 0);
    coberto += b.largura * b.altura;
    for (let j = 0; j < indice; j++) {
      const outro = blocos[j];
      const interW = Math.min(b.x + b.largura, outro.x + outro.largura) - Math.max(b.x, outro.x);
      const interH = Math.min(b.y + b.altura, outro.y + outro.altura) - Math.max(b.y, outro.y);
      assert.ok(interW <= 1e-8 || interH <= 1e-8, 'Interseção de ' + b.id + ' e ' + outro.id);
    }
  }
  assert.ok(Math.abs(coberto - area) < area * 1e-9);
  return blocos;
}

assert.deepEqual(calcular([], 400, 500), []);
assert.deepEqual(calcular([{ id: 1, bytes: 2 }], 0, 10), []);
assert.deepEqual(calcular([{ id: 'a', bytes: NaN }, { id: 'b', bytes: -5 }, { id: 'c', bytes: Infinity }], 15, 10), []);
assert.deepEqual(calcular([{ id: 'a', delta: 0 }], 24, 20, 'variacao'), []);
const duplicados = conferir([{ id: 1, bytes: 8 }, { id: 1, bytes: 32 }], 120, 80);
assert.equal(duplicados.length, 1);
assert.equal(duplicados[0].peso, 32);
const diminuto = conferir([{ id: 'grande', bytes: 1e6 }, { id: 'um-byte', bytes: 1 }], 256, 150);
assert.ok(diminuto[1].largura * diminuto[1].altura < 0.04);
const delta = conferir([{ id: 'a', delta: -3 }, { id: 'b', delta: 9 }, { id: 'c', delta: 0 }], 99, 41, 'variacao');
assert.deepEqual(delta.map(b => [b.id, b.peso]), [['b', 9], ['a', 3]]);
const lista = Array.from({ length: 130 }, (_, i) => ({ id: 'i' + i, bytes: 2 ** (i % 22) + (i * 13) % 19, delta: ((i % 3) - 1) * (i + 1) }));
for (const [w, h] of [[900, 300], [240, 610], [4, 400], [341.5, 94.25], [1, 1]]) {
  for (const modo of ['tamanho', 'variacao']) {
    const ordenado = conferir(lista, w, h, modo);
    assert.deepEqual(calcular([...lista].reverse(), w, h, modo), ordenado);
  }
}
console.log('Mapa aprovado: pesos absolutos, deltas, bytes subpixel, entradas inválidas, limites, área coberta e ausência de sobreposição.');
