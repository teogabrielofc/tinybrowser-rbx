import { describe, expect, test } from "bun:test";
import { extractPage, parseHtml, collectStylesheets } from "../src/extract";
import { CssEngine, parseColor, isDark } from "../src/css";

const HTML = `<!doctype html>
<html lang="pt-BR"><head>
<title>  Página de Teste  </title>
<meta name="description" content="descrição de teste">
<style>
body { background-color: #0b1020; color: #e2e8f0; font-size: 16px; }
.hero { background-color: #111c34; padding: 18px 24px; }
.destaque { background-color: #fde68a; color: #7c2d12; font-weight: bold; }
h1 { color: #ffffff; font-size: 34px; }
a { color: #60a5fa; }
pre { background-color: #0f172a; }
</style></head>
<body>
<div class="hero" id="topo"><h1>Título <em>grande</em></h1><p>Olá <strong>mundo</strong> e <a href="/outra">link</a> com <code>codigo()</code>.</p></div>
<div id="destaque" class="hero destaque">Cartão</div>
<ul><li>Primeiro</li><li>Segundo <b>negrito</b></li></ul>
<blockquote>Citação curta.</blockquote>
<pre>function x() { return 1; }</pre>
<table><thead><tr><th>Nome</th><th>Valor</th></tr></thead><tbody><tr><td>A</td><td align="right">1</td></tr></tbody></table>
<form action="/buscar" method="get"><input type="hidden" name="h" value="1"><input type="search" name="q" placeholder="Buscar" value="oi"><input type="checkbox" id="ok" name="ok" checked><label for="ok">Aceito</label><select name="s"><option value="a">A</option><option value="b" selected>B</option></select><textarea name="t" rows="3">texto</textarea><button type="submit">Enviar</button></form>
<img src="https://cdn.example.com/foto.jpg" alt="Foto" width="640" height="360">
<img src="https://blocked.example.net/x.jpg" alt="Bloqueada">
<video title="Clipe" src="rbxassetid://5608384572"></video>
<audio title="Som" src="https://cdn.example.com/a.mp3"></audio>
<iframe src="https://www.youtube.com/embed/abc123XYZ_-" title="Vídeo YT"></iframe>
<script>var x = 1; console.log(x);</script>
</body></html>`;

function walk(nodes: any[], fn: (n: any) => void) {
  for (const n of nodes || []) { fn(n); if (n.blocks) walk(n.blocks, fn); for (const it of n.items || []) if (it.children) walk(it.children, fn); }
}

describe("CSS engine", () => {
  test("parses colors", () => {
    expect(parseColor("#fff")).toBe("#ffffff");
    expect(parseColor("#11223344")).toBe("#112233");
    expect(parseColor("rgb(255, 0, 128)")).toBe("#ff0080");
    expect(parseColor("rgba(0,0,0,0)")).toBeNull();
    expect(parseColor("rebeccapurple")).toBe("#663399");
    expect(isDark("#0b1020")).toBe(true);
    expect(isDark("#ffffff")).toBe(false);
  });
  test("cascade: id beats class, inline beats all, classStyles exported", () => {
    const engine = new CssEngine([".a{color:#ff0000;background-color:#111111}.b{color:#00ff00}#x{color:#0000ff}"]);
    const dom: any = parseHtml('<div id="x" class="a b" style="background-color:#222222">hi</div>');
    const div = dom.children[0];
    const st = engine.compute(div);
    expect(st.color).toBe("#0000ff");
    expect(st.bg).toBe("#222222");
    const cls = engine.exportClassStyles();
    expect(cls.a.fg).toBe("#ff0000");
    expect(cls.a.bg).toBe("#111111");
    expect(cls.b.fg).toBe("#00ff00");
  });
});

