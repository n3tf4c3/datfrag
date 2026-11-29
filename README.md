<img src="docs/branding/logo.svg" width="80" height="80" alt="Símbolo da DatFrag em forma de D">

# DatFrag

**Advanced Storage Utility**

*Optimize. Organize. Control.*

No Windows, abra **Iniciar DatFrag.cmd**. Em **Meus discos**, escolha um volume para tirar fotografias diárias. Clique nas pastas do mapa para comparar tamanhos e acompanhe os picos de uma pasta `target` durante os builds. O aplicativo continua na bandeja quando a aba é fechada. [Guia de uso no Windows](LEIA-ME.md)

DatFrag é a marca de um utilitário de análise e organização de armazenamento. O nome aproxima *Data* e *Fragment*. No símbolo, quadrados verde-água formam a letra D, e três fragmentos internos evocam os blocos de dados em um disco.

O [guia da marca](docs/branding/BRANDING.md) reúne a paleta, a avaliação do nome e as pendências da pesquisa. O [logo em SVG](docs/branding/logo.svg) está disponível em formato vetorial com fundo transparente.

## Suíte local de testes

Execute a partir da raiz do projeto no Windows, com Node.js, Microsoft Edge e o toolchain estável do Rust instalado pelo `rustup`.

```powershell
powershell.exe -NoProfile -NonInteractive -File .\Testar-DatFrag.ps1
```

O comando roda os testes locais do instalador, incluindo a regressão de `Approved`, a reversão de arquivos NTFS, a leitura e o mapa de pastas, o histórico, os picos de build e o painel no Edge. A suíte roda com a VM desligada e retorna código 1 se um roteiro falhar. Os roteiros especializados do Windows Sandbox e do Playwright têm pré-requisitos próprios.

O GitHub Actions executa o mesmo comando em pushes e pull requests para `main`, em uma área temporária NTFS de um runner hospedado Windows Server 2025. A `main` exige um pull request atualizado com o check `testes` aprovado para permitir o merge. [Workflow da suíte](.github/workflows/testes.yml)
