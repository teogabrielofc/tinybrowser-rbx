// Web search for the address bar. Tries DuckDuckGo Lite (POST, no captcha)
// and falls back to the Wikipedia search API when DDG throttles us.

import { parseDocument } from "htmlparser2";
import { isTag, isText, type AnyNode, type Element } from "domhandler";
import { extractPage } from "./extract";
import { oisdBrief, fail, escapeHtml, escapeAttr, type Deps } from "./render";

interface SearchResult { title: string; url: string; snippet: string; displayUrl: string }

function rawText(node: AnyNode): string {
  if (isText(node)) return node.data || "";
  if (!isTag(node)) return "";
  let out = "";
  for (const c of node.children || []) out += rawText(c);
  return out;
}
function collapse(s: string): string { return s.replace(/[ \t\r\n\f]+/g, " ").trim(); }
function classOf(el: Element): string { return ((el.attribs && el.attribs.class) || "").toLowerCase(); }
function walk(node: AnyNode, fn: (el: Element) => void): void {
  if (isTag(node)) fn(node);
  for (const c of (node as any)?.children || []) walk(c, fn);
}
function hostOfUrl(url: string): string {
  try { return new URL(url).hostname.replace(/^www\./, ""); } catch { return ""; }
}
function decodeDdgHref(href: string): string | null {
  let h = href.trim();
  if (!h) return null;
  if (h.startsWith("//")) h = "https:" + h;
  try {
    const u = new URL(h);
    const uddg = u.searchParams.get("uddg");
    if (uddg) {
      try { return decodeURIComponent(uddg); } catch { return uddg; }
    }
    if (u.hostname.endsWith("duckduckgo.com")) return null;
    return u.href;
  } catch { return null; }
}

