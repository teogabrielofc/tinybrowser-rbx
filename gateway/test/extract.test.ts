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

  test("layout tables fall through to container flow (Hacker News style)", () => {
    const html = '<table id="main"><tr><td><table><tr><td bgcolor="#ff6600"><a href="/">HN</a></td></tr></table></td></tr><tr><td><table class="itemlist"><tr><td>1.</td><td><a href="/x">Story</a></td></tr></table></td></tr></table>';
    const out = extractPage(html, "https://news.ycombinator.com/", { includeScripts: false });
    const all: any[] = [];
    walk(out.page.nodes, (n) => all.push(n));
    expect(all.some((n) => n.t === "table")).toBe(true);
    expect(JSON.stringify(out.page.nodes)).toContain('"Story"');
  });
});
