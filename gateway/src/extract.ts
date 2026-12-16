// HTML -> TinyBrowser render tree. Everything the Roblox client needs is
// flattened into plain JSON: block nodes, inline runs, resolved styles, form
// controls, media cards and (optionally) inline scripts for TinyJS.

import { parseDocument } from "htmlparser2";
import { isTag, isText, type AnyNode, type Element } from "domhandler";
import * as DomUtils from "domutils";
import { CssEngine, ROOT_STYLE, styleToJson, parseColor, readableOn, isDark, type ComputedStyle, type FontKind } from "./css";
import { resolveUrl, isHttpUrl, hostOf } from "./url";

export interface ExtractOptions {
  includeScripts?: boolean;
  isBlocked?: (url: string) => boolean;
  linkedCss?: Map<string, string>;
  maxBlocks?: number;
}

interface Run {
  text: string;
  b?: boolean; i?: boolean; u?: boolean; s?: boolean;
  c?: string; fs?: number; font?: FontKind; code?: boolean; href?: string;
}

const HEADINGS = new Set(["h1", "h2", "h3", "h4", "h5", "h6"]);
const SKIP_TAGS = new Set(["script", "style", "link", "meta", "title", "head", "base", "noscript", "template", "source", "track", "wbr", "param", "map", "area", "dialog", "option", "optgroup"]);
const CONTROL_TAGS = new Set(["input", "textarea", "select", "button"]);
const SKIP_CHROME_TAGS = new Set(["nav", "footer"]);
const SKIP_ROLES = new Set(["navigation", "contentinfo", "complementary", "dialog", "alertdialog", "search"]);
const CONTAINER_TAGS = new Set(["div", "section", "article", "main", "header", "aside", "figure", "figcaption", "details", "summary", "fieldset", "legend", "dl", "dt", "dd", "address", "center", "hgroup", "body", "html", "caption"]);
const BLOCK_TAGS = new Set([
  ...HEADINGS, ...CONTAINER_TAGS, "p", "ul", "ol", "li", "blockquote", "pre", "hr", "table",
  "thead", "tbody", "tfoot", "tr", "td", "th", "form", "menu",
]);

function rawText(node: AnyNode): string {
  if (isText(node)) return node.data || "";
  if (!isTag(node)) {
    let out = "";
    for (const c of (node as any)?.children || []) out += rawText(c);
    return out;
  }
  const tag = node.name.toLowerCase();
  if (tag === "br") return "\n";
  let out = "";
  for (const c of node.children || []) {
    if (isTag(c)) {
      const ct = c.name.toLowerCase();
      if (ct === "script" || ct === "style" || ct === "noscript" || ct === "template") continue;
    }
    out += rawText(c);
  }
  return out;
}

function collapseWs(s: string): string {
  return s.replace(/[ \t\r\n\f]+/g, " ").trim();
}

function applyTransform(text: string, transform: ComputedStyle["transform"]): string {
  if (!transform) return text;
  if (transform === "uppercase") return text.toUpperCase();
  if (transform === "lowercase") return text.toLowerCase();
  if (transform === "capitalize") return text.replace(/(^|\s)(\S)/g, (_m, a, b) => a + b.toUpperCase());
  return text;
}

function hasAttr(el: Element, name: string): boolean {
  return el.attribs && Object.prototype.hasOwnProperty.call(el.attribs, name);
}
function attr(el: Element, name: string): string | undefined {
  return el.attribs ? el.attribs[name] : undefined;
}
function isHidden(el: Element): boolean {
  if (hasAttr(el, "hidden")) return true;
  if (attr(el, "aria-hidden") === "true" && !rawText(el).trim()) return true;
  return false;
}
function intAttr(el: Element, name: string, min: number, max: number): number | undefined {
  const v = parseInt(attr(el, name) || "", 10);
  if (Number.isNaN(v)) return undefined;
  return Math.max(min, Math.min(max, v));
}

function walkElements(node: AnyNode, fn: (el: Element) => void): void {
  if (isTag(node)) fn(node);
  for (const c of (node as any)?.children || []) walkElements(c, fn);
}

function collectRows(el: Element, out: Element[], depth = 0): void {
  if (depth > 12 || out.length >= 80) return;
  for (const c of el.children || []) {
    if (!isTag(c)) continue;
    const tag = c.name.toLowerCase();
    if (tag === "tr") { out.push(c); continue; }
    if (tag === "table") continue; // nested tables are flattened to text
    if (["thead", "tbody", "tfoot"].includes(tag)) { collectRows(c, out, depth + 1); continue; }
    collectRows(c, out, depth + 1);
  }
}

