// Safe fetching + HTML-to-tree pipeline.

import { parseDocument } from "htmlparser2";
import { isTag, isText, type AnyNode, type Element } from "domhandler";
import { safeUrl, resolveUrl, hostOf, isHttpUrl } from "./url";
import { collectStylesheets, extractFromDom, extractPage } from "./extract";
import type { OisdList } from "./oisd";

export class HttpError extends Error {
  code: string;
  extra: Record<string, any>;
  constructor(code: string, message: string, extra: Record<string, any> = {}) {
    super(message);
    this.code = code;
    this.extra = extra;
  }
}

export interface Deps {
  oisd: OisdList;
  includeScripts?: boolean;
  timeoutMs?: number;
  fetchImpl?: typeof fetch;
}

export interface FetchedResource {
  status: number;
  finalUrl: string;
  contentType: string;
  mime: string;
  charset: string | null;
  bytes: Uint8Array;
  text: string;
  truncated: boolean;
}

const BROWSER_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 TinyBrowserRoblox/0.1";

export function oisdBrief(oisd: OisdList) {
  const s = oisd.stats();
  return { entries: s.entries, version: s.version, lastModified: s.lastModified };
}

export function fail(code: string, message: string, extra: Record<string, any> = {}, deps?: Deps) {
  return { ok: false as const, error: code, code, message, ...extra, ...(deps ? { oisd: oisdBrief(deps.oisd) } : {}) };
}

