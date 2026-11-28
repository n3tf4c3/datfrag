(function () {
  'use strict';

  // Os números são fictícios e expressos em GiB. Cada fotografia representa o fim do dia.
  const dias = Array.from({ length: 30 }, (_, indice) =>
    new Date(Date.UTC(2026, 9, 30 + indice)).toISOString().slice(0, 10)
  );
  const marcos = [0, 4, 8, 12, 16, 20, 23, 24, 25, 26, 27, 28, 29];
  const arredondar = valor => Math.round(valor * 10) / 10;

  function pasta(id, nome, caminho, tipo, cor, icone, monitorada, valores, pico) {
    return { id, nome, caminho, tipo, cor, icone, monitorada, valores, pico };
  }

  const volumes = [
    {
      id: 'C', nome: 'Disco local', capacidade: 512,
      pastas: [
        pasta('target', 'target', String.raw`C:\Codes\atlas-core\target`, 'Rust · artefatos', '#df7658', 'folder', true,
          [9.6, 8.7, 12.8, 14.9, 11.4, 17.1, 12.4, 14.3, 16.8, 16.1, 22.9, 25.6, 30.8], 17.3),
        pasta('node_modules', 'node_modules', String.raw`C:\Codes\painel-web\node_modules`, 'Node.js · dependências', '#eb9779', 'package', true,
          [6.2, 6.2, 7.8, 8.4, 6.5, 8.1, 8.2, 8.2, 9.4, 10.7, 10.7, 11.3, 13.8], 3.8),
        pasta('cargo', '.cargo', String.raw`C:\Users\dev\.cargo`, 'Cargo · cache compartilhado', '#edaa90', 'archive', false,
          [6.4, 6.5, 7.1, 7.1, 9.4, 8.5, 10.4, 10.8, 10.8, 11.6, 12.4, 13.2, 13.8], 0),
        pasta('docker', 'Docker', String.raw`C:\Users\dev\AppData\Local\Docker`, 'Contêineres', '#e9af99', 'layers', false,
          [32, 36.2, 35.4, 31.1, 36.5, 37.3, 32.5, 32.8, 34.6, 34.6, 35.1, 35.1, 34.7], 0),
        pasta('downloads', 'Downloads', String.raw`C:\Users\dev\Downloads`, 'Arquivos baixados', '#74a6a0', 'download', false,
          [21, 22.5, 21.2, 30.1, 29.2, 25.2, 23.4, 25.3, 19.5, 18.7, 16.2, 16.2, 15.8], 0),
        pasta('documentos', 'Documentos', String.raw`C:\Users\dev\Documents`, 'Documentos locais', '#b0bab4', 'file', false,
          [8.8, 8.8, 9.1, 9.2, 9.3, 9.3, 9.3, 9.3, 9.5, 9.5, 9.5, 9.6, 9.7], 0),
        pasta('outros', 'Outros', 'C:\\', 'Restante do volume', '#9eaaa7', 'more-horizontal', false,
          [210.4, 211.8, 213.6, 212.2, 214.8, 213.5, 214.6, 214.5, 214.6, 214.9, 214.9, 214.8, 214.6], 0)
      ]
    },
    {
      id: 'D', nome: 'Projetos', capacidade: 1024,
      pastas: [
        pasta('render', 'renders', String.raw`D:\Studio\renders`, 'Renderização', '#df7658', 'layers', true,
          [20.8, 17.2, 23.2, 20.2, 23.7, 24.8, 23.8, 24.2, 28.4, 28.1, 30.6, 31.7, 35.4], 11.1),
        pasta('target', 'target', String.raw`D:\Codes\motor-sim\target`, 'Rust · artefatos', '#e89171', 'folder', true,
          [4.8, 6.2, 7.3, 5.4, 8.8, 10.9, 9.7, 10.2, 11.3, 11.3, 12.1, 12.1, 15.3], 9.7),
        pasta('datasets', 'datasets', String.raw`D:\Laboratorio\datasets`, 'Dados de pesquisa', '#edaa90', 'database', false,
          [87.2, 87.2, 87.8, 93.5, 93.5, 97.5, 97.5, 97.5, 97.5, 98.1, 98.1, 99.3, 100.2], 0),
        pasta('exports', 'exports', String.raw`D:\Studio\exports`, 'Exportações', '#7aa69c', 'archive', false,
          [50.6, 56.4, 55.1, 65.2, 60.3, 59, 53, 51.5, 48.9, 48.9, 45, 44.4, 43.2], 0),
        pasta('repos', 'repos', String.raw`D:\Acervo\repos`, 'Repositórios arquivados', '#b8b5a7', 'folder', false,
          [14.6, 15.6, 16.4, 16.7, 17.2, 17.3, 17.4, 17.4, 17.4, 17.4, 17.4, 17.5, 17.5], 0),
        pasta('outros', 'Outros', 'D:\\', 'Restante do volume', '#9eaaa7', 'more-horizontal', false,
          [102.8, 103.2, 104.1, 102.7, 102.7, 103.4, 103.5, 103.6, 103.6, 103.5, 103.5, 103.6, 103.5], 0)
      ]
    }
  ];

  function interpolar(valores, indice) {
    const direita = marcos.findIndex(marco => marco >= indice);
    if (marcos[direita] === indice) return valores[direita];
    const esquerda = direita - 1;
    const progresso = (indice - marcos[esquerda]) / (marcos[direita] - marcos[esquerda]);
    return arredondar(valores[esquerda] + progresso * (valores[direita] - valores[esquerda]));
  }

  const historicos = new Map();
  for (const volume of volumes) {
    const porPasta = new Map();
    for (const item of volume.pastas) {
      porPasta.set(item.id, dias.map((_, indice) => interpolar(item.valores, indice)));
    }
    // "Outros" é exclusivamente a parcela que sobra depois das pastas nomeadas.
    porPasta.set(null, dias.map((_, indice) =>
      arredondar(volume.pastas.reduce((soma, item) => soma + porPasta.get(item.id)[indice], 0))
    ));
    historicos.set(volume.id, porPasta);
  }

  function serie(volumeId, pastaId = null) {
    return historicos.get(volumeId)?.get(pastaId)?.slice() ?? [];
  }

  // Os pontos são observações do simulador. Entre os dois builds há um período de liberação de espaço.
  const perfilDoDia = [
    [0, 0], [420, 0], [540, 0.02], [559, 0.16], [578, 0.39], [602, 0.46], [616, 0.15],
    [646, 0], [735, 0], [825, 0.01], [849, 0.14], [879, 0.50], [909, 0.78], [940, 1],
    [953, 0.80], [972, 0.31], [1007, 0.06], [1080, 0], [1260, 0], [1439, 0]
  ];

  function pontosBuild(volumeId, pastaId, diaIndex) {
    if (!Number.isInteger(diaIndex) || diaIndex < 0 || diaIndex >= dias.length) return [];
    const valores = historicos.get(volumeId)?.get(pastaId);
    if (!valores) return [];
    const inicio = valores[Math.max(0, diaIndex - 1)];
    const fim = valores[diaIndex];
    const volume = volumes.find(item => item.id === volumeId);
    const item = volume.pastas.find(item => item.id === pastaId);
    if (!item?.monitorada) return [{ minuto: 0, valor: inicio }, { minuto: 1439, valor: fim }];

    const intensidade = diaIndex === 29 ? 1 : [0.54, 0.69, 0.89, 0.25, 0.77, 0.42, 0.91][diaIndex % 7];
    const atraso = diaIndex === 29 ? 0 : ((diaIndex % 5) - 2) * 12;
    return perfilDoDia.map(([horaBase, fracaoDoPico]) => {
      const minuto = horaBase > 420 && horaBase < 1260 ? horaBase + atraso : horaBase;
      const linhaDeBase = inicio + (fim - inicio) * minuto / 1439;
      return { minuto, valor: arredondar(linhaDeBase + item.pico * intensidade * fracaoDoPico) };
    });
  }

  function formatarData(indiceOuISO, opcoes) {
    const iso = typeof indiceOuISO === 'number' ? dias[indiceOuISO] : indiceOuISO;
    if (!iso) return '';
    const data = iso instanceof Date ? iso : new Date(iso + 'T12:00:00Z');
    if (Number.isNaN(data.getTime())) return '';
    if (opcoes && typeof opcoes === 'object') {
      return new Intl.DateTimeFormat('pt-BR', { timeZone: 'UTC', ...opcoes }).format(data);
    }
    const mes = new Intl.DateTimeFormat('pt-BR', { month: 'short', timeZone: 'UTC' }).format(data).replace('.', '');
    return `${data.getUTCDate()} ${mes}`;
  }

  window.PulsoDados = { dias, volumes, serie, pontosBuild, formatarData };
})();