describe("extractPage", () => {
  test("builds a complete render tree", () => {
    const sheet = collectStylesheets(parseHtml('<base href="https://site.test/dir/"><link rel="stylesheet" href="a.css">'), "https://site.test/");
    expect(sheet).toEqual(["https://site.test/dir/a.css"]);
    const out = extractPage(HTML, "https://site.test/pagina", { includeScripts: true, isBlocked: (u) => u.includes("blocked.example.net") });
    expect(out.title).toBe("Página de Teste");
    expect(out.description).toBe("descrição de teste");
    expect(out.page.bg).toBe("#0b1020");
    expect(out.page.fg).toBe("#e2e8f0");
    expect(out.page.classStyles.destaque?.bg).toBe("#fde68a");
    expect(out.scripts.length).toBe(1);
    expect(out.scripts[0].code).toContain("console.log");
    const all: any[] = [];
    walk(out.page.nodes, (n) => all.push(n));
    const types = all.map((n) => n.t);
    for (const t of ["heading", "para", "container", "list", "pre", "table", "image", "video", "audio", "embed", "input", "check", "select", "textarea", "button", "hidden"]) {
      expect(types).toContain(t);
    }
    const heading = all.find((n) => n.t === "heading")!;
    expect(heading.runs.map((r: any) => r.text).join("")).toBe("Título grande");
    expect(heading.runs.some((r: any) => r.i === true)).toBe(true);
    const hero = all.find((n) => n.id === "topo")!;
    expect(hero.style.bg).toBe("#111c34");
    expect(hero.style.pad).toEqual([18, 24, 18, 24]);
    const destaque = all.find((n) => n.id === "destaque")!;
    expect(destaque.style.bg).toBe("#fde68a");
    const para = all.find((n) => n.t === "para" && n.runs.some((r: any) => r.href === "https://site.test/outra"))!;
    expect(para.runs.some((r: any) => r.b === true && r.text === "mundo")).toBe(true);
    expect(para.runs.some((r: any) => r.code === true && r.text === "codigo()")).toBe(true);
    const imgs = all.filter((n) => n.t === "image");
    expect(imgs.length).toBe(2);
    expect(imgs[0].src).toBe("https://cdn.example.com/foto.jpg");
    expect(imgs[1].blocked).toBe(true);
    expect(out.meta.blockedSubresources).toBe(1);
    const table = all.find((n) => n.t === "table")!;
    expect(table.rows.length).toBe(2);
    expect(table.rows[1].cells[1].align).toBe("right");
    const yt = all.find((n) => n.t === "embed")!;
    expect(yt.provider).toBe("youtube");
    expect(yt.id).toBe("abc123XYZ_-");
    expect(all.find((n) => n.t === "video")!.src).toBe("rbxassetid://5608384572");
    const select = all.find((n) => n.t === "select")!;
    expect(select.options.length).toBe(2);
    expect(select.options.find((o: any) => o.selected).value).toBe("b");
    const check = all.find((n) => n.t === "check")!;
    expect(check.label).toBe("Aceito");
    expect(check.checked).toBe(true);
    expect(all.find((n) => n.t === "hidden")!.name).toBe("h");
    const btn = all.find((n) => n.t === "button")!;
    expect(btn.kind).toBe("submit");
    expect(btn.label).toBe("Enviar");
    const form = all.find((n) => n.t === "container" && n.tag === "form")!;
    expect(form.formAction).toBe("https://site.test/buscar");
    expect(all.find((n) => n.t === "pre")!.text).toContain("function x()");
  });

  test("example.com-style body CSS: font shorthand, max-width, auto margins, padding, center", () => {
    const html = '<html><head><style>html{color-scheme:light dark;background:light-dark(#eee,#222)}body{font:16px/1.6 system-ui,sans-serif;max-width:26em;margin:auto;padding:25vh 2em 2em;text-align:center}</style></head><body><p>Hello</p></body></html>';
    const out = extractPage(html, "https://example.com/", { includeScripts: false });
    expect(out.page.bg).toBe("#eeeeee");
    expect(out.page.align).toBe("center");
    expect(out.page.center).toBe(true);
    expect(out.page.maxWidth).toBe(416);
    expect(out.page.pad[0]).toBe(175);
    expect(out.page.pad[1]).toBe(32);
    expect(out.page.fs).toBe(16);
  });

  test("MediaWiki article: strips Vector chrome, renders title, infobox columns and figures", () => {
    const html = `<html><head><title>Artigo – Wikipédia</title></head><body>
      <header class="vector-header-container"><nav><a href="/x">Menu principal</a><a href="/y">Navegação</a></nav></header>
      <h1 id="firstHeading"><span>Parque Teste</span></h1>
      <div id="bodyContent">
        <div class="vector-body-before-content"><div class="mw-indicators">★</div><div id="siteSub">Origem: Wikipédia, a enciclopédia livre.</div></div>
        <div id="mw-content-text"><div class="mw-content-ltr mw-parser-output">
          <section class="mwAQ">
            <table class="infobox"><tbody>
              <tr><th class="infobox-above" style="background:#abdb75">Parque Teste</th></tr>
              <tr><td class="infobox-image"><div><img src="/a.jpg" width="250" height="188"></div><div class="infobox-caption">Foto principal</div></td></tr>
              <tr><th class="infobox-label">Tipo</th><td class="infobox-data">público</td></tr>
            </tbody></table>
            <p>Parque <a href="/wiki/Teste">Teste</a> é um parque urbano muito grande com bastante texto para ocupar o parágrafo inicial do artigo.</p>
            <p>Segundo parágrafo do texto de introdução.</p>
          </section>
          <section class="mwOA">
            <div class="mw-heading mw-heading2"><h2 id="História">História</h2></div>
            <p>Conteúdo da seção de história do parque.</p>
            <figure class="mw-default-size"><img src="/b.jpg" width="255" height="191"><figcaption>Legenda da foto</figcaption></figure>
          </section>
        </div></div>
      </div>
      <footer>Rodapé</footer>
    </body></html>`;
    const out = extractPage(html, "https://pt.wikipedia.org/wiki/Parque_Teste", { includeScripts: false });
    const nodes: any[] = out.page.nodes;
    expect(nodes[0].t).toBe("heading");
    expect(nodes[0].runs[0].text).toBe("Parque Teste");
    expect(nodes[0].style.borderBottom).toBe("#a2a9b1");
    expect(out.page.linkColor).toBe("#3366cc");
    const cols = nodes.find((n) => n.t === "columns");
    expect(cols).toBeTruthy();
    expect(cols.left.length).toBeGreaterThanOrEqual(2);
    const ib = cols.right[0];
    expect(ib.t).toBe("infobox");
    expect(ib.images.length).toBe(1);
    expect(ib.rows.length).toBe(1);
    expect(ib.rows[0].label[0].text).toBe("Tipo");
    const fig = nodes.find((n) => n.t === "figure");
    expect(fig).toBeTruthy();
    expect(fig.align).toBe("right");
    expect(fig.caption.map((r: any) => r.text).join("")).toContain("Legenda");
    const json = JSON.stringify(nodes);
    expect(json).not.toContain("Menu principal");
    expect(json).not.toContain("Rodapé");
    const h2 = [...nodes, ...(cols.left || [])].find((n) => n.t === "heading" && n.level === 2);
    expect(h2).toBeTruthy();
    expect(h2.style.borderBottom).toBe("#a2a9b1");
  });

  test("content root selection strips site chrome but keeps article and clickable card links", () => {
    const html = `<html><head><title>Artigo</title><style>
      body { background: #ffffff; color: #1a1a1a; }
      .grid { display: flex; flex-wrap: wrap; }
      .item { padding: 8px; }
      .card { background: #202127; padding: 24px; }
      @media (min-width: 960px) { .item { width: 25%; } }
    </style></head><body>
      <header class="site-header"><a href="/home">Site Logo</a><a href="/about">About</a></header>
      <nav><a href="/a">Nav A</a><a href="/b">Nav B</a></nav>
      <div id="content" class="page-main">
        <aside class="sidebar"><a href="/side">Sidebar link</a></aside>
        <article>
          <h1>Real Article</h1>
          <p>First paragraph of the real article with enough text to be selected as content.</p>
          <div class="grid">
            <div class="item"><a class="card-link" href="/privacy"><article class="card"><h2>Privacy</h2><p>Block ads and trackers.</p></article></a></div>
            <div class="item"><a class="card-link" href="/ai"><article class="card"><h2>AI</h2><p>Machine learning.</p></article></a></div>
            <div class="item"><a class="card-link" href="/games"><article class="card"><h2>Games</h2><p>Play games.</p></article></a></div>
            <div class="item"><a class="card-link" href="/music"><article class="card"><h2>Music</h2><p>Listen to music.</p></article></a></div>
          </div>
          <details class="baseline"><summary>Baseline</summary><p>Hidden extra detail</p></details>
        </article>
      </div>
      <footer>Site Footer</footer>
    </body></html>`;
    const out = extractPage(html, "https://site.test/article", { includeScripts: false });
    const json = JSON.stringify(out.page.nodes);
    expect(json).toContain("Real Article");
    expect(json).toContain("First paragraph of the real article");
    expect(json).not.toContain("Site Logo");
    expect(json).not.toContain("Nav A");
    expect(json).not.toContain("Sidebar link");
    expect(json).not.toContain("Site Footer");
    expect(json).not.toContain("Hidden extra detail");
    const grid = JSON.parse(json);
    function findNode(nodes: any[], pred: (n: any) => boolean): any {
      for (const n of nodes || []) {
        if (!n) continue;
        if (pred(n)) return n;
        const f = findNode(n.blocks || [], pred);
        if (f) return f;
      }
      return null;
    }
    const gridNode = findNode(grid, (n) => n.cls === "grid");
    expect(gridNode?.layout).toEqual({ cols: 4, gap: 0 });
    const card = findNode(grid, (n) => n.cls === "card");
    expect(card?.style?.bg).toBe("#202127");
    const h2 = findNode(grid, (n) => n.cls === "card" && n.t === "container")?.blocks?.find((b: any) => b.t === "heading");
    expect(h2?.runs?.[0]?.href).toBe("https://site.test/privacy");
  });

  test("closed details only render summary; @media desktop rules and dark class apply", () => {
    const html = `<html><body><style>
      body { background: #111111; color: #eeeeee; }
      .sub { color: #000000; }
      .dark .sub { color: #cccccc; }
      .cols { display: flex; flex-direction: row; }
      @media (max-width: 700px) { .cols { display: block; } }
      @media (min-width: 800px) { .btn { width: 25%; } }
      .btn { padding: 0 20px; background: #78b3e2; }
    </style>
      <main><h1>Dark page</h1><p>Body content text for root selection threshold in this test case.</p>
      <p class="sub">Subtitle</p>
      <details><summary>Summary only</summary><p>Should not appear</p></details>
      <div class="cols"><a class="btn" href="/x">Button</a><span>Other</span></div>
      </main>
    </body></html>`;
    const out = extractPage(html, "https://dark.test/", { includeScripts: false });
    const json = JSON.stringify(out.page.nodes);
    expect(json).toContain("Summary only");
    expect(json).not.toContain("Should not appear");
    expect(json).toContain("#cccccc");
    const engine = new CssEngine([".cols{display:flex;flex-direction:row}@media (max-width:700px){.cols{display:block}}@media (min-width:800px){.btn{width:25%}}"]);
    expect(engine.ruleCount).toBeGreaterThan(0);
  });

  test("nav inside semantic main is kept, background is not inherited, lazy images fall back to srcset", () => {
    const html = `<html><head><style>
      body { background: #112233; color: #eeeeee; }
      .card { background: #202127; padding: 12px; }
    </style></head><body>
      <nav class="site-nav"><a href="/outside">Outside menu</a></nav>
      <main>
        <h1>Portal</h1>
        <p>This portal page has enough readable text inside the main element to be selected as the content root, with several words to pass the minimum content length threshold used by the extractor for semantic roots.</p>
        <nav class="language-list"><a href="/en">English</a><a href="/pt">Português</a></nav>
        <div class="card"><p>Inside card paragraph.</p></div>
        <img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" data-src="/real.jpg" alt="Lazy photo">
        <img srcset="/small.jpg 300w, /large.jpg 900w" alt="Srcset photo">
      </main>
    </body></html>`;
    const out = extractPage(html, "https://portal.test/", { includeScripts: false });
    const json = JSON.stringify(out.page.nodes);
    expect(json).toContain("English");
    expect(json).toContain("Português");
    expect(json).not.toContain("Outside menu");
    const all: any[] = [];
    const walk = (arr: any[]) => { for (const n of arr || []) { if (!n) continue; all.push(n); if (n.blocks) walk(n.blocks); if (n.items) for (const it of n.items) if (it && it.children) walk(it.children); } };
    walk(out.page.nodes);
    const card = all.find((n) => n.cls === "card");
    expect(card?.style?.bg).toBe("#202127");
    const insideP = all.find((n) => n.t === "para" && (n.runs || []).some((r: any) => (r.text || "").includes("Inside card")));
    expect(insideP?.style?.bg).toBeUndefined();
    const imgs = all.filter((n) => n.t === "image");
    expect(imgs.some((i) => i.src === "https://portal.test/real.jpg")).toBe(true);
    expect(imgs.some((i) => i.src === "https://portal.test/large.jpg")).toBe(true);
  });

  test("layout tables fall through to container flow (Hacker News style)", () => {
    const html = '<table id="main"><tr><td><table><tr><td bgcolor="#ff6600"><a href="/">HN</a></td></tr></table></td></tr><tr><td><table class="itemlist"><tr><td>1.</td><td><a href="/x">Story</a></td></tr></table></td></tr></table>';
    const out = extractPage(html, "https://news.ycombinator.com/", { includeScripts: false });
    const all: any[] = [];
    walk(out.page.nodes, (n) => all.push(n));
    expect(all.some((n) => n.t === "table")).toBe(true);
    expect(JSON.stringify(out.page.nodes)).toContain('"Story"');
  });
});
