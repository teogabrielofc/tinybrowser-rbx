// A deliberately small CSS engine for the Roblox renderer.
// It resolves the handful of properties the Luau layout understands:
// colors, backgrounds, font size/weight/style/family, decoration, alignment,
// text-transform, visibility and container padding. Selector matching uses
// css-select, so tag/class/id/descendant/child/attribute selectors work.
// Pseudo-classes (except :root) are ignored because Roblox has no hover/focus.

import { compile } from "css-select";
import type { Element } from "domhandler";

export type FontKind = "sans" | "serif" | "mono";

export interface ComputedStyle {
  color: string;
  bg: string | null;
  fontSize: number;
  bold: boolean;
  italic: boolean;
  underline: boolean;
  strike: boolean;
  align: "left" | "center" | "right";
  font: FontKind;
  transform: "" | "uppercase" | "lowercase" | "capitalize";
  displayNone: boolean;
  pad: [number, number, number, number];
  maxWidth: number | null;
  marginLeftAuto: boolean;
  marginRightAuto: boolean;
  displayKind: string;
  flexDir: "row" | "column";
  flexWrap: boolean;
  gridCols: number | null;
  gap: number;
  widthPct: number | null;
  widthPx: number | null;
}

export const ROOT_STYLE: ComputedStyle = {
  color: "#1a1a1a", bg: null, fontSize: 16, bold: false, italic: false,
  underline: false, strike: false, align: "left", font: "sans",
  transform: "", displayNone: false, pad: [0, 0, 0, 0],
  maxWidth: null, marginLeftAuto: false, marginRightAuto: false,
  displayKind: "", flexDir: "row", flexWrap: false, gridCols: null,
  gap: 0, widthPct: null, widthPx: null,
};

const NAMED: Record<string, string> = {
  black: "#000000", white: "#ffffff", red: "#ff0000", green: "#008000", blue: "#0000ff",
  yellow: "#ffff00", cyan: "#00ffff", aqua: "#00ffff", magenta: "#ff00ff", fuchsia: "#ff00ff",
  gray: "#808080", grey: "#808080", silver: "#c0c0c0", maroon: "#800000", olive: "#808000",
  lime: "#00ff00", teal: "#008080", navy: "#000080", purple: "#800080", orange: "#ffa500",
  pink: "#ffc0cb", brown: "#a52a2a", gold: "#ffd700", indigo: "#4b0082", violet: "#ee82ee",
  coral: "#ff7f50", salmon: "#fa8072", tomato: "#ff6347", crimson: "#dc143c", khaki: "#f0e68c",
  beige: "#f5f5dc", ivory: "#fffff0", lavender: "#e6e6fa", turquoise: "#40e0d0",
  darkgray: "#a9a9a9", darkgrey: "#a9a9a9", lightgray: "#d3d3d3", lightgrey: "#d3d3d3",
  dimgray: "#696969", slategray: "#708090", slategrey: "#708090", whitesmoke: "#f5f5f5",
  gainsboro: "#dcdcdc", snow: "#fffafa", linen: "#faf0e6", skyblue: "#87ceeb",
  steelblue: "#4682b4", royalblue: "#4169e1", dodgerblue: "#1e90ff", deepskyblue: "#00bfff",
  forestgreen: "#228b22", seagreen: "#2e8b57", limegreen: "#32cd32", darkgreen: "#006400",
  darkred: "#8b0000", darkblue: "#00008b", darkorange: "#ff8c00", orangered: "#ff4500",
  hotpink: "#ff69b4", deeppink: "#ff1493", chocolate: "#d2691e", peru: "#cd853f",
  tan: "#d2b48c", wheat: "#f5deb3", plum: "#dda0dd", orchid: "#da70d6", thistle: "#d8bfd8",
  midnightblue: "#191970", rebeccapurple: "#663399", transparent: "transparent",
};