async function duckDuckGoLite(q: string): Promise<SearchResult[]> {
  const res = await fetch("https://lite.duckduckgo.com/lite/", {
    method: "POST",
    headers: {
      "content-type": "application/x-www-form-urlencoded",
      "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
      "accept-language": "pt-BR,pt;q=0.9,en;q=0.8",
    },
    body: "q=" + encodeURIComponent(q),
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) return [];
  const html = await res.text();
  if (/captcha|anomaly/i.test(html) && !/result-link/i.test(html)) return [];
  const dom = parseDocument(html, { decodeEntities: true } as any) as unknown as AnyNode;
  const linkEls: Element[] = [], snippetEls: Element[] = [], linkTextEls: Element[] = [];
  walk(dom, (el) => {
    const cls = classOf(el);
    if (el.name === "a" && cls.includes("result-link")) linkEls.push(el);
    else if (cls.includes("result-snippet")) snippetEls.push(el);
    else if (cls.includes("link-text")) linkTextEls.push(el);
  });
  const out: SearchResult[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < linkEls.length && out.length < 14; i++) {
    const a = linkEls[i];
    const href = (a.attribs && a.attribs.href) || "";
    const url = decodeDdgHref(href);
    if (!url || !/^https?:\/\//i.test(url)) continue;
    if (seen.has(url)) continue;
    const title = collapse(rawText(a));
    if (!title) continue;
    seen.add(url);
    const snippet = collapse(rawText(snippetEls[i] || { type: "text", data: "", children: [] } as any)).slice(0, 320);
    const disp = collapse(rawText(linkTextEls[i] || { type: "text", data: "", children: [] } as any)) || hostOfUrl(url);
    out.push({ title: title.slice(0, 160), url, snippet, displayUrl: disp.slice(0, 100) });
  }
  return out;
}

async function wikiSearch(q: string, lang: string): Promise<SearchResult[]> {
  const api = "https://" + lang + ".wikipedia.org/w/api.php?action=query&generator=search&gsrsearch=" + encodeURIComponent(q) + "&gsrlimit=8&prop=pageimages%7Cextracts&exintro=1&explaintext=1&exsentences=2&piprop=thumbnail&pithumbsize=400&format=json&origin=*";
  const res = await fetch(api, { headers: { "user-agent": "TinyBrowserRoblox/0.1 (gateway search)" }, signal: AbortSignal.timeout(9000) });
  if (!res.ok) return [];
  const data: any = await res.json();
  const pages = Object.values(data?.query?.pages || {}) as any[];
  pages.sort((a, b) => (a.index ?? 0) - (b.index ?? 0));
  return pages.slice(0, 8).map((p) => ({
    title: String(p.title || ""),
    url: "https://" + lang + ".wikipedia.org/wiki/" + encodeURIComponent(String(p.title || "").replace(/ /g, "_")),
    snippet: String(p.extract || "").replace(/[\r\n]+/g, " ").trim().slice(0, 320),
    displayUrl: lang + ".wikipedia.org › wiki › " + String(p.title || "").replace(/ /g, "_"),
  })).filter((r) => r.title);
}

function buildSearchHtml(q: string, results: SearchResult[], sourceLabel: string): string {
  const cards = results.map((r) =>
    '<div class="card">' +
      '<div class="r-title"><a href="' + escapeAttr(r.url) + '">' + escapeHtml(r.title) + '</a></div>' +
      '<div class="r-url">' + escapeHtml(r.displayUrl || hostOfUrl(r.url)) + '</div>' +
      (r.snippet ? '<div class="r-snip">' + escapeHtml(r.snippet) + '</div>' : '') +
    '</div>'
  ).join("\n");
  return '<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Busca: ' + escapeHtml(q) + '</title><style>' +
    'body{background-color:#f4f6fb;color:#0f172a}' +
    '.bar{background-color:#0b1220;padding:20px 26px}' +
    '.brand{color:#7dd3fc;font-size:12px;font-weight:bold}' +
    '.q{color:#ffffff;font-size:26px;font-weight:bold}' +
    '.sub{color:#94a3b8;font-size:13px}' +
    '.searchbox{padding:18px 26px 4px 26px}' +
    '.meta{color:#64748b;font-size:13px;padding:4px 26px 0 26px}' +
    '.card{background-color:#ffffff;padding:14px 18px}' +
    '.r-title{font-size:20px;font-weight:bold}' +
    '.r-url{color:#15803d;font-size:13px}' +
    '.r-snip{color:#334155;font-size:15px}' +
    '.footer{color:#64748b;font-size:13px;padding:14px 26px 30px 26px}' +
    '</style></head><body>' +
    '<div class="bar"><div class="brand">TINYBROWSER RBX · BUSCA</div><div class="q">' + escapeHtml(q) + '</div><div class="sub">' + results.length + ' resultado(s) · ' + escapeHtml(sourceLabel) + '</div></div>' +
    '<div class="searchbox"><form action="tb://search" method="get"><input type="search" name="q" value="' + escapeAttr(q) + '" placeholder="Buscar na web"><button type="submit">Buscar</button></form></div>' +
    '<div class="meta">Resultados da web aberta. Dominios da lista Shield OISD continuam bloqueados ao abrir.</div>' +
    cards +
    '<div class="footer">Sem resultados? Tente termos mais curtos ou em ingles. A busca usa DuckDuckGo Lite com fallback para a Wikipedia.</div>' +
    '</body></html>';
}

export async function renderSearch(rawQ: string, deps: Deps) {
  const t0 = Date.now();
  const q = String(rawQ || "").replace(/\s+/g, " ").trim().slice(0, 200);
  if (!q) return fail("invalid_query", "Digite algo para buscar", {}, deps);
  let results: SearchResult[] = [];
  let engine = "duckduckgo-lite";
  try { results = await duckDuckGoLite(q); } catch { results = []; }
  if (!results.length) {
    engine = "wikipedia";
    try { results = await wikiSearch(q, "pt"); } catch { results = []; }
    if (!results.length) { try { results = await wikiSearch(q, "en"); } catch { results = []; } }
  }
  if (!results.length) {
    return fail("search_failed", "Nenhum resultado encontrado (DuckDuckGo e Wikipedia falharam)", { query: q }, deps);
  }
  const label = engine === "duckduckgo-lite" ? "DuckDuckGo Lite" : "Wikipedia";
  const html = buildSearchHtml(q, results, label);
  const parsed = extractPage(html, "https://search.tinybrowser.local/", { includeScripts: false, isBlocked: (u) => deps.oisd.isBlockedUrl(u) });
  const displayUrl = "tb://search?q=" + encodeURIComponent(q);
  return {
    ok: true as const,
    requestedUrl: displayUrl,
    url: displayUrl,
    status: 200,
    contentType: "text/html",
    title: "Busca: " + q,
    description: results.length + " resultados (" + label + ")",
    page: parsed.page,
    scripts: [],
    meta: { ...parsed.meta, bytes: html.length, ms: Date.now() - t0, truncated: false, searchEngine: engine, resultCount: results.length },
    oisd: oisdBrief(deps.oisd),
  };
}
