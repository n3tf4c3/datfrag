// Keep both the tray's published asset names and the directly openable HTML
// usable with no runtime or build step on the user's machine.
const fs = require('node:fs');
const path = require('node:path');
const assets = {
  'interface.js': ['mapa-blocos.js', 'scan-local.js', 'comparacao.js', 'varredura.js', 'historico-local.js'],
  'estilo.css': ['painel.css', 'mapa-blocos.css', 'historico-local.css']
};
for (const [bundle, sources] of Object.entries(assets)) {
  const content = sources.map(name => '/* ' + name + ' */\n' +
    fs.readFileSync(path.join(__dirname, name), 'utf8').replace(/^\uFEFF/, '').trimEnd()).join('\n\n') + '\n';
  const target = path.join(__dirname, bundle);
  if (process.argv.includes('--check')) {
    if (fs.readFileSync(target, 'utf8') !== content) throw new Error('Regerar ' + bundle);
  } else fs.writeFileSync(target, content, 'utf8');
}