export function parseColor(input: string | null | undefined): string | null {
  if (!input) return null;
  const v = String(input).trim().toLowerCase();
  if (!v) return null;
  if (v === "transparent" || v === "none" || v === "inherit" || v === "initial" || v === "unset") return null;
  if (NAMED[v]) return NAMED[v];
  if (v.startsWith("#")) {
    let h = v.slice(1);
    if (h.length === 3 || h.length === 4) h = h.split("").map((c) => c + c).join("");
    if (h.length === 8) h = h.slice(0, 6);
    if (h.length === 6 && /^[0-9a-f]{6}$/.test(h)) return "#" + h;
    return null;
  }
  const m = v.match(/^rgba?\(([^)]+)\)$/);
  if (m) {
    const parts = m[1].split(/[\s,\/]+/).filter(Boolean);
    if (parts.length >= 3) {
      const ch = parts.slice(0, 3).map((p) => p.endsWith("%") ? Math.round(parseFloat(p) * 2.55) : Math.round(parseFloat(p)));
      const alpha = parts.length >= 4 ? parseFloat(parts[3]) : 1;
      if (ch.some((n) => Number.isNaN(n))) return null;
      if (alpha <= 0.08) return null;
      return "#" + ch.map((n) => Math.max(0, Math.min(255, n)).toString(16).padStart(2, "0")).join("");
    }
  }
  const hsl = v.match(/^hsla?\(([^)]+)\)$/);
  if (hsl) {
    const parts = hsl[1].split(/[\s,\/]+/).filter(Boolean);
    if (parts.length >= 3) {
      const h = ((parseFloat(parts[0]) % 360) + 360) % 360 / 360;
      const s = parseFloat(parts[1]) / 100, l = parseFloat(parts[2]) / 100;
      const a = parts.length >= 4 ? parseFloat(parts[3]) : 1;
      if (a <= 0.08 || Number.isNaN(h) || Number.isNaN(s) || Number.isNaN(l)) return null;
      const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
      const p = 2 * l - q;
      const hue = (t: number) => { t = t < 0 ? t + 1 : t > 1 ? t - 1 : t; return t < 1 / 6 ? p + (q - p) * 6 * t : t < 1 / 2 ? q : t < 2 / 3 ? p + (q - p) * (2 / 3 - t) * 6 : p; };
      return "#" + [hue(h + 1 / 3), hue(h), hue(h - 1 / 3)].map((x) => Math.round(x * 255).toString(16).padStart(2, "0")).join("");
    }
  }
  return null;
}

export function hexToRgb(hex: string): [number, number, number] {
  const h = hex.replace("#", "");
  return [parseInt(h.slice(0, 2), 16) || 0, parseInt(h.slice(2, 4), 16) || 0, parseInt(h.slice(4, 6), 16) || 0];
}

export function luminance(hex: string): number {
  const [r, g, b] = hexToRgb(hex).map((c) => { const x = c / 255; return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4); });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function isDark(hex: string | null | undefined): boolean {
  if (!hex) return false;
  try { return luminance(hex) < 0.38; } catch { return false; }
}

/** Pick a readable text color for a given background. */
export function readableOn(bg: string | null | undefined, fallback = "#1a1a1a"): string {
  if (!bg) return fallback;
  return isDark(bg) ? "#f1f5f9" : "#111827";
}

interface Decl { prop: string; value: string; important: boolean }
interface CompiledRule { fn: (el: Element) => boolean; decls: Decl[]; spec: number; order: number; rawSelector: string }

const KEEP = new Set([
  "color", "background-color", "background", "font-size", "font-weight", "font-style",
  "text-decoration", "text-decoration-line", "text-align", "display", "visibility",
  "font-family", "text-transform", "padding", "padding-top", "padding-right",
  "padding-bottom", "padding-left", "opacity",
  "font", "max-width", "margin", "margin-top", "margin-right", "margin-bottom", "margin-left",
  "flex-direction", "flex-wrap", "grid-template-columns", "gap", "column-gap", "row-gap",
  "width", "max-height", "flex", "flex-basis", "justify-content", "align-items",
]);
const SHORTHAND_PAD = ["padding-top", "padding-right", "padding-bottom", "padding-left"];
const SHORTHAND_MARGIN = ["margin-top", "margin-right", "margin-bottom", "margin-left"];

