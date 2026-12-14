# TinyBrowser RBX — um navegador de verdade dentro do Roblox

> HTML + CSS + JavaScript (TinyJS) + imagens + vídeo + som + HTTPS + **Shield OISD**, com UI própria em tela cheia, personagem que não morre, gateway local ou na **Vercel** e **Modo Visual** rodando o motor real do [`tinybrowser`](https://github.com/tinybrowser-dev/tinybrowser) (`@tinybrowser/wasm`, QuickJS-ng).

![Página inicial do TinyBrowser RBX](docs/screenshots/home.png)

O projeto tem duas metades:

1. **Gateway** (`gateway/`, TypeScript): busca páginas por HTTPS, aplica as listas **OISD** (small + lista complementar `domainswild`, 512.252 domínios combinados) em cada salto de redirecionamento e em cada sub-recurso, converte HTML/CSS em uma árvore JSON que o Roblox entende, busca resultados (DuckDuckGo Lite + fallback Wikipedia), converte imagens para RGBA com `sharp` e, no **Modo Visual**, executa o `@tinybrowser/wasm` de verdade para tirar um screenshot de páginas com JavaScript pesado.
2. **Cliente Roblox** (`src/*.luau`, dentro do `.rbxlx`): um navegador completo em UI: abas, barra de endereço, histórico (voltar/avançar/atualizar/início), favoritos, zoom, console TinyJS, página inicial, renderizador de blocos/palavras, formulários, players de vídeo/áudio, imagens em `EditableImage` e a tela do Modo Visual.

---

## Fotos

| CSS Lab | TinyJS Lab |
| --- | --- |
| ![CSS Lab](docs/screenshots/css-lab.png) | ![TinyJS Lab](docs/screenshots/js-lab.png) |
| **Mídia (VideoFrame + Sound)** | **Formulários + TinyJS** |
| ![Mídia](docs/screenshots/media-lab.png) | ![Formulários](docs/screenshots/forms-lab.png) |
| **Shield OISD** | **Modo Visual (tinybrowser WASM)** |
| ![Shield OISD](docs/screenshots/shield-block.png) | ![Modo Visual](docs/screenshots/visual-mode.png) |

---

## Como rodar no Studio

Pré-requisitos: **Roblox Studio** e **Bun 1.3+** (para rodar o gateway localmente).

### 1. Suba um gateway

```powershell
# Opção A — gateway local (sem token)
cd gateway
bun install
bun run start          # http://127.0.0.1:48765
```

```powershell
# Opção B — gateway público na Vercel (HTTPS)
cd gateway
vercel link            # crie/link o projeto na SUA conta
vercel env add GATEWAY_TOKEN production   # invente um token secreto e guarde
bun run fetch-oisd     # opcional: embute as listas OISD no deploy (cold start ~1,5 s)
vercel deploy --prod --yes
# anote a URL gerada (ex.: https://seu-projeto.vercel.app)
```

### 2. Configure e gere o lugar

O jogo lê a URL e o token do gateway de um ModuleScript `GatewayConfig` em `ServerScriptService`:

```powershell
# Copie o exemplo (o GatewayConfig.luau de verdade é ignorado pelo git)
cp src/GatewayConfig.example.luau src/GatewayConfig.luau
# Edite src/GatewayConfig.luau:
#   GATEWAY_URL = "http://127.0.0.1:48765"  (ou a URL pública HTTPS do seu gateway)
#   GATEWAY_TOKEN = ""                      (ou o mesmo valor de GATEWAY_TOKEN na Vercel)
bun tools/build_place.mjs                 # gera TinyBrowser.rbxlx com a sua config
```

- Abra `TinyBrowser.rbxlx` no Roblox Studio e aperte **Play (F5)**. O arquivo já vem com **HttpService.HttpEnabled = true**, `TinyBrowserServer` + `GatewayConfig` em `ServerScriptService` e os scripts do cliente em `StarterPlayer > StarterPlayerScripts > TinyBrowser`.
- O repositório inclui `TinyBrowser.example.rbxlx`, um lugar sanitizado (config de exemplo: gateway local, sem token). Para usar com o gateway local, basta abri-lo; para produção, gere o seu com o passo acima.
- O servidor do jogo define `Players.CharacterAutoLoads = false`, cria um piso invisível e, se algum personagem existir, o deixa invencível (`MaxHealth` gigante, estado `Dead` desligado). A UI cobre a tela inteira e desliga o CoreGui; a barra de abas deixa um espaço à esquerda para os ícones nativos do Roblox não cobrirem a marca.
- Se mudar o código em `src/`, regenere o lugar com `bun tools/build_place.mjs`.

### Segredos e GitHub

- `src/GatewayConfig.luau` (URL + token do SEU gateway), `gateway/.env*`, `gateway/.vercel/`, `gateway/.cache/` e `gateway/assets/oisd/` estão no `.gitignore` e **não devem ser commitados**.
- O `TinyBrowser.example.rbxlx` e o `TinyBrowserServer.luau` do repositório não contêm URL nem token reais.
- O gateway público exige `x-tb-token` (ou `?token=`); sem isso responde 401. O token fica só no script de servidor do Roblox e nas variáveis de ambiente da Vercel.
- O gateway local só exige token se a variável `GATEWAY_TOKEN` estiver definida no ambiente. `bun run refresh` força o redownload das listas OISD.

### Atualizando o gateway na Vercel

- Entrypoint: `gateway/server.ts` (exporta um server Web `{ fetch }` que chama o router de `src/gateway.ts`; o `bun run start` local usa `src/gateway.ts` com `Bun.serve`).
- `vercel.json`: `maxDuration: 60`, `memory: 1024`, `includeFiles: "assets/**"` (WASM do tinybrowser em `assets/tinybrowser/` e, se você rodou `bun run fetch-oisd`, as listas em `assets/oisd/`). `bun run copy-wasm` recopia os `.wasm` do pacote; `bun run fetch-oisd` baixa as listas padrão para o deploy.
- Variáveis de ambiente:
  - `GATEWAY_TOKEN`: se definido, obrigatório em `x-tb-token` ou `?token=`.
  - `OISD_LIST_URLS` (opcional): URLs separadas por vírgula. O padrão (em `gateway/src/oisd.ts`) combina **small** (`small.oisd.nl/domainswild`) + a lista **complementar** `domainswild` = 512.252 domínios únicos. Ex.: `OISD_LIST_URLS=https://big.oisd.nl/domainswild` usa só a big (~214 mil).
  - `OISD_LIST_URL` (opcional): atalho para uma única lista (ignorado se `OISD_LIST_URLS` existir).
  - `OISD_CACHE_PATH` (opcional): padrão `/tmp/oisd-domainswild.txt` (a segunda lista usa `.1`); localmente `gateway/.cache/oisd-domainswild.txt` (e `.1`).
  - `GATEWAY_DEBUG=1` (opcional): logs por requisição.
- **Cold start**: com `assets/oisd/` incluído, o primeiro request só lê os arquivos locais e parseia as listas (~1,5 s). O servidor Roblox ainda tenta de novo automaticamente (até 3 vezes) em erros transitórios de rede, e o cliente repete o status do gateway até ficar online.
- **Por que Vercel e não Cloudflare Workers?** O gateway usa `sharp` (libvips) para imagens e o WASM do tinybrowser (~16 MB) + dependências Node no Modo Visual; isso não cabe nos limites práticos de um Worker. A Vercel roda Node 24 com `sharp` e o WASM sem problema (`/health`, `/fetch`, `/search`, `/img`, `/shot`, `/demo/*` testados).

---

## O que funciona (testado)

| Área | O que roda |
| --- | --- |
| **HTML** | títulos, parágrafos, listas (ordenadas/não), citações, código (`pre`), tabelas de dados, formulários, links, imagens, vídeo/áudio/iframes, `details/summary`, figuras, containers com id/classe (DOM para o JS) |
| **CSS** | subset com cascata e especificidade (tag/classe/id/descendente/filho/atributo), `style=""`, `<style>` e `<link rel=stylesheet>` (até 4 folhas), cores (hex/rgb/hsl/nomes), `background`, `font-size/weight/style/family`, `text-decoration`, `text-align`, `text-transform`, `display/visibility/opacity`, `padding` por lado, variáveis `var(--x)`, e atributos antigos `bgcolor`/`align` |
| **TinyJS (JS em Luau)** | lexer + parser + interpretador próprio: `var/let/const`, funções, arrow functions, `if/for/while/do`, `try/catch`, arrays/objetos, template strings, operadores, `++/--`, `setTimeout/setInterval`, `console.log`, `localStorage`, `JSON`, `Math`, `String/Array` (push, map, filter, forEach, slice…), `document.getElementById/querySelector/createElement/createTextNode`, `appendChild/removeChild`, `textContent`, `innerHTML` (subset), `classList`, `style.*`, `value`, `checked`, `addEventListener` (click/input/change/keydown), `DOMContentLoaded` |
| **Interação** | contador, lista dinâmica com `createElement("li")`, toggle de classe que reaplica estilos do CSS, `style.color/backgroundColor` ao vivo, espelho em tempo real com foco preservado, select/checkbox/radio/textareas nativos do Roblox na mesma árvore DOM |
| **Formulários** | GET real montando query string (inclusive `input type=hidden`), envio por botão ou Enter, `tb://search` para a busca interna, reset, POST convertido em GET com aviso no console |
| **Imagens** | `<img>` vira `EditableImage` pixel a pixel; gateway baixa (com Shield OISD/anti-SSRF), redimensiona e converte para RGBA com `sharp`; cache no servidor e no cliente, limite de pixels e fila com concorrência 2; SVG não é suportado (placeholder) e imagens de domínios listados aparecem como bloqueadas |
| **Vídeo** | `<video src="rbxassetid://…">` vira `VideoFrame` com player próprio (play/pause, badge, barra de progresso, tempo, mudo); testado com `rbxassetid://5608384572` (asset de exemplo da doc oficial). Player externo (MP4/WebM) vira cartão informativo |
| **Som** | `<audio src="rbxassetid://…">` vira `Sound` com player próprio (play/pause, equalizador animado, progresso, tempo); testado com assets públicos `4485382910`, `6116525919`, `217584806`, `203620899`. Áudio externo vira cartão |
| **Embeds** | YouTube/Vimeo/iframe viram cartão com miniatura real (baixada via gateway) e abrem no TinyBrowser ao toque |
| **Busca** | DuckDuckGo Lite (POST) com 10 resultados renderizados como página própria; fallback automático para a API de busca da Wikipedia; formulário de busca incluso no resultado |
| **Shield OISD** | duas listas OISD combinadas: `small` (64.937 domínios) + complementar `domainswild` (447.610 domínios) = **512.252 domínios únicos** na versão de 14/12/2026, com bloqueio de domínio + subdomínios, checagem de cada redirect, contagem de bloqueios por sessão, página “BLOQUEADO · SHIELD OISD” com host/versão e botões, bloqueio de imagens/CSS/iframes de domínios listados |
| **Navegador** | abas reais (5+ com largura dinâmica), histórico por aba com cache de páginas, barra de endereço com Enter/heurística URL-vs-busca, favoritos, Início, atualizar, zoom 70–150%, console TinyJS por aba (logs/avisos/erros), pill “SHIELD OISD / SEM GATEWAY”, contador de bloqueios, barra de status com metadados |
| **Página inicial** | hero, busca nativa, 8 atalhos, cards de status do gateway/OISD em tempo real e lista do que roda |
| **Modo Visual** | botão **Visual**: o gateway executa o `@tinybrowser/wasm` real (QuickJS-ng), navega com um `fetch` vigiado pelo Shield OISD/hosts privados, tira screenshot PNG, converte com `sharp` e devolve RGBA para `EditableImage`; a UI mostra a captura com moldura de navegador, tempo, bloqueios de sub-recursos, “Atualizar” e “Modo estruturado”. Ideal para sites JS-pesados (Hacker News, SPAs). É uma captura estática (sem cliques/scroll dentro do Modo Visual) |

### Demos internos (não dependem de rede externa; `/demo` vem do gateway)

- `tb://demo/css` — laboratório de CSS (cascata, cards, citação, código, tabela, links)
- `tb://demo/js` — laboratório TinyJS (contador, lista, classes/estilo ao vivo, espelho em tempo real)
- `tb://demo/media` — laboratório de mídia (VideoFrame, 4 Sounds, imagem via gateway+EditableImage, embed do YouTube)
- `tb://demo/forms` — formulários (busca Wikipedia GET, busca `tb://search`, perfil com TinyJS lendo value/checked/select)

Digite `tb://demo/js` (ou `demo:js`, `about:demo/js`) na barra de endereço, ou clique nos atalhos da página inicial.

---

## Arquitetura

```
gateway/
  server.ts          entrypoint da Vercel (seed das listas OISD em assets/oisd -> /tmp + server Web { fetch })
  vercel.json        funções (maxDuration/memory/includeFiles "assets/**")
  assets/tinybrowser/  tinybrowser.core*.wasm copiados de @tinybrowser/wasm (versionados)
  assets/oisd/       cópia local das listas para cold start (gerada por bun run fetch-oisd; ignorada no git)
  src/gateway.ts     rotas HTTP (/health, /blockcheck, /fetch, /search, /demo/:name, /img, /shot), token opcional, caches; exporta start() para Bun.serve local
  src/render.ts      fetch seguro (timeout, tamanho máximo, redirects checados), detecção de tipo, pipeline
  src/extract.ts     HTML -> árvore de renderização (blocos, runs inline, formulários, mídia, scripts)
  src/css.ts         parser/engine CSS (cascata, cores, comprimento, classStyles, UA_CSS)
  src/oisd.ts        download/cache/parse das listas OISD (small + complementar) + lookup por sufixo (OISD_LIST_URLS / OISD_LIST_URL)
  src/raster.ts      sharp: decode + resize + RGBA (imagens e screenshots do Modo Visual)
  src/images.ts      proxy de imagem -> RGBA base64
  src/visual.ts      Modo Visual com @tinybrowser/wasm + guarda de rede
  src/search.ts      DuckDuckGo Lite + fallback Wikipedia
  demos/*.html       páginas dos laboratórios
  tools/             copy-wasm.mjs, fetch-oisd.mjs
  test/*.test.ts     16 testes (bun test)

src/                 (embutido nos .rbxlx)
  TinyBrowserServer.luau  Script: remotes Fetch/Image/Shot/Status, cache, retry de rede, personagem invencível
  GatewayConfig.example.luau  modelo de config (URL + token); copie para GatewayConfig.luau (ignorado no git)
  TinyBrowserClient.luau  LocalScript: shell da UI, abas, histórico, visual mode, console, status
  Renderer.luau           renderizador DOM -> GUI (layout de palavras, links, tabelas, forms, imagens)
  TinyJS.luau             lexer/parser/runtime JS + API DOM
  Media.luau              EditableImage, VideoFrame player, Sound player, cards de embed
  StartPage.luau          página inicial nativa
  Theme.luau              paleta, fontes, helpers de UI
  Net.luau                wrapper dos RemoteFunctions

tools/build_place.mjs       gera TinyBrowser.rbxlx (config real) ou --example (sanitizado)
TinyBrowser.example.rbxlx   lugar pronto com config de exemplo (gateway local, sem token)
docs/screenshots/           prints usados neste README
```

### Endpoints do gateway

| Rota | Função |
| --- | --- |
| `GET /health` | status, estatísticas da OISD (listas, entradas, versões), caches, uptime |
| `GET /blockcheck?url=` | consulta rápida de bloqueio |
| `GET /fetch?url=&js=1` | busca + filtra + converte uma página (JSON da árvore) |
| `GET /search?q=` | busca web (DDG Lite / Wikipedia) como página renderizável |
| `GET /demo/:name` | renderiza `demos/:name.html` |
| `GET /img?u=&w=` | imagem -> RGBA base64 (sharp) |
| `GET /shot?url=&w=` | Modo Visual: screenshot real via tinybrowser WASM -> RGBA base64 |

Todas as rotas aceitam o header `x-tb-token` (ou `?token=`) quando `GATEWAY_TOKEN` está configurado.

### Segurança, Shield OISD e custos

- **Shield OISD**: por padrão combina duas listas wildcard da OISD — a `small` (`small.oisd.nl/domainswild`, ~1,4 MB) e a complementar (`domainswild`, ~8,6 MB) — num único conjunto de **512.252 domínios únicos** (versão atual; licença GPLv3 do projeto OISD, baixadas em runtime e não versionadas). As URLs padrão ficam em `gateway/src/oisd.ts`; podem ser trocadas por `OISD_LIST_URLS` (ex.: só small, ou big) ou `OISD_LIST_URL`. Bloqueia o domínio e qualquer subdomínio; a checagem roda antes de cada requisição, inclusive em cada redirecionamento e nos recursos (imagens, CSS, iframes, `fetch` do Modo Visual).
- **Anti-SSRF**: o gateway recusa `localhost`, sufixos `.local/.internal`, faixas privadas IPv4/IPv6, link-local, CGNAT, multicast e hosts de um rótulo só; o Modo Visual usa o mesmo guarda no `fetch` do tinybrowser.
- **Limites**: timeout de rede, limite de tamanho do corpo (2,5 MB HTML, 6 MB imagem, 180 KB CSS), máximo de redirects (5), limite de blocos/runs/caracteres e truncamento sinalizado; caches em memória/`/tmp` com TTL.
- **Scripts**: scripts externos nunca são buscados nem executados; apenas scripts inline pequenos vão para o TinyJS. O JS do Modo Visual roda dentro do WASM no gateway, não no Roblox.
- **Publicação**: o filtro OISD reduz a exposição a domínios listados, mas não é garantia absoluta; o gateway é seu e você pode trocar a lista/allowlist conforme necessário. Use de acordo com os Termos de Uso do Roblox.

---

## Limitações conhecidas (honestidade acima de hype)

- **TinyJS é um subset**, não um navegador JS completo: não tem classes, `async/await`, Promises, `fetch`, módulos, regex completa, `MutationObserver`, etc. Scripts externos (bundles de sites modernos) não são baixados; os inline que usam recursos não suportados geram erro no console da aba sem travar o navegador.
- **CSS é um subset**: sem flexbox/grid, media queries, pseudo-classes (`:hover` etc.), animações/transições, sombras, gradientes ou fontes web. Seletores complexos e `@media` são ignorados. O layout é em blocos empilhados (sem colunas), então sites modernos ficam com aparência de “modo leitor”.
- **Renderização estruturada não é pixel-perfect**: tabelas de layout antigas (ex.: Hacker News) viram blocos empilhados; para ver o site “de verdade”, use o **Modo Visual** (captura estática via tinybrowser WASM).
- **Vídeo** só toca assets do Roblox (`rbxassetid://`); o Roblox não permite streaming de MP4/WebM externo. **Áudio** externo idem. YouTube/Vimeo viram cartões com miniatura. Os assets usados nas demos são públicos de exemplo; para publicar, confira licenças/permissões.
- **Imagens SVG** não são renderizadas (viram placeholder). Imagens externas passam pelo `sharp`; o limite de pixels do Modo Visual é ~96 mil para caber no payload do RemoteFunction.
- **HTTPS** é terminado no gateway (cliente ↔ gateway local é HTTP no Studio; na Vercel é HTTPS de ponta a ponta até a função).
- **Formulários POST** são convertidos em GET; upload de arquivo não funciona.
- **Busca**: DuckDuckGo Lite pode eventualmente exigir captcha; nesse caso o fallback Wikipedia assume. A Wikipedia pode responder 429 para o IP do gateway (comum em IPs compartilhados) — a página de erro mostra o código.
- **Modo Visual** é uma captura de viewport 480×308 CSS px (saída ~386×248): não tem scroll, cliques ou interação; páginas muito altas só aparecem no primeiro scroll. Ele depende de `@tinybrowser/wasm` (MIT) e é mais lento (2–5 s por captura, com cache de 5 min).
- O personagem não é carregado (`CharacterAutoLoads=false`); se quiser um avatar andando no cenário, remova essa linha do `TinyBrowserServer` — a UI continua cobrindo a tela.
- O Shield OISD usa small + complementar por padrão; para usar só a `small` (mais leve) ou a `big` (~214 mil domínios, 4,6 MB), defina `OISD_LIST_URLS` com as URLs desejadas (separadas por vírgula). Qualquer lista no formato `*.dominio` funciona.

---

## Testes e build

```powershell
cd gateway
bun test               # 16 testes: url/SSRF, Shield OISD (single + merge), CSS, extract, rotas do servidor
bun run refresh        # força redownload das listas OISD
bun run fetch-oisd     # baixa as listas padrão para assets/oisd (cold start rápido no deploy)
bun run copy-wasm      # recopia os .wasm do tinybrowser para assets/tinybrowser
cd ..
bun tools/build_place.mjs                              # TinyBrowser.rbxlx (usa GatewayConfig.luau se existir)
bun tools/build_place.mjs --example --out TinyBrowser.example.rbxlx   # lugar sanitizado
```

## Créditos

- [`tinybrowser-dev/tinybrowser`](https://github.com/tinybrowser-dev/tinybrowser) — MIT, © 2026 Erick Christian. O gateway embute `@tinybrowser/wasm@0.0.24` (QuickJS-ng + engine HTML/CSS) no Modo Visual; o TinyJS em Luau é uma implementação própria inspirada na ideia de rodar scripts inline.
- [OISD](https://oisd.nl) — listas de domínios wildcard (`small` + complementar), GPLv3.