const LAYOUTY_TAGS = new Set(["table", "ul", "ol", "dl", "form", "pre", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6", "p", "div", "section", "article", "nav", "header", "footer", "figure", "main", "hr"]);

// Layout tables (old-school sites like Hacker News) wrap whole page sections.
// Rendering them as data grids would drop nested blocks, so they fall through to
// the normal container flow and their nested tables are handled individually.
function isLayoutTable(el: Element): boolean {
  const role = (attr(el, "role") || "").toLowerCase();
  if (role === "presentation" || role === "none") return true;
  const cls = (attr(el, "class") || "").toLowerCase();
  if (cls.includes("layout")) return true;
  const rows: Element[] = [];
  collectRows(el, rows);
  if (!rows.length) return true;
  let maxCols = 0;
  for (const tr of rows) {
    const cells: Element[] = [];
    for (const c of tr.children || []) {
      if (isTag(c) && (c.name === "td" || c.name === "th")) cells.push(c);
    }
    maxCols = Math.max(maxCols, cells.length);
    for (const cell of cells) {
      let complex = false;
      const visit = (n: AnyNode, depth: number) => {
        if (complex || !isTag(n) || depth > 8) return;
        if (n !== cell && LAYOUTY_TAGS.has(n.name.toLowerCase())) { complex = true; return; }
        for (const cc of n.children || []) visit(cc, depth + 1);
      };
      visit(cell, 0);
      if (complex) return true;
    }
  }
  return maxCols <= 1;
}

interface FlowState { runs: Run[]; blocks: any[] }

interface Ctx {
  baseUrl: string;
  engine: CssEngine;
  opts: ExtractOptions;
  isBlocked: (url: string) => boolean;
  scripts: { code: string; id?: string; type?: string }[];
  warnings: string[];
  blockedSubs: number;
  blockedHosts: Set<string>;
  stats: { blocks: number; runs: number; chars: number; images: number; links: number; scripts: number; externalScripts: number; nodes: number };
  maxBlocks: number; maxRuns: number; maxChars: number;
  formStack: { id: string; action: string | null; method: string }[];
  formCounter: number;
  labels: Map<string, string>;
  labelForCheck: Set<Element>;
  byId: Map<string, Element>;
  truncated: boolean;
}

const MAX_RUNS = 14000;
const MAX_CHARS = 140000;
const MAX_IMAGES = 28;

export function parseHtml(html: string) {
  return parseDocument(html, { decodeEntities: true, lowerCaseTags: true, lowerCaseAttributeNames: true } as any);
}

export function collectStylesheets(dom: AnyNode, pageUrl: string): string[] {
  const out: string[] = [];
  let base = pageUrl;
  walkElements(dom, (el) => {
    if (el.name === "base" && attr(el, "href")) {
      const b = resolveUrl(attr(el, "href"), pageUrl);
      if (b) base = b;
    }
  });
  walkElements(dom, (el) => {
    if (el.name === "link") {
      const rel = (attr(el, "rel") || "").toLowerCase();
      if (!rel.split(/\s+/).includes("stylesheet")) return;
      const href = attr(el, "href");
      const url = resolveUrl(href, base);
      if (url) out.push(url);
    }
  });
  return Array.from(new Set(out)).slice(0, 4);
}

export function extractPage(html: string, pageUrl: string, opts: ExtractOptions = {}) {
  const dom = parseDocument(html, { decodeEntities: true, lowerCaseTags: true, lowerCaseAttributeNames: true } as any) as unknown as AnyNode;
  return extractFromDom(dom, pageUrl, opts);
}

export function extractFromDom(dom: AnyNode, pageUrl: string, opts: ExtractOptions = {}) {
  let baseUrl = pageUrl;
  walkElements(dom, (el) => {
    if (el.name === "base" && attr(el, "href")) {
      const b = resolveUrl(attr(el, "href"), pageUrl);
      if (b) baseUrl = b;
    }
  });

  // Stylesheets in document order: <style> and linked <link rel=stylesheet>.
  const cssTexts: string[] = [];
  const linked = opts.linkedCss || new Map<string, string>();
  walkElements(dom, (el) => {
    if (el.name === "style") { cssTexts.push(rawText(el)); return; }
    if (el.name === "link") {
      const rel = (attr(el, "rel") || "").toLowerCase();
      if (!rel.split(/\s+/).includes("stylesheet")) return;
      const url = resolveUrl(attr(el, "href"), baseUrl);
      if (url && linked.has(url)) cssTexts.push(linked.get(url)!);
    }
  });
  const engine = new CssEngine(cssTexts);

  let titleEl: Element | null = null, bodyEl: Element | null = null, htmlEl: Element | null = null;
  const meta: Record<string, string> = {};
  let lang = "";
  const ctx: Ctx = {
    baseUrl, engine, opts,
    isBlocked: opts.isBlocked || (() => false),
    scripts: [], warnings: [], blockedSubs: 0, blockedHosts: new Set(),
    stats: { blocks: 0, runs: 0, chars: 0, images: 0, links: 0, scripts: 0, externalScripts: 0, nodes: 0 },
    maxBlocks: opts.maxBlocks ?? 1100, maxRuns: MAX_RUNS, maxChars: MAX_CHARS,
    formStack: [], formCounter: 0, labels: new Map(), labelForCheck: new Set(), byId: new Map(), truncated: false,
  };

  walkElements(dom, (el) => {
    const tag = el.name;
    if (tag === "title" && !titleEl) titleEl = el;
    if (tag === "body" && !bodyEl) bodyEl = el;
    if (tag === "html" && !htmlEl) htmlEl = el;
    if (tag === "html" && attr(el, "lang")) lang = attr(el, "lang") || "";
    if (tag === "meta") {
      const key = (attr(el, "name") || attr(el, "property") || "").toLowerCase();
      const content = attr(el, "content");
      if (key && content && !(key in meta)) meta[key] = content;
    }
    const id = attr(el, "id");
    if (id) ctx.byId.set(id, el);
  });
  // label[for] mapping
  walkElements(dom, (el) => {
    if (el.name !== "label") return;
    const forId = attr(el, "for");
    if (!forId) return;
    const text = collapseWs(rawText(el));
    if (!text) return;
    if (!ctx.labels.has(forId)) ctx.labels.set(forId, text.slice(0, 120));
    const target = ctx.byId.get(forId);
    if (target && target.name === "input") {
      const t = (attr(target, "type") || "text").toLowerCase();
      if (t === "checkbox" || t === "radio") ctx.labelForCheck.add(el);
    }
  });

  // Inline scripts for TinyJS (external scripts are intentionally not fetched).
  if (opts.includeScripts !== false) {
    let total = 0;
    walkElements(dom, (el) => {
      if (el.name !== "script") return;
      const type = (attr(el, "type") || "").trim().toLowerCase();
      if (type && type !== "text/javascript" && type !== "application/javascript" && type !== "module") return;
      if (attr(el, "src")) { ctx.stats.externalScripts++; return; }
      const code = rawText(el).trim();
      if (!code) return;
      if (ctx.scripts.length >= 8 || total + code.length > 70000) { ctx.stats.externalScripts++; return; }
      if (type === "module") return; // TinyJS has no module loader
      total += code.length;
      ctx.scripts.push({ code, id: attr(el, "id") });
    });
    ctx.stats.scripts = ctx.scripts.length;
  }

  const bodyCs: ComputedStyle = bodyEl ? engine.compute(bodyEl) : { ...ROOT_STYLE, pad: [0, 0, 0, 0] };
  const htmlCs: ComputedStyle = htmlEl ? engine.compute(htmlEl) : { ...ROOT_STYLE, pad: [0, 0, 0, 0] };
  const pageBg = bodyCs.bg || htmlCs.bg || "#ffffff";
  let pageFg = bodyCs.color;
  if (isDark(pageBg) && pageFg === ROOT_STYLE.color) pageFg = "#f1f5f9";
  const page = {
    bg: pageBg,
    fg: pageFg,
    font: bodyCs.font,
    fs: Math.max(11, Math.min(22, Math.round(bodyCs.fontSize * 10) / 10)),
    align: bodyCs.align,
    pad: bodyCs.pad,
    maxWidth: bodyCs.maxWidth,
    center: !!(bodyCs.marginLeftAuto && bodyCs.marginRightAuto && bodyCs.maxWidth !== null),
    nodes: [] as any[],
    classStyles: engine.exportClassStyles(),
  };

  const root = bodyEl || dom;
  const state: FlowState = { runs: [], blocks: [] };
  for (const child of (root as any).children || []) emitInline(child, ctx, { cs: bodyCs, code: false }, bodyCs, state);
  flushRuns(state, ctx);
  page.nodes = state.blocks;

  let title = titleEl ? collapseWs(rawText(titleEl)) : "";
  if (!title) title = (meta["og:title"] || meta["twitter:title"] || "").trim();
  if (!title) { const h1 = findFirstHeading(dom); if (h1) title = collapseWs(rawText(h1)); }
  if (!title) { try { title = new URL(pageUrl).hostname; } catch { title = "Sem título"; } }
  title = title.slice(0, 140);

  const description = (meta["description"] || meta["og:description"] || meta["twitter:description"] || "").trim().slice(0, 260);
  const themeColor = meta["theme-color"] ? (parseColor(meta["theme-color"]) || undefined) : undefined;
  const siteName = (meta["og:site_name"] || "").trim().slice(0, 80) || undefined;

  if (ctx.truncated) ctx.warnings.push("Pagina muito grande: conteudo parcial");
  if (ctx.stats.externalScripts > 0) ctx.warnings.push(ctx.stats.externalScripts + " script(s) externo(s) ignorado(s)");
  void readableOn;

  return {
    title, description, siteName, themeColor, lang: lang || undefined,
    page, scripts: ctx.scripts,
    meta: {
      blocks: ctx.stats.blocks,
      runs: ctx.stats.runs,
      chars: ctx.stats.chars,
      images: ctx.stats.images,
      links: ctx.stats.links,
      scripts: ctx.stats.scripts,
      externalScripts: ctx.stats.externalScripts,
      cssRules: engine.ruleCount,
      blockedSubresources: ctx.blockedSubs,
      blockedHosts: Array.from(ctx.blockedHosts).slice(0, 12),
      warnings: ctx.warnings,
      truncated: ctx.truncated,
    },
  };
}

function findFirstHeading(dom: AnyNode): Element | null {
  let found: Element | null = null;
  const visit = (n: AnyNode) => {
    if (found || !isTag(n)) return;
    if (n.name === "h1") { found = n; return; }
    for (const c of n.children || []) visit(c);
  };
  visit(dom);
  return found;
}

function baseRunStyle(cs: ComputedStyle, blockCs: ComputedStyle, href: string | undefined, code: boolean): Partial<Run> & { text: "" } {
  const out: any = { text: "" };
  if (cs.bold !== blockCs.bold) out.b = cs.bold;
  if (cs.italic !== blockCs.italic) out.i = cs.italic;
  if (cs.underline !== blockCs.underline) out.u = cs.underline;
  if (cs.strike !== blockCs.strike) out.s = cs.strike;
  if (cs.color !== blockCs.color) out.c = cs.color;
  if (Math.abs(cs.fontSize - blockCs.fontSize) > 0.4) out.fs = Math.round(Math.max(10, Math.min(46, cs.fontSize)) * 10) / 10;
  if (cs.font !== blockCs.font) out.font = cs.font;
  if (code) out.code = true;
  if (href) out.href = href;
  return out;
}

function sameRunStyle(a: Run, b: Partial<Run>): boolean {
  return a.b === b.b && a.i === b.i && a.u === b.u && a.s === b.s && a.c === b.c && a.fs === b.fs && a.font === b.font && !!a.code === !!b.code && a.href === b.href;
}

function appendRun(state: FlowState, text: string, style: Partial<Run>, ctx: Ctx): void {
  if (!text) return;
  if (state.runs.length >= ctx.maxRuns || ctx.stats.chars >= ctx.maxChars) {
    if (!ctx.truncated) ctx.truncated = true;
    return;
  }
  const room = ctx.maxChars - ctx.stats.chars;
  let t = text;
  if (t.length > room) { t = t.slice(0, room); ctx.truncated = true; }
  const prev = state.runs[state.runs.length - 1];
  if (prev && t !== "\n" && prev.text !== "\n" && sameRunStyle(prev, style)) {
    prev.text += t;
  } else {
    const run: Run = { ...(style as any), text: t };
    // Drop undefined keys for a smaller JSON payload.
    for (const k of Object.keys(run) as (keyof Run)[]) if (run[k] === undefined) delete (run as any)[k];
    state.runs.push(run);
    ctx.stats.runs++;
  }
  ctx.stats.chars += t.length;
}

function trimRuns(runs: Run[]): Run[] {
  while (runs.length) {
    const first = runs[0];
    if (first.text === "\n") break;
    first.text = first.text.replace(/^\s+/, "");
    if (!first.text) { runs.shift(); continue; }
    break;
  }
  while (runs.length) {
    const last = runs[runs.length - 1];
    if (last.text === "\n") break;
    last.text = last.text.replace(/\s+$/, "");
    if (!last.text) { runs.pop(); continue; }
    break;
  }
  let hasText = false;
  for (const r of runs) if (r.text.trim()) { hasText = true; break; }
  return hasText ? runs : [];
}

function flushRuns(state: FlowState, ctx: Ctx): void {
  if (!state.runs.length) return;
  const runs = trimRuns(state.runs);
  state.runs = [];
  if (!runs.length) return;
  ctx.stats.blocks++;
  state.blocks.push({ t: "para", runs });
}

function emitInline(node: AnyNode, ctx: Ctx, info: { cs: ComputedStyle; href?: string; code: boolean }, blockCs: ComputedStyle, state: FlowState): void {
  if (isText(node)) {
    const raw = node.data || "";
    if (!raw) return;
    const text = applyTransform(raw.replace(/[ \t\r\n\f]+/g, " "), info.cs.transform);
    if (!text) return;
    appendRun(state, text, baseRunStyle(info.cs, blockCs, info.href, info.code), ctx);
    return;
  }
  if (!isTag(node)) return;
  if (ctx.stats.nodes++ > 60000) { ctx.truncated = true; return; }
  const tag = node.name.toLowerCase();
  if (SKIP_TAGS.has(tag)) return;
  if (isHidden(node)) return;
  const cs = ctx.engine.compute(node);
  if (cs.displayNone) return;

  if (tag === "br") { state.runs.push({ text: "\n" }); return; }
  if (tag === "img") {
    flushRuns(state, ctx);
    const img = makeImage(node, ctx, info.href);
    if (img) state.blocks.push(img);
    return;
  }
  if (tag === "picture") {
    flushRuns(state, ctx);
    const imgEl = findFirst(node, "img");
    const img = imgEl ? makeImage(imgEl, ctx, info.href) : null;
    if (img) state.blocks.push(img);
    return;
  }
  if (tag === "svg") return; // decorative vector graphics are skipped
  if (CONTROL_TAGS.has(tag)) {
    flushRuns(state, ctx);
    for (const b of controlNodes(node, tag, ctx)) { ctx.stats.blocks++; state.blocks.push(b); }
    return;
  }
  if (tag === "video" || tag === "audio") {
    flushRuns(state, ctx);
    const m = tag === "video" ? makeVideo(node, ctx) : makeAudio(node, ctx);
    if (m) { ctx.stats.blocks++; state.blocks.push(m); }
    return;
  }
  if (tag === "iframe") {
    flushRuns(state, ctx);
    const e = makeEmbed(node, ctx);
    if (e) { ctx.stats.blocks++; state.blocks.push(e); }
    return;
  }
  if (tag === "canvas") {
    flushRuns(state, ctx);
    const label = collapseWs(attr(node, "aria-label") || attr(node, "title") || "");
    ctx.stats.blocks++;
    state.blocks.push({ t: "note", tone: "muted", text: "Conteudo em <canvas> nao e renderizado" + (label ? ": " + label : "") });
    return;
  }
  if (BLOCK_TAGS.has(tag) || tag === "form") {
    flushRuns(state, ctx);
    for (const b of convertElement(node, blockCs, ctx)) state.blocks.push(b);
    return;
  }
  if (tag === "label") {
    if (ctx.labelForCheck.has(node)) return; // rendered alongside its checkbox/radio
    const hasCheck = labelHasCheck(node);
    if (hasCheck) {
      // Only emit the control; its label text is attached to the control node.
      for (const c of node.children || []) emitInline(c, ctx, { cs, href: info.href, code: info.code }, blockCs, state);
      return;
    }
  }

  // Inline element: inherit style and flags, recurse into children.
  let href = info.href;
  if (tag === "a") {
    const rawHref = (attr(node, "href") || "").trim();
    if (rawHref.startsWith("#") || rawHref.startsWith("tb://")) href = rawHref;
    else if (rawHref && !/^javascript:/i.test(rawHref)) {
      const resolved = resolveUrl(rawHref, ctx.baseUrl);
      if (resolved) { href = resolved; ctx.stats.links++; } else href = undefined;
    } else href = undefined;
  }
  const code = info.code || tag === "code" || tag === "kbd" || tag === "samp" || tag === "tt";
  // font[color] attribute
  let childCs = cs;
  if (tag === "font" && attr(node, "color")) {
    const c = parseColor(attr(node, "color"));
    if (c) childCs = { ...cs, color: c };
  }
  // Tiny presentational hints that pages still use: align attr on blocks is ignored here.
  for (const c of node.children || []) emitInline(c, ctx, { cs: childCs, href, code }, blockCs, state);
}

function findFirst(el: AnyNode, tagName: string): Element | null {
  let found: Element | null = null;
  const visit = (n: AnyNode) => {
    if (found || !isTag(n)) return;
    if (n.name === tagName) { found = n; return; }
    for (const c of n.children || []) visit(c);
  };
  visit(el);
  return found;
}

function labelHasCheck(label: Element): boolean {
  let has = false;
  const visit = (n: AnyNode) => {
    if (has || !isTag(n)) return;
    if (n.name === "input") {
      const t = (attr(n, "type") || "text").toLowerCase();
      if (t === "checkbox" || t === "radio") has = true;
    }
    for (const c of n.children || []) visit(c);
  };
  visit(label);
  return has;
}

function nodeIds(el: Element): { id?: string; cls?: string } {
  const out: { id?: string; cls?: string } = {};
  const id = (attr(el, "id") || "").trim();
  if (id) out.id = id.slice(0, 80);
  const cls = (attr(el, "class") || "").trim().replace(/\s+/g, " ");
  if (cls) out.cls = cls.slice(0, 160);
  return out;
}

function makeImage(el: Element, ctx: Ctx, href?: string): any | null {
  if (ctx.stats.images >= MAX_IMAGES) { ctx.truncated = true; return null; }
  if (isHidden(el)) return null;
  let src = (attr(el, "src") || attr(el, "data-src") || attr(el, "data-original") || attr(el, "data-lazy-src") || attr(el, "data-url") || "").trim();
  if (!src) {
    const srcset = attr(el, "srcset") || attr(el, "data-srcset") || "";
    const first = srcset.split(",")[0]?.trim().split(/\s+/)[0];
    if (first) src = first;
  }
  if (!src || /^(data:|blob:|javascript:|about:)/i.test(src)) return null;
  if (src.startsWith("//")) src = "https:" + src;
  const resolved = resolveUrl(src, ctx.baseUrl);
  if (!resolved) return null;
  const w = intAttr(el, "width", 1, 4096);
  const h = intAttr(el, "height", 1, 4096);
  if (w === 1 && h === 1) return null; // tracking pixel
  const alt = (attr(el, "alt") || attr(el, "title") || "").trim().slice(0, 160);
  const ids = nodeIds(el);
  if (ctx.isBlocked(resolved)) {
    ctx.blockedSubs++;
    ctx.blockedHosts.add(hostOf(resolved));
    return { t: "image", blocked: true, alt, href, ...ids };
  }
  ctx.stats.images++;
  return { t: "image", src: resolved, alt, w, h, href, ...ids };
}

function makeVideo(el: Element, ctx: Ctx): any | null {
  let src = (attr(el, "src") || "").trim();
  if (!src) { const s = findFirst(el, "source"); if (s) src = (attr(s, "src") || "").trim(); }
  if (!src) return null;
  let out: string | null = null;
  if (/^rbxasset(id)?:\/\//i.test(src) || /^rbxasset:\/\//i.test(src)) out = src;
  else { if (src.startsWith("//")) src = "https:" + src; out = resolveUrl(src, ctx.baseUrl); }
  if (!out) return null;
  const posterRaw = (attr(el, "poster") || "").trim();
  const poster = posterRaw ? resolveUrl(posterRaw, ctx.baseUrl) || undefined : undefined;
  const title = (attr(el, "title") || attr(el, "aria-label") || "").trim().slice(0, 140) || undefined;
  return { t: "video", src: out, poster, title, w: intAttr(el, "width", 80, 1920), h: intAttr(el, "height", 60, 1080), loop: hasAttr(el, "loop"), muted: hasAttr(el, "muted") };
}

function makeAudio(el: Element, ctx: Ctx): any | null {
  let src = (attr(el, "src") || "").trim();
  if (!src) { const s = findFirst(el, "source"); if (s) src = (attr(s, "src") || "").trim(); }
  if (!src) return null;
  let out: string | null = null;
  if (/^rbxasset(id)?:\/\//i.test(src) || /^rbxasset:\/\//i.test(src)) out = src;
  else { if (src.startsWith("//")) src = "https:" + src; out = resolveUrl(src, ctx.baseUrl); }
  if (!out) return null;
  const title = (attr(el, "title") || attr(el, "aria-label") || "").trim().slice(0, 140) || undefined;
  return { t: "audio", src: out, title, loop: hasAttr(el, "loop") };
}

function youtubeId(url: string): string | null {
  try {
    const u = new URL(url);
    const host = u.hostname.replace(/^www\.|^m\./, "");
    if (host === "youtu.be") return u.pathname.slice(1).split("/")[0] || null;
    if (host.endsWith("youtube.com") || host.endsWith("youtube-nocookie.com")) {
      if (u.pathname === "/watch") return u.searchParams.get("v");
      const m = u.pathname.match(/^\/(embed|shorts|live|v)\/([\w-]+)/);
      if (m) return m[2];
    }
  } catch {}
  return null;
}

function makeEmbed(el: Element, ctx: Ctx): any | null {
  const raw = (attr(el, "src") || attr(el, "data-src") || "").trim();
  if (!raw) return null;
  const url = resolveUrl(raw.startsWith("//") ? "https:" + raw : raw, ctx.baseUrl);
  if (!url) return null;
  const title = (attr(el, "title") || attr(el, "aria-label") || "").trim().slice(0, 140) || undefined;
  if (ctx.isBlocked(url)) { ctx.blockedSubs++; ctx.blockedHosts.add(hostOf(url)); return { t: "note", tone: "blocked", text: "Conteudo incorporado bloqueado pela OISD", href: url }; }
  const yt = youtubeId(url);
  if (yt) return { t: "embed", provider: "youtube", id: yt, src: "https://www.youtube.com/embed/" + yt, href: "https://www.youtube.com/watch?v=" + yt, thumb: "https://i.ytimg.com/vi/" + yt + "/hqdefault.jpg", title: title || "Video do YouTube" };
  try {
    const u = new URL(url);
    const host = u.hostname.replace(/^www\./, "");
    if (host === "player.vimeo.com") {
      const m = u.pathname.match(/\/video\/(\d+)/);
      if (m) return { t: "embed", provider: "vimeo", id: m[1], src: url, href: "https://vimeo.com/" + m[1], title: title || "Video do Vimeo" };
    }
  } catch {}
  return { t: "embed", provider: "iframe", src: url, href: url, title: title || hostOf(url) || "Conteudo incorporado" };
}

function findParent(el: Element, tagName: string): Element | null {
  let p: any = el.parent;
  while (p) {
    if (isTag(p) && (p as Element).name === tagName) return p as Element;
    if (isTag(p) && (p as Element).name === "form") return null;
    p = p.parent;
  }
  return null;
}

function controlNodes(el: Element, tag: string, ctx: Ctx): any[] {
  const ids = nodeIds(el);
  const form = ctx.formStack.length ? ctx.formStack[ctx.formStack.length - 1] : null;
  const formId = form ? form.id : undefined;
  const name = attr(el, "name") || undefined;
  if (!ids.id && (attr(el, "id") || "").trim()) ids.id = (attr(el, "id") || "").trim().slice(0, 80);

  if (tag === "input") {
    const type = (attr(el, "type") || "text").trim().toLowerCase();
    const value = attr(el, "value") || "";
    if (type === "hidden") return [{ t: "hidden", tag: "input", name, value, formId }];
    if (type === "submit" || type === "image") return [{ t: "button", tag: "button", kind: "submit", label: value || "Enviar", name, value: value || "1", formId, ...ids }];
    if (type === "button") return [{ t: "button", tag: "button", kind: "button", label: value || "Botao", name, formId, ...ids }];
    if (type === "reset") return [{ t: "button", tag: "button", kind: "reset", label: value || "Limpar", formId, ...ids }];
    if (type === "checkbox" || type === "radio") {
      let label = ids.id ? ctx.labels.get(ids.id) : undefined;
      if (!label) {
        const parentLabel = findParent(el, "label");
        if (parentLabel) label = collapseWs(rawText(parentLabel)).slice(0, 120) || undefined;
      }
      if (!label) label = (attr(el, "aria-label") || attr(el, "title") || "").trim().slice(0, 120) || undefined;
      return [{ t: "check", tag: "input", inputType: type, name, value: value || "on", checked: hasAttr(el, "checked"), label, disabled: hasAttr(el, "disabled"), formId, ...ids }];
    }
    if (["file", "range", "color", "date", "time", "datetime-local", "month", "week", "image"].includes(type)) {
      return [{ t: "input", tag: "input", inputType: "text", name, value, placeholder: (attr(el, "placeholder") || attr(el, "aria-label") || "").slice(0, 120), disabled: hasAttr(el, "disabled"), formId, ...ids }];
    }
    const it = ["text", "password", "email", "search", "url", "tel", "number"].includes(type) ? type : "text";
    return [{ t: "input", tag: "input", inputType: it, name, value, placeholder: (attr(el, "placeholder") || attr(el, "aria-label") || "").slice(0, 140), disabled: hasAttr(el, "disabled"), formId, ...ids }];
  }
  if (tag === "textarea") {
    return [{ t: "textarea", tag: "textarea", name, value: rawText(el).replace(/^\n/, "").slice(0, 4000), placeholder: (attr(el, "placeholder") || "").slice(0, 140), rows: intAttr(el, "rows", 2, 10) || 3, disabled: hasAttr(el, "disabled"), formId, ...ids }];
  }
  if (tag === "select") {
    const opts: { value: string; label: string; selected?: boolean }[] = [];
    walkElements(el, (o) => {
      if (o.name !== "option") return;
      const label = collapseWs(rawText(o)).slice(0, 120);
      const value = attr(o, "value") !== undefined ? attr(o, "value")! : label;
      opts.push({ value, label: label || value || "?", selected: hasAttr(o, "selected") || undefined });
      if (opts.length >= 80) return;
    });
    const trimmed = opts.slice(0, 60);
    if (!trimmed.some((o) => o.selected) && trimmed.length) trimmed[0].selected = true;
    return [{ t: "select", tag: "select", name, options: trimmed, disabled: hasAttr(el, "disabled"), formId, ...ids }];
  }
  if (tag === "button") {
    const btype = (attr(el, "type") || (form ? "submit" : "button")).trim().toLowerCase();
    const label = collapseWs(rawText(el) || attr(el, "aria-label") || attr(el, "title") || attr(el, "value") || "").slice(0, 80);
    if (!label && !ids.id) return [];
    return [{ t: "button", tag: "button", kind: btype === "submit" ? "submit" : btype === "reset" ? "reset" : "button", label: label || "Botao", name, value: attr(el, "value") || undefined, disabled: hasAttr(el, "disabled"), formId, ...ids }];
  }
  return [];
}

function convertElement(el: Element, parentCs: ComputedStyle, ctx: Ctx): any[] {
  if (ctx.stats.blocks > ctx.maxBlocks) { ctx.truncated = true; return []; }
  const tag = el.name.toLowerCase();
  if (SKIP_TAGS.has(tag)) return [];
  if (isHidden(el)) return [];
  const role = (attr(el, "role") || "").toLowerCase();
  if (SKIP_ROLES.has(role) || SKIP_CHROME_TAGS.has(tag)) return [];

  const cs = ctx.engine.compute(el);
  if (cs.displayNone) return [];
  const ids = nodeIds(el);
  const style = styleToJson(cs, parentCs, { includePad: true });
  // Old-school presentational attributes still common on classic sites.
  const bgAttr = attr(el, "bgcolor");
  if (bgAttr && !style.bg) { const c = parseColor(bgAttr); if (c && c !== (parentCs.bg || "")) style.bg = c; }
  const alignAttr = (attr(el, "align") || "").toLowerCase();
  if (!style.align && (alignAttr === "center" || alignAttr === "right" || alignAttr === "left")) style.align = alignAttr;

  if (tag === "hr") return [{ t: "hr", ...ids }];

  if (tag === "pre") {
    let text = rawText(el).replace(/^\n/, "").replace(/\n{4,}/g, "\n\n\n").slice(0, 8000);
    const m = (attr(el, "class") || "").match(/lang(?:uage)?-([\w+#-]+)/i);
    ctx.stats.blocks++;
    return [{ t: "pre", text, lang: m ? m[1].slice(0, 16) : undefined, tag: "pre", ...ids, style: pickVisualStyle(style) }];
  }

  if (tag === "img") { const img = makeImage(el, ctx); if (!img) return []; ctx.stats.blocks++; return [img]; }
  if (tag === "picture") { const i = findFirst(el, "img"); const img = i ? makeImage(i, ctx) : null; if (!img) return []; ctx.stats.blocks++; return [img]; }
  if (tag === "svg") return [];
  if (tag === "canvas") {
    const label = collapseWs(attr(el, "aria-label") || attr(el, "title") || "");
    ctx.stats.blocks++;
    return [{ t: "note", tone: "muted", text: "Conteudo em <canvas> nao e renderizado" + (label ? ": " + label : "") }];
  }
  if (tag === "video") { const v = makeVideo(el, ctx); if (!v) return []; ctx.stats.blocks++; return [{ ...v, ...ids }]; }
  if (tag === "audio") { const a = makeAudio(el, ctx); if (!a) return []; ctx.stats.blocks++; return [{ ...a, ...ids }]; }
  if (tag === "iframe") { const e = makeEmbed(el, ctx); if (!e) return []; ctx.stats.blocks++; return [e]; }
  if (CONTROL_TAGS.has(tag)) { const list = controlNodes(el, tag, ctx); for (const n of list) { ctx.stats.blocks++; n.style = pickVisualStyle(style); } return list; }

  if (tag === "table" && !isLayoutTable(el)) {
    const t = convertTable(el, cs, parentCs, ctx, ids);
    if (t) { ctx.stats.blocks++; return [t]; }
  }
  if (tag === "ul" || tag === "ol" || tag === "menu") {
    const l = convertList(el, cs, parentCs, ctx, ids, tag);
    if (!l) return [];
    ctx.stats.blocks++;
    return [l];
  }

  if (tag === "form") {
    const formId = ids.id || "__form" + (++ctx.formCounter);
    let action: string | null = null;
    const rawAction = (attr(el, "action") || "").trim();
    if (rawAction.startsWith("tb://")) action = rawAction;
    else if (rawAction) action = resolveUrl(rawAction, ctx.baseUrl) || ctx.baseUrl;
    else action = ctx.baseUrl;
    const method = (attr(el, "method") || "get").trim().toLowerCase() === "post" ? "post" : "get";
    ctx.formStack.push({ id: formId, action, method });
    const blocks = flowChildren(el, cs, ctx);
    ctx.formStack.pop();
    ctx.stats.blocks++;
    return [decorate({ t: "container", tag: "form", blocks, formId, formAction: action, formMethod: method, ...ids, style: pickVisualStyle(style) }, ctx)];
  }

  const blocks = flowChildren(el, cs, ctx);

  if (HEADINGS.has(tag)) {
    const level = Number(tag[1]);
    const sty = pickVisualStyle(style);
    const first = blocks[0];
    if (first && first.t === "para" && !first.tag) {
      first.t = "heading"; first.level = level; first.tag = tag; first.runs = first.runs; Object.assign(first, ids); first.style = sty;
      ctx.stats.blocks++;
      return blocks;
    }
    if (!blocks.length) return [];
    ctx.stats.blocks++;
    return [decorate({ t: "container", tag, blocks, role: "heading", ...ids, style: sty }, ctx)];
  }

  if (tag === "blockquote") {
    if (!blocks.length) return [];
    const sty = pickVisualStyle(style);
    const first = blocks[0];
    if (blocks.length === 1 && first.t === "para") {
      first.quote = true; Object.assign(first, ids); first.style = mergeStyles(sty, first.style); first.tag = "blockquote";
      ctx.stats.blocks++;
      return [first];
    }
    ctx.stats.blocks++;
    return [decorate({ t: "container", tag: "blockquote", quote: true, blocks, ...ids, style: sty }, ctx)];
  }

  if (tag === "p") {
    if (!blocks.length) return [];
    const sty = pickVisualStyle(style);
    if (blocks.length === 1 && blocks[0].t === "para") {
      const p = blocks[0];
      p.tag = "p"; p.style = mergeStyles(sty, p.style); Object.assign(p, ids);
      ctx.stats.blocks++;
      return [p];
    }
    ctx.stats.blocks++;
    return [decorate({ t: "container", tag: "p", blocks, ...ids, style: sty }, ctx)];
  }

  // Generic block / container elements.
  if (tag === "li") {
    // stray li outside a list: render its flow as a container
  }
  if (!blocks.length) return [];
  const containerStyle = pickVisualStyle(style, true);
  const keepContainer = !!ids.id || !!ids.cls || !!containerStyle.bg || !!containerStyle.pad || tag === "li" || tag === "summary" || tag === "legend";
  if (!keepContainer && blocks.length === 1 && blocks[0].t === "para" && !blocks[0].tag) {
    // Transparent wrapper with a single anonymous paragraph: keep it flat.
    return blocks;
  }
  if (!keepContainer && (tag === "div" || tag === "span") && blocks.length === 1 && blocks[0].t === "para") {
    return blocks;
  }
  ctx.stats.blocks++;
  return [decorate({ t: "container", tag, blocks, ...ids, style: containerStyle }, ctx)];
}

function decorate(node: any, ctx: Ctx): any {
  if (node.blocks) node.blocks = node.blocks.filter(Boolean);
  return node;
}

function pickVisualStyle(style: Record<string, any>, forContainer = false): Record<string, any> {
  const out: Record<string, any> = {};
  for (const k of ["fg", "bg", "fs", "bold", "italic", "underline", "strike", "align", "font", "tt"]) {
    if (style[k] !== undefined) out[k] = style[k];
  }
  if (style.fs !== undefined) out.fs = Math.max(10, Math.min(46, style.fs));
  if (forContainer && style.pad) out.pad = style.pad;
  if (!forContainer && out.bold === undefined) { /* keep */ }
  return out;
}

function mergeStyles(parent: Record<string, any>, child: Record<string, any> | undefined): Record<string, any> {
  const out: Record<string, any> = { ...parent };
  if (!child) return out;
  for (const [k, v] of Object.entries(child)) if (v !== undefined) out[k] = v;
  return out;
}

function flowChildren(el: Element, cs: ComputedStyle, ctx: Ctx): any[] {
  const state: FlowState = { runs: [], blocks: [] };
  for (const c of el.children || []) emitInline(c, ctx, { cs, code: false }, cs, state);
  flushRuns(state, ctx);
  return state.blocks;
}

function convertList(el: Element, cs: ComputedStyle, parentCs: ComputedStyle, ctx: Ctx, ids: { id?: string; cls?: string }, tag: string): any | null {
  const ordered = tag === "ol";
  const start = ordered ? (intAttr(el, "start", -9999, 9999) ?? 1) : 1;
  const items: any[] = [];
  for (const c of el.children || []) {
    if (!isTag(c)) continue;
    if (c.name.toLowerCase() !== "li") {
      // Some pages put divs directly inside lists; ignore non-li wrappers.
      continue;
    }
    if (items.length >= 80) { ctx.truncated = true; break; }
    const liCs = ctx.engine.compute(c);
    if (liCs.displayNone || isHidden(c)) continue;
    const blocks = flowChildren(c, liCs, ctx);
    let runs: Run[] = [];
    const children: any[] = [];
    if (blocks.length && blocks[0].t === "para") {
      runs = blocks[0].runs;
      for (let i = 1; i < blocks.length; i++) children.push(blocks[i]);
    } else {
      for (const b of blocks) children.push(b);
    }
    if (!runs.length && !children.length) continue;
    const liIds = nodeIds(c);
    const item: any = { runs };
    if (children.length) item.children = children;
    const liStyle = pickVisualStyle(styleToJson(liCs, cs));
    if (Object.keys(liStyle).length) item.style = liStyle;
    if (liIds.id) item.id = liIds.id;
    if (liIds.cls) item.cls = liIds.cls;
    items.push(item);
  }
  if (!items.length) return null;
  const style = pickVisualStyle(styleToJson(cs, parentCs), true);
  return { t: "list", ordered, start, items, tag, ...ids, style };
}

function convertTable(el: Element, cs: ComputedStyle, parentCs: ComputedStyle, ctx: Ctx, ids: { id?: string; cls?: string }): any | null {
  const rowEls: Element[] = [];
  collectRows(el, rowEls);
  if (!rowEls.length) return null;
  const rows: any[] = [];
  for (const tr of rowEls) {
    if (rows.length >= 70) { ctx.truncated = true; break; }
    const trCs = ctx.engine.compute(tr);
    if (trCs.displayNone) continue;
    const cells: any[] = [];
    let allTh = true;
    for (const td of tr.children || []) {
      if (!isTag(td)) continue;
      const ctag = td.name.toLowerCase();
      if (ctag !== "td" && ctag !== "th") continue;
      if (cells.length >= 10) { ctx.truncated = true; break; }
      if (ctag !== "th") allTh = false;
      const cellCs = ctx.engine.compute(td);
      if (cellCs.displayNone) continue;
      const blocks = flowChildren(td, cellCs, ctx);
      const runs: Run[] = [];
      for (let i = 0; i < blocks.length; i++) {
        const b = blocks[i];
        if (i > 0) runs.push({ text: "\n" });
        if (b.t === "para") {
          for (const r of b.runs) runs.push(r);
        } else if (b.t === "image") {
          runs.push({ text: b.alt ? "[imagem: " + b.alt + "]" : "[imagem]" });
        } else if (b.t === "list") {
          for (const it of b.items) for (const r of it.runs) runs.push(r);
        }
      }
      const trimmed = trimRuns(runs);
      const align = (attr(td, "align") || cellCs.align || "left").toLowerCase();
      cells.push({ runs: trimmed, align: align === "center" ? "center" : align === "right" ? "right" : "left", colspan: intAttr(td, "colspan", 1, 8) || 1, header: ctag === "th" || undefined });
    }
    if (!cells.length) continue;
    const parentTag = isTag(tr.parent as AnyNode) ? (tr.parent as Element).name.toLowerCase() : "";
    rows.push({ header: allTh || parentTag === "thead" || undefined, cells });
  }
  if (!rows.length) return null;
  return { t: "table", rows, tag: "table", ...ids, style: pickVisualStyle(styleToJson(cs, parentCs), true) };
}