function stripComments(css: string): string {
  return css.replace(/\/\*[\s\S]*?\*\//g, "");
}

function splitTopLevel(text: string, sep: string): string[] {
  const out: string[] = [];
  let depth = 0, quote = "", cur = "";
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quote) { cur += ch; if (ch === quote && text[i - 1] !== "\\") quote = ""; continue; }
    if (ch === '"' || ch === "'") { quote = ch; cur += ch; continue; }
    if (ch === "(") depth++;
    else if (ch === ")") depth = Math.max(0, depth - 1);
    if (ch === sep && depth === 0) { out.push(cur); cur = ""; } else cur += ch;
  }
  out.push(cur);
  return out;
}

function parseGridCols(value: string): number | null {
  const v = value.trim().toLowerCase();
  if (!v || v === "none" || v.includes("subgrid")) return null;
  const rep = v.match(/repeat\(\s*(\d+)\s*,/);
  if (rep) {
    const n = parseInt(rep[1], 10);
    return Number.isFinite(n) ? Math.max(1, Math.min(8, n)) : null;
  }
  if (v.includes("auto-fit") || v.includes("auto-fill")) {
    // Estimate from the minmax minimum width against a desktop-ish viewport.
    const mm = v.match(/minmax\(\s*([\d.]+)(px|rem|em)/);
    if (mm) {
      const min = parseFloat(mm[1]) * (mm[2] === "px" ? 1 : 16);
      return Math.max(1, Math.min(6, Math.floor(1024 / Math.max(120, min))));
    }
    return null;
  }
  const parts = splitTopLevel(v.replace(/\([^)]*\)/g, "1fr"), " ").filter((x) => x.trim());
  const n = parts.length;
  return n > 0 ? Math.max(1, Math.min(8, n)) : null;
}

function parseGridSpan(value: string, base: number): number | null {
  const v = value.trim().toLowerCase();
  if (v.endsWith("%")) {
    const n = parseFloat(v);
    return Number.isFinite(n) && n > 0 && n <= 100 ? n : null;
  }
  const calc = v.match(/^calc\(\s*100%\s*\/\s*([\d.]+)\s*\)$/);
  if (calc) {
    const d = parseFloat(calc[1]);
    return Number.isFinite(d) && d > 0 ? 100 / d : null;
  }
  return null;
}

function mediaMatchesDesktop(prelude: string, width = 1024): boolean {
  const raw = prelude.replace(/^@media\b/i, "").trim().toLowerCase();
  if (!raw) return true;
  return raw.split(",").some((partRaw) => {
    const part = partRaw.trim();
    if (!part) return true;
    if (/\bprint\b/.test(part)) return false;
    // Interaction/preference features are skipped: the Roblox viewport behaves like a desktop screen.
    if (/(prefers-|hover\s*:|pointer\s*:|any-pointer|forced-colors|inverted-colors|color-gamut|monochrome|dynamic-range)/.test(part)) return false;
    if (/\bnot\b/.test(part)) return false;
    let ok = true;
    const minRe = /min-width\s*:\s*([\d.]+)(px|em|rem)?/g;
    let m: RegExpExecArray | null;
    while ((m = minRe.exec(part))) {
      const px = parseFloat(m[1]) * (m[2] === "em" || m[2] === "rem" ? 16 : 1);
      if (width < px) ok = false;
    }
    const maxRe = /max-width\s*:\s*([\d.]+)(px|em|rem)?/g;
    while ((m = maxRe.exec(part))) {
      const px = parseFloat(m[1]) * (m[2] === "em" || m[2] === "rem" ? 16 : 1);
      if (width > px) ok = false;
    }
    if (part.includes("portrait") && !part.includes("landscape")) ok = false;
    return ok;
  });
}

function parseDecls(block: string): Decl[] {
  const decls: Decl[] = [];
  for (const part of splitTopLevel(block, ";")) {
    const idx = part.indexOf(":");
    if (idx < 0) continue;
    let prop = part.slice(0, idx).trim().toLowerCase();
    let value = part.slice(idx + 1).trim();
    if (!prop || !value) continue;
    let important = false;
    if (/!important\s*$/i.test(value)) { important = true; value = value.replace(/!important\s*$/i, "").trim(); }
    if (prop.startsWith("--")) { decls.push({ prop, value, important }); continue; }
    if (prop === "padding") {
      for (const p of expandBox(value, SHORTHAND_PAD)) decls.push({ prop: p.prop, value: p.value, important });
      continue;
    }
    if (prop === "margin") {
      for (const p of expandBox(value, SHORTHAND_MARGIN)) decls.push({ prop: p.prop, value: p.value, important });
      continue;
    }
    if (!KEEP.has(prop)) continue;
    decls.push({ prop, value, important });
  }
  return decls;
}

function expandBox(value: string, props: string[]): { prop: string; value: string }[] {
  const parts = value.trim().split(/\s+/).slice(0, 4);
  if (!parts.length) return [];
  const [t, r, b, l] = parts.length === 1 ? [parts[0], parts[0], parts[0], parts[0]]
    : parts.length === 2 ? [parts[0], parts[1], parts[0], parts[1]]
    : parts.length === 3 ? [parts[0], parts[1], parts[2], parts[1]]
    : parts;
  return props.map((prop, i) => ({ prop, value: [t, r, b, l][i] }));
}

function parseFontShorthand(value: string, baseSize: number): { fontSize?: number; bold?: boolean; italic?: boolean; font?: FontKind } | null {
  // font: [style] [weight] size[/line-height] family
  const m = value.trim().match(/^(?:(italic|oblique)\s+)?(?:(bold|bolder|normal|[1-9]00)\s+)?([\d.]+(?:px|pt|em|rem|%))(?:\s*\/\s*[\d.]+(?:px|pt|em|rem|%)?)?\s+(.+)$/i);
  if (!m) return null;
  const out: { fontSize?: number; bold?: boolean; italic?: boolean; font?: FontKind } = {};
  if (m[1]) out.italic = true;
  if (m[2]) { const w = m[2].toLowerCase(); out.bold = w === "bold" || w === "bolder" || (parseInt(w, 10) >= 600); }
  const size = parseLength(m[3], baseSize);
  if (size !== null) out.fontSize = Math.max(9, Math.min(56, size));
  out.font = detectFont(m[4]);
  return out;
}

function declSubsetForClass(decls: Decl[]): Record<string, string> {
  const subset: Record<string, string> = {};
  for (const d of decls) {
    if (d.prop === "padding") continue;
    if (SHORTHAND_PAD.includes(d.prop)) continue;
    subset[d.prop] = d.value;
  }
  return subset;
}

const CLASS_ONLY_RE = /^(?:[a-z][a-z0-9-]*)?\.([a-zA-Z_][\w-]*)$/;

// User-agent defaults, applied before author styles so real CSS overrides them.
export const UA_CSS = `
h1{font-size:32px;font-weight:bold}
h2{font-size:26px;font-weight:bold}
h3{font-size:22px;font-weight:bold}
h4{font-size:19px;font-weight:bold}
h5{font-size:16px;font-weight:bold}
h6{font-size:14px;font-weight:bold}
b,strong{font-weight:bold}
i,em,cite,var,dfn{font-style:italic}
u,ins{text-decoration:underline}
s,strike,del{text-decoration:line-through}
code,kbd,samp,tt,pre{font-family:monospace}
code,kbd,samp,tt{font-size:0.9em}
small{font-size:0.85em}
big{font-size:1.2em}
sub,sup{font-size:0.8em}
th{font-weight:bold}
mark{background-color:#fff3a3;color:#111111}
`;

export class CssEngine {
  private rules: CompiledRule[] = [];
  private cache = new Map<Element, ComputedStyle>();
  private vars: Record<string, string> = {};
  classDecls: Record<string, Record<string, string>> = {};
  ruleCount = 0;

  constructor(cssTexts: string[]) {
    let order = 0;
    const MAX_RULES = 6000;
    const parseSheet = (sheet: string) => {
      const css = stripComments(sheet);
      let i = 0;
      while (i < css.length && order < MAX_RULES) {
        while (i < css.length && /\s/.test(css[i])) i++;
        if (i >= css.length) break;
        // Read prelude up to '{' or ';'
        let start = i;
        let quote = "";
        while (i < css.length) {
          const ch = css[i];
          if (quote) { if (ch === quote && css[i - 1] !== "\\") quote = ""; i++; continue; }
          if (ch === '"' || ch === "'") { quote = ch; i++; continue; }
          if (ch === "{" || ch === ";") break;
          i++;
        }
        if (i >= css.length) break;
        const prelude = css.slice(start, i).trim();
        if (css[i] === ";") { i++; continue; }
        // Find matching close brace
        let depth = 0; let j = i; let q2 = "";
        for (; j < css.length; j++) {
          const ch = css[j];
          if (q2) { if (ch === q2 && css[j - 1] !== "\\") q2 = ""; continue; }
          if (ch === '"' || ch === "'") { q2 = ch; continue; }
          if (ch === "{") depth++;
          else if (ch === "}") { depth--; if (depth === 0) break; }
        }
        const inner = css.slice(i + 1, j);
        i = j + 1;
        if (!prelude) continue;
        if (prelude.startsWith("@")) {
          const low = prelude.toLowerCase();
          if (low.startsWith("@media")) {
            if (mediaMatchesDesktop(prelude) && inner.includes("{")) parseSheet(inner);
          } else if (low.startsWith("@layer") || low.startsWith("@supports")) {
            if (inner.includes("{")) parseSheet(inner);
          }
          continue;
        }
        const decls = parseDecls(inner);
        for (const d of decls) {
          if (d.prop.startsWith("--")) this.vars[d.prop] = d.value;
        }
        const usable = decls.filter((d) => !d.prop.startsWith("--"));
        if (!usable.length) continue;
        for (const sel of splitTopLevel(prelude, ",")) {
          const s = sel.trim();
          if (s) this.addRule(s, usable, order++);
          if (order >= MAX_RULES) break;
        }
      }
    };
    for (const text of [UA_CSS, ...cssTexts]) {
      if (text) parseSheet(text);
    }
    this.rules.sort((a, b) => (a.spec - b.spec) || (a.order - b.order));
    this.ruleCount = this.rules.length;
  }

  rawRules(): { selector: string; decls: Decl[] }[] {
    return this.rules.map((r) => ({ selector: r.rawSelector, decls: r.decls }));
  }

  private addRule(selector: string, decls: Decl[], order: number) {
    const classMatch = selector.match(CLASS_ONLY_RE);
    if (classMatch) {
      const cls = classMatch[1];
      const prev = this.classDecls[cls] || {};
      this.classDecls[cls] = { ...prev, ...declSubsetForClass(decls) };
    }
    // Strip pseudo-classes/elements; :root and html are mapped to html.
    let s = selector;
    if (s === ":root") s = "html";
    if (s.includes(":")) {
      if (s === "html" || s === "body") { /* keep */ } else return;
    }
    let fn: ((el: Element) => boolean) | null = null;
    try { fn = compile(s) as unknown as (el: Element) => boolean; } catch { try { fn = compile(s, { xmlMode: false }) as unknown as (el: Element) => boolean; } catch { fn = null; } }
    if (!fn) return;
    const spec = (s.match(/#[\w-]+/g)?.length || 0) * 100 + (s.match(/\.[\w-]+/g)?.length || 0) * 10 + (s.match(/\[[^\]]+\]/g)?.length || 0) * 10 + (s.replace(/[#.\[][^\s>+~]*/g, "").match(/[a-zA-Z][\w-]*/g)?.length || 1);
    this.rules.push({ fn, decls, spec, order, rawSelector: selector });
  }

  resetCache(): void { this.cache.clear(); }

  resolveVars(value: string, depth = 0): string {
    if (!value.includes("var(") || depth > 4) return value;
    return value.replace(/var\(\s*(--[\w-]+)\s*(?:,\s*([^)]+))?\)/g, (_m, name, fallback) => {
      const v = this.vars[name] ?? fallback ?? "";
      return this.resolveVars(String(v), depth + 1);
    });
  }

  compute(el: Element): ComputedStyle {
    const cached = this.cache.get(el);
    if (cached) return cached;
    let parent = el.parent;
    while (parent && (parent as any).type !== "tag") parent = (parent as any).parent;
    const base: ComputedStyle = parent ? this.compute(parent as Element) : { ...ROOT_STYLE, pad: [0, 0, 0, 0] };
    const style: ComputedStyle = {
      ...base, bg: null, pad: [0, 0, 0, 0] as [number, number, number, number],
      maxWidth: null, marginLeftAuto: false, marginRightAuto: false,
      displayKind: "", flexDir: "row", flexWrap: false, gridCols: null, gap: 0, widthPct: null, widthPx: null,
    };
    const applyDecls = (decls: Decl[]) => {
      for (const d0 of decls) {
        if (d0.prop.startsWith("--")) continue;
        let value = this.resolveVars(d0.value);
        // Collapse simple multi-value font-family etc.
        const prop = d0.prop;
        if (prop === "color") {
          const c = parseColor(value);
          if (c) style.color = c;
        } else if (prop === "background-color") {
          style.bg = parseColor(value);
        } else if (prop === "background") {
          const tokens = value.match(/#[0-9a-fA-F]{3,8}|rgba?\([^)]*\)|hsla?\([^)]*\)|[a-zA-Z]+/g) || [];
          const found = tokens.map(parseColor).find((x) => x);
          style.bg = found ?? null;
        } else if (prop === "font-size") {
          const n = parseLength(value, base.fontSize);
          if (n !== null) style.fontSize = Math.max(9, Math.min(56, n));
        } else if (prop === "font-weight") {
          const lv = value.trim().toLowerCase();
          if (lv === "bold" || lv === "bolder") style.bold = true;
          else if (lv === "normal" || lv === "lighter") style.bold = false;
          else { const n = parseInt(lv, 10); if (!Number.isNaN(n)) style.bold = n >= 600; }
        } else if (prop === "font-style") {
          const lv = value.trim().toLowerCase();
          style.italic = lv === "italic" || lv === "oblique";
        } else if (prop === "text-decoration" || prop === "text-decoration-line") {
          const lv = value.toLowerCase();
          if (lv.includes("underline")) style.underline = true;
          if (lv.includes("line-through")) style.strike = true;
          if (lv === "none") { style.underline = false; style.strike = false; }
        } else if (prop === "text-align") {
          const lv = value.trim().toLowerCase();
          if (lv === "center") style.align = "center";
          else if (lv === "right" || lv === "end") style.align = "right";
          else if (lv === "left" || lv === "start" || lv === "justify") style.align = "left";
        } else if (prop === "display") {
          const lv = value.trim().toLowerCase();
          if (lv === "none") style.displayNone = true;
          else {
            if (style.displayNone) style.displayNone = false;
            if (lv === "flex" || lv === "inline-flex") style.displayKind = "flex";
            else if (lv === "grid" || lv === "inline-grid") style.displayKind = "grid";
            else style.displayKind = lv.split(/\s+/)[0] || "";
          }
        } else if (prop === "flex-direction") {
          const lv = value.trim().toLowerCase();
          style.flexDir = lv.startsWith("column") ? "column" : "row";
        } else if (prop === "flex-wrap") {
          style.flexWrap = value.trim().toLowerCase().includes("wrap");
        } else if (prop === "grid-template-columns") {
          style.gridCols = parseGridCols(value);
        } else if (prop === "gap" || prop === "column-gap" || prop === "row-gap") {
          const n = parseLength(value.trim().split(/\s+/)[0], base.fontSize);
          if (n !== null) style.gap = Math.max(0, Math.min(80, Math.round(n)));
        } else if (prop === "width" || prop === "flex-basis" || prop === "flex") {
          const pct = parseGridSpan(value, base.fontSize);
          if (pct !== null) style.widthPct = Math.round(pct * 10) / 10;
          else if (prop === "flex") {
            const m = value.match(/([\d.]+)%/);
            if (m) style.widthPct = Math.round(parseFloat(m[1]) * 10) / 10;
          } else {
            if (!value.includes("%") && !value.includes("auto") && !value.includes("calc")) {
              const n = parseLength(value, base.fontSize);
              if (n !== null && n > 0) style.widthPx = Math.round(n);
            }
          }
        } else if (prop === "visibility") {
          const lv = value.trim().toLowerCase();
          if (lv === "hidden" || lv === "collapse") style.displayNone = true;
          else if (lv === "visible") style.displayNone = false;
        } else if (prop === "opacity") {
          const n = parseFloat(value);
          if (!Number.isNaN(n) && n <= 0.05) style.displayNone = true;
        } else if (prop === "font-family") {
          style.font = detectFont(value);
        } else if (prop === "text-transform") {
          const lv = value.trim().toLowerCase();
          if (lv === "uppercase" || lv === "lowercase" || lv === "capitalize") style.transform = lv;
        } else if (prop === "font") {
          const f = parseFontShorthand(value, base.fontSize);
          if (f) {
            if (f.fontSize !== undefined) style.fontSize = f.fontSize;
            if (f.bold !== undefined) style.bold = f.bold;
            if (f.italic !== undefined) style.italic = f.italic;
            if (f.font) style.font = f.font;
          }
        } else if (prop === "max-width") {
          const lv = value.trim().toLowerCase();
          if (lv === "none" || lv.includes("%") || lv === "fit-content" || lv === "max-content") { style.maxWidth = null; }
          else { const n = parseLength(value, base.fontSize); if (n !== null && n > 0) style.maxWidth = Math.max(120, Math.min(1800, Math.round(n))); }
        } else if (prop === "margin-left") {
          if (value.trim().toLowerCase() === "auto") style.marginLeftAuto = true;
        } else if (prop === "margin-right") {
          if (value.trim().toLowerCase() === "auto") style.marginRightAuto = true;
        } else if (prop === "padding-top") setPad(style, 0, parseLength(value, base.fontSize));
        else if (prop === "padding-right") setPad(style, 1, parseLength(value, base.fontSize));
        else if (prop === "padding-bottom") setPad(style, 2, parseLength(value, base.fontSize));
        else if (prop === "padding-left") setPad(style, 3, parseLength(value, base.fontSize));
      }
    };
    for (const rule of this.rules) {
      let matched = false;
      try { matched = rule.fn(el); } catch { matched = false; }
      if (matched) applyDecls(rule.decls);
    }
    // Inline style wins over everything.
    const inline = (el.attribs?.style || "").trim();
    if (inline) applyDecls(parseDecls(inline));
    this.cache.set(el, style);
    return style;
  }

  /** Compact JSON representation of simple .class rules for client-side classList toggles. */
  exportClassStyles(): Record<string, Record<string, any>> {
    const out: Record<string, Record<string, any>> = {};
    for (const [cls, decls] of Object.entries(this.classDecls)) {
      const s: Record<string, any> = {};
      const tmp = declsToClassStyle(decls);
      if (tmp.fg) s.fg = tmp.fg;
      if (tmp.bg) s.bg = tmp.bg;
      if (tmp.bold) s.bold = true;
      if (tmp.italic) s.italic = true;
      if (tmp.underline) s.underline = true;
      if (tmp.strike) s.strike = true;
      if (tmp.align) s.align = tmp.align;
      if (tmp.displayNone) s.hide = true;
      if (tmp.fs) s.fs = tmp.fs;
      if (tmp.tt) s.tt = tmp.tt;
      if (tmp.font) s.font = tmp.font;
      if (Object.keys(s).length) out[cls] = s;
      if (Object.keys(out).length >= 120) break;
    }
    return out;
  }
}

function declsToClassStyle(decls: Record<string, string>): { fg?: string; bg?: string; bold?: boolean; italic?: boolean; underline?: boolean; strike?: boolean; align?: "left" | "center" | "right"; displayNone?: boolean; fs?: number; tt?: string; font?: FontKind } {
  const out: ReturnType<typeof declsToClassStyle> = {};
  for (const [prop, raw] of Object.entries(decls)) {
    const value = raw;
    if (prop === "color") { const c = parseColor(value); if (c) out.fg = c; }
    else if (prop === "background-color") { const c = parseColor(value); if (c) out.bg = c; }
    else if (prop === "background") { const tokens = value.match(/#[0-9a-fA-F]{3,8}|rgba?\([^)]*\)|hsla?\([^)]*\)|[a-zA-Z]+/g) || []; const c = tokens.map(parseColor).find((x) => x); if (c) out.bg = c; }
    else if (prop === "font-weight") { const lv = value.trim().toLowerCase(); out.bold = lv === "bold" || lv === "bolder" || parseInt(lv, 10) >= 600; }
    else if (prop === "font-style") out.italic = value.trim().toLowerCase() === "italic";
    else if (prop === "text-decoration" || prop === "text-decoration-line") { if (value.includes("underline")) out.underline = true; if (value.includes("line-through")) out.strike = true; }
    else if (prop === "text-align") out.align = value === "center" ? "center" : (value === "right" || value === "end") ? "right" : "left";
    else if (prop === "display") out.displayNone = value.trim().toLowerCase() === "none";
    else if (prop === "font-size") { const n = parseLength(value, 16); if (n) out.fs = n; }
    else if (prop === "text-transform") out.tt = value.trim().toLowerCase();
    else if (prop === "font-family") out.font = detectFont(value);
  }
  return out;
}

function setPad(style: ComputedStyle, i: number, v: number | null) {
  if (v === null) return;
  // Top/bottom can be larger (e.g. body { padding-top: 25vh } as on example.com); sides stay tighter.
  const maxPad = (i === 0 || i === 2) ? 220 : 120;
  style.pad[i] = Math.max(0, Math.min(maxPad, Math.round(v)));
}

export function parseLength(value: string, base: number): number | null {
  const v = value.trim().toLowerCase();
  if (!v) return null;
  if (v === "0") return 0;
  const kw: Record<string, number> = { "xx-small": 9, "x-small": 10, small: 13, medium: 16, large: 18, "x-large": 24, "xx-large": 32, smaller: 0.83, larger: 1.2 };
  if (kw[v] !== undefined) return v === "smaller" || v === "larger" ? base * kw[v] : kw[v];
  const m = v.match(/^(-?[\d.]+)\s*(px|pt|em|rem|%|vw|vh|ex|ch)?$/);
  if (!m) return null;
  const n = parseFloat(m[1]);
  if (Number.isNaN(n)) return null;
  const unit = m[2] || "px";
  switch (unit) {
    case "px": return n;
    case "pt": return n * 1.3333;
    case "em": return n * base;
    case "rem": return n * 16;
    case "%": return (n / 100) * base;
    case "vw": return (n / 100) * 900;
    case "vh": return (n / 100) * 700;
    default: return n * base * 0.5;
  }
}

export function detectFont(value: string): FontKind {
  const v = value.toLowerCase();
  if (/mono|courier|consolas|menlo|monaco|source code|fira code|jetbrains/.test(v)) return "mono";
  if (/serif|georgia|times|garamond|merriweather|palatino|cambria|book|baskerville/.test(v) && !/sans-serif/.test(v)) return "serif";
  return "sans";
}

export function styleToJson(cs: ComputedStyle, parentCs?: ComputedStyle, opts: { includePad?: boolean } = {}): Record<string, any> {
  const out: Record<string, any> = {};
  if (cs.color !== (parentCs?.color ?? ROOT_STYLE.color)) out.fg = cs.color;
  if (cs.bg && cs.bg !== (parentCs?.bg ?? null)) out.bg = cs.bg;
  if (cs.fontSize !== (parentCs?.fontSize ?? ROOT_STYLE.fontSize)) out.fs = Math.round(cs.fontSize * 10) / 10;
  if (cs.bold !== (parentCs?.bold ?? false)) out.bold = cs.bold || undefined;
  if (cs.italic !== (parentCs?.italic ?? false)) out.italic = cs.italic || undefined;
  if (cs.underline !== (parentCs?.underline ?? false)) out.underline = cs.underline || undefined;
  if (cs.strike !== (parentCs?.strike ?? false)) out.strike = cs.strike || undefined;
  if (cs.align !== (parentCs?.align ?? "left")) out.align = cs.align;
  if (cs.font !== (parentCs?.font ?? "sans")) out.font = cs.font;
  if (cs.transform !== (parentCs?.transform ?? "")) out.tt = cs.transform;
  if (opts.includePad && cs.pad.some((p) => p > 0)) out.pad = cs.pad;
  // Remove undefined/false noise
  return out;
}