export async function fetchResource(rawUrl: string, deps: Deps, options: { maxBytes?: number; timeoutMs?: number; accept?: string; method?: string; body?: string; headers?: Record<string, string> } = {}): Promise<FetchedResource> {
  const check = safeUrl(rawUrl);
  if (!check.ok) throw new HttpError(check.reason, check.reason === "private_host" ? "Enderecos privados/locais sao bloqueados pelo gateway" : "URL invalida");
  let current = check.url;
  if (deps.oisd.isBlockedUrl(current)) {
    const host = hostOf(current);
    throw new HttpError("blocked", "Dominio bloqueado pelo Shield OISD", { host, url: current, code: "OISD_BLOCKED" });
  }
  const maxBytes = options.maxBytes ?? 2_500_000;
  const timeoutMs = options.timeoutMs ?? deps.timeoutMs ?? 12_000;
  const fetchImpl = deps.fetchImpl || fetch;
  const redirects: { from: string; to: string; status: number }[] = [];
  for (let hop = 0; hop <= 5; hop++) {
    const method = options.method || (options.body ? "POST" : "GET");
    let res!: Response;
    for (let attempt = 0; ; attempt++) {
      try {
        res = await fetchImpl(current, {
          method,
          body: options.body,
          redirect: "manual",
          headers: {
            "user-agent": BROWSER_UA,
            accept: options.accept || "text/html,application/xhtml+xml,application/xml;q=0.9,text/plain;q=0.8,*/*;q=0.5",
            "accept-language": "pt-BR,pt;q=0.9,en-US;q=0.8,en;q=0.7",
            ...(options.body ? { "content-type": "application/x-www-form-urlencoded" } : {}),
            ...(options.headers || {}),
          },
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch (e: any) {
        const name = e?.name || "";
        if (name === "TimeoutError" || name === "AbortError") throw new HttpError("timeout", "Tempo esgotado ao buscar a pagina", { url: current });
        throw new HttpError("fetch_failed", "Falha de rede: " + (e?.message || String(e)), { url: current });
      }
      // Wikimedia/Vercel sometimes answers 429 from a rate-limited egress IP; retry a couple times.
      if (attempt < 2 && method === "GET" && (res.status === 429 || res.status === 503 || res.status === 502 || res.status === 504)) {
        try { await res.body?.cancel(); } catch {}
        await new Promise((r) => setTimeout(r, attempt === 0 ? 600 : 1400));
        continue;
      }
      break;
    }
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get("location");
      if (!loc) throw new HttpError("fetch_failed", "Redirecionamento sem destino", { url: current, status: res.status });
      let next: string;
      try { next = new URL(loc, current).href; } catch { throw new HttpError("fetch_failed", "Redirecionamento invalido", { url: current }); }
      const nextCheck = safeUrl(next);
      if (!nextCheck.ok) throw new HttpError(nextCheck.reason, "Redirecionamento para endereco nao permitido", { url: next, redirectFrom: current });
      if (deps.oisd.isBlockedUrl(next)) {
        const host = hostOf(next);
        throw new HttpError("blocked", "Dominio bloqueado pelo Shield OISD (apos redirecionamento)", { host, url: next, code: "OISD_BLOCKED", redirectFrom: current });
      }
      redirects.push({ from: current, to: next, status: res.status });
      current = next;
      if (hop === 5) throw new HttpError("fetch_failed", "Muitos redirecionamentos", { url: current });
      try { await res.body?.cancel(); } catch {}
      continue;
    }
    const contentType = (res.headers.get("content-type") || "").trim();
    const mime = contentType.split(";")[0].trim().toLowerCase();
    const charsetMatch = contentType.match(/charset\s*=\s*["']?([\w-]+)/i);
    const bytes = await readBodyCapped(res, maxBytes);
    const truncated = bytes.truncated;
    const data = bytes.bytes;
    const charset = charsetMatch ? charsetMatch[1].toLowerCase() : null;
    const text = decodeBody(data, charset, mime);
    return { status: res.status, finalUrl: current, contentType, mime, charset, bytes: data, text, truncated };
  }
  throw new HttpError("fetch_failed", "Falha ao buscar", { url: current });
}

async function readBodyCapped(res: Response, maxBytes: number): Promise<{ bytes: Uint8Array; truncated: boolean }> {
  if (!res.body) {
    const ab = new Uint8Array(await res.arrayBuffer());
    return ab.byteLength > maxBytes ? { bytes: ab.slice(0, maxBytes), truncated: true } : { bytes: ab, truncated: false };
  }
  const reader = res.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0, truncated = false;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      if (total + value.byteLength > maxBytes) {
        chunks.push(value.slice(0, maxBytes - total));
        total = maxBytes;
        truncated = true;
        try { await reader.cancel(); } catch {}
        break;
      }
      chunks.push(value);
      total += value.byteLength;
    }
  } catch (e: any) {
    if (e?.name === "TimeoutError" || e?.name === "AbortError") throw new HttpError("timeout", "Tempo esgotado lendo a resposta");
    throw e;
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) { out.set(c, off); off += c.byteLength; }
  return { bytes: out, truncated };
}

export function decodeBody(bytes: Uint8Array, headerCharset: string | null, mime: string): string {
  let charset = headerCharset;
  if (!charset) {
    const head = new TextDecoder("latin1").decode(bytes.slice(0, 4096));
    const m = head.match(/<meta[^>]+charset\s*=\s*["']?([\w-]+)/i);
    if (m) charset = m[1].toLowerCase();
  }
  if (!charset) charset = "utf-8";
  const aliases: Record<string, string> = { "iso-8859-1": "windows-1252", "latin1": "windows-1252", "us-ascii": "utf-8", "utf8": "utf-8" };
  charset = aliases[charset] || charset;
  try { return new TextDecoder(charset, { fatal: false }).decode(bytes); }
  catch { return new TextDecoder("utf-8", { fatal: false }).decode(bytes); }
}

export function escapeHtml(s: unknown): string {
  return String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}
export function escapeAttr(s: unknown): string { return escapeHtml(s); }

function titleFromUrl(url: string): string {
  try {
    const u = new URL(url);
    const seg = decodeURIComponent(u.pathname.split("/").filter(Boolean).pop() || "");
    return seg.replace(/\.[a-z0-9]{1,6}$/i, "") || u.hostname;
  } catch { return "Documento"; }
}

function syntheticResult(html: string, pageUrl: string, displayUrl: string, deps: Deps, metaExtra: Record<string, any> = {}) {
  const parsed = extractPage(html, pageUrl, { includeScripts: false, isBlocked: (u) => deps.oisd.isBlockedUrl(u) });
  return {
    ok: true as const,
    requestedUrl: displayUrl,
    url: displayUrl,
    resolveBase: pageUrl,
    status: 200,
    contentType: "text/html",
    title: parsed.title, description: parsed.description, siteName: parsed.siteName, themeColor: parsed.themeColor, lang: parsed.lang,
    page: parsed.page,
    scripts: [],
    meta: { ...parsed.meta, bytes: html.length, ms: 0, truncated: false, ...metaExtra },
    oisd: oisdBrief(deps.oisd),
  };
}

function treeTextLen(nodes: any[]): number {
  let len = 0;
  const runs = (rs: any[] | undefined) => { for (const r of rs || []) len += (r?.text || "").length; };
  const visit = (arr: any) => {
    if (!Array.isArray(arr)) return;
    for (const n of arr) {
      if (!n || typeof n !== "object") continue;
      if (Array.isArray(n.runs)) runs(n.runs);
      if (Array.isArray(n.items)) for (const it of n.items) { if (!it) continue; runs(it.runs); if (Array.isArray(it.children)) visit(it.children); }
      if (Array.isArray(n.rows)) for (const row of n.rows) if (row && Array.isArray(row.cells)) for (const c of row.cells) runs(c?.runs);
      if (Array.isArray(n.left)) visit(n.left);
      if (Array.isArray(n.right)) visit(n.right);
      if (Array.isArray(n.blocks)) visit(n.blocks);
    }
  };
  visit(nodes);
  return len;
}

function rawTextNode(node: AnyNode): string {
  if (isText(node)) return node.data || "";
  if (!isTag(node)) return "";
  const tag = node.name.toLowerCase();
  if (tag === "script" || tag === "style" || tag === "template") return "";
  let out = "";
  for (const c of node.children || []) out += rawTextNode(c);
  return out;
}

function collectFallbackLinks(dom: AnyNode, baseUrl: string): { text: string; href: string }[] {
  const out: { text: string; href: string }[] = [];
  const seen = new Set<string>();
  const visit = (n: AnyNode) => {
    if (isTag(n)) {
      const tag = n.name.toLowerCase();
      if (tag === "script" || tag === "style" || tag === "template" || tag === "svg") return;
      if (tag === "a") {
        const rawHref = ((n.attribs && n.attribs.href) || "").trim();
        let text = rawTextNode(n).replace(/\s+/g, " ").trim().slice(0, 120);
        if (rawHref && text.length >= 2 && !/^(skip|pular|ir para o conte|voltar ao topo)/i.test(text)) {
          if (!/^(javascript:|mailto:|tel:|#)/i.test(rawHref)) {
            let href = rawHref.startsWith("//") ? "https:" + rawHref : rawHref;
            const resolved = resolveUrl(href, baseUrl);
            if (resolved && !seen.has(resolved)) {
              seen.add(resolved);
              out.push({ text, href: resolved });
            }
          }
        }
      }
    }
    for (const c of (n as any).children || []) visit(c);
  };
  visit(dom);
  return out.slice(0, 28);
}

function findNoscriptText(dom: AnyNode): string {
  let out = "";
  const visit = (n: AnyNode) => {
    if (isTag(n)) {
      if (n.name.toLowerCase() === "noscript") {
        const txt = rawTextNode(n).replace(/<[^>]*>/g, " ").replace(/&nbsp;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim();
        if (txt.length > 30) out += (out ? "\n\n" : "") + txt.slice(0, 2500);
        return;
      }
    }
    for (const c of (n as any).children || []) visit(c);
  };
  visit(dom);
  return out;
}

function searchQueryFromUrl(url: string): string | null {
  try {
    const u = new URL(url);
    const host = u.hostname.replace(/^www\.|^m\./, "").toLowerCase();
    const known = /(^|\.)(google\.[a-z.]+|bing\.com|duckduckgo\.com|search\.yahoo\.com|yahoo\.com|yandex\.[a-z]+|baidu\.com|search\.brave\.com|brave\.com|ecosia\.org|startpage\.com|qwant\.com|mojeek\.com|ask\.com|aol\.com|search\.marginalia\.nu|marginalia\.nu)$/;
    if (!known.test(host) && !/\/search\b/i.test(u.pathname)) return null;
    for (const k of ["q", "query", "p", "text", "wd", "search_query"]) {
      const v = u.searchParams.get(k);
      if (v && v.trim().length >= 2) return v.trim().slice(0, 200);
    }
  } catch {}
  return null;
}

function buildJsFallback(dom: AnyNode, finalUrl: string, parsed: any): { blocks: any[]; linkCount: number } {
  const title = parsed.title || hostOf(finalUrl) || "Pagina";
  const links = collectFallbackLinks(dom, finalUrl);
  const noscript = findNoscriptText(dom);
  const blocks: any[] = [{ t: "heading", level: 1, tag: "h1", runs: [{ text: title }], style: { fs: 28, bold: true } }];
  if (parsed.description) blocks.push({ t: "para", tag: "p", runs: [{ text: parsed.description }] });
  if (noscript) {
    for (const part of noscript.split(/\n{2,}/)) {
      const tx = part.trim();
      if (tx) blocks.push({ t: "para", tag: "p", runs: [{ text: tx.slice(0, 1500) }] });
    }
  }
  blocks.push({ t: "note", tone: "muted", text: "Esta pagina depende de JavaScript ou bloqueou a leitura automatica." + (links.length ? " Mostrando os links encontrados no HTML original:" : "") });
  if (links.length) {
    blocks.push({ t: "list", ordered: false, start: 1, tag: "ul", items: links.map((l) => ({ runs: [{ text: l.text, href: l.href }] })) });
  }
  return { blocks, linkCount: links.length };
}

export async function renderUrl(rawUrl: string, deps: Deps) {
  const t0 = Date.now();
  let res: FetchedResource;
  try {
    res = await fetchResource(rawUrl, deps, { maxBytes: 2_500_000, timeoutMs: deps.timeoutMs ?? 12_000 });
  } catch (e) {
    if (e instanceof HttpError) {
      const extra: Record<string, any> = { ...e.extra };
      if (e.code === "blocked") return fail("blocked", e.message, extra, deps);
      return fail(e.code === "private_host" || e.code === "invalid_url" ? e.code : e.code, e.message, extra, deps);
    }
    return fail("fetch_failed", "Erro inesperado: " + (e as any)?.message, {}, deps);
  }
  const { finalUrl, status, mime, text, bytes, truncated } = res;
  if (status >= 400) {
    return fail("http_error", "O site respondeu HTTP " + status, { url: finalUrl, status }, deps);
  }
  const isHtml = mime === "text/html" || mime === "application/xhtml+xml" || mime === "application/xml" || mime === "text/xml" || (mime === "" && /^\s*</.test(text));
  if (isHtml) {
    const dom = parseDocument(text, { decodeEntities: true, lowerCaseTags: true, lowerCaseAttributeNames: true } as any) as unknown as AnyNode;
    const linkedCss = new Map<string, string>();
    let extraBlocked = 0;
    const blockedHosts = new Set<string>();
    const sheetUrls = collectStylesheets(dom, finalUrl);
    await Promise.all(sheetUrls.map(async (cssUrl) => {
      if (deps.oisd.isBlockedUrl(cssUrl)) { extraBlocked++; blockedHosts.add(hostOf(cssUrl)); return; }
      try {
        const cssRes = await fetchResource(cssUrl, { ...deps, timeoutMs: Math.min(deps.timeoutMs ?? 12_000, 6000) }, { maxBytes: 600_000, timeoutMs: 2500, accept: "text/css,*/*;q=0.1" });
        const cm = cssRes.mime;
        if (cm === "text/css" || cm === "text/plain" || cm === "" || cm === "text/html") linkedCss.set(cssUrl, cssRes.text);
      } catch (e) {
        if (e instanceof HttpError && e.code === "blocked") { extraBlocked++; blockedHosts.add(hostOf(cssUrl)); }
      }
    }));
    const parsed = extractFromDom(dom, finalUrl, { includeScripts: deps.includeScripts !== false, isBlocked: (u) => deps.oisd.isBlockedUrl(u), linkedCss });
    let fallbackKind = "";
    if (treeTextLen(parsed.page.nodes) < 100) {
      const q = searchQueryFromUrl(finalUrl);
      if (q) {
        try {
          const mod: any = await import("./search");
          const sr: any = await mod.renderSearch(q, deps);
          if (sr && sr.ok) {
            sr.url = finalUrl;
            sr.requestedUrl = rawUrl;
            sr.meta = { ...sr.meta, bytes: bytes.byteLength, ms: Date.now() - t0, originalTitle: parsed.title, searchFallback: true };
            return sr;
          }
        } catch {}
      }
      const fb = buildJsFallback(dom, finalUrl, parsed);
      if (fb.linkCount || treeTextLen(parsed.page.nodes) < 60) {
        parsed.page.nodes = fb.blocks;
        parsed.meta.blocks = fb.blocks.length;
        parsed.meta.chars = treeTextLen(fb.blocks);
        fallbackKind = "js";
      }
    }
    return {
      ok: true as const,
      requestedUrl: rawUrl,
      url: finalUrl,
      status,
      contentType: res.mime || "text/html",
      title: parsed.title,
      description: parsed.description,
      siteName: parsed.siteName,
      themeColor: parsed.themeColor,
      lang: parsed.lang,
      page: parsed.page,
      scripts: parsed.scripts,
      meta: {
        ...parsed.meta,
        blocks: parsed.meta.blocks,
        bytes: bytes.byteLength,
        ms: Date.now() - t0,
        truncated: truncated || parsed.meta.truncated,
        cssSheets: linkedCss.size,
        blockedSubresources: parsed.meta.blockedSubresources + extraBlocked,
        blockedHosts: Array.from(new Set([...parsed.meta.blockedHosts, ...blockedHosts])).slice(0, 12),
        ...(fallbackKind ? { jsFallback: true } : {}),
      },
      oisd: oisdBrief(deps.oisd),
    };
  }
  if (mime === "text/plain" || mime === "text/markdown" || mime === "text/csv" || mime === "application/json" || mime.endsWith("+json")) {
    let bodyText = text;
    if (mime.includes("json")) {
      try { bodyText = JSON.stringify(JSON.parse(text), null, 2); } catch {}
    }
    const title = titleFromUrl(finalUrl);
    const html = '<!doctype html><html><head><meta charset="utf-8"><title>' + escapeHtml(title) + '</title><style>body{background-color:#0b1020;color:#e2e8f0;font-family:monospace;font-size:14px}pre{white-space:pre-wrap}</style></head><body><div style="padding:24px"><h2>' + escapeHtml(title) + '</h2><pre>' + escapeHtml(bodyText.slice(0, 120000)) + '</pre></div></body></html>';
    const out = syntheticResult(html, finalUrl, rawUrl, { ...deps, includeScripts: false }, { bytes: bytes.byteLength, ms: Date.now() - t0, truncated });
    out.url = finalUrl; out.contentType = mime;
    return out;
  }
  if (mime.startsWith("image/") && !mime.includes("svg")) {
    const title = titleFromUrl(finalUrl);
    const html = '<!doctype html><html><head><meta charset="utf-8"><title>' + escapeHtml(title) + '</title><style>body{background-color:#0b1020;color:#e2e8f0}</style></head><body><div style="padding:24px"><h2>' + escapeHtml(title) + '</h2><img src="' + escapeAttr(finalUrl) + '" alt="' + escapeAttr(title) + '"></div></body></html>';
    const out = syntheticResult(html, finalUrl, rawUrl, { ...deps, includeScripts: false }, { bytes: bytes.byteLength, ms: Date.now() - t0, truncated });
    out.url = finalUrl; out.contentType = mime;
    return out;
  }
  return fail("unsupported", "Tipo de conteudo nao suportado: " + (mime || "desconhecido"), { url: finalUrl, status, contentType: res.mime }, deps);
}

// Re-export helpers used by search/demo modules.
export { hostOf, resolveUrl, isHttpUrl };
