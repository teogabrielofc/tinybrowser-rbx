import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

// Shield OISD combines two OISD wildcard lists by default:
//   1. the "small" list (ads / trackers / unwanted domains)
//   2. the complementary OISD domainswild list
// Override with OISD_LIST_URLS="url1,url2" (multi) or OISD_LIST_URL="single-url".
export const OISD_SMALL_URL = "https://small.oisd.nl/domainswild";
export const OISD_COMPLEMENT_URL = "https://nsfw.oisd.nl/domainswild";
export const OISD_DEFAULT_SOURCES = [OISD_SMALL_URL, OISD_COMPLEMENT_URL];
export const OISD_LICENSE = "https://github.com/sjhgvr/oisd/blob/main/LICENSE";

export function resolveOisdSources(): string[] {
  const multi = (process.env.OISD_LIST_URLS || "").split(",").map((s) => s.trim()).filter(Boolean);
  if (multi.length) return multi;
  const single = (process.env.OISD_LIST_URL || "").trim();
  if (single) return [single];
  return [...OISD_DEFAULT_SOURCES];
}

export interface OisdListInfo {
  name: string;
  entries: number;
  version: string | null;
  lastModified: string | null;
  fromCache: boolean;
  ok: boolean;
  error?: string;
}

export interface OisdStats {
  source: string;
  entries: number;
  version: string | null;
  lastModified: string | null;
  loadedAt: string;
  cachePath: string | null;
  fromCache: boolean;
  lists: OisdListInfo[];
}

/**
 * Multi-list OISD wildcard blocklist (Shield OISD). Every entry "*.example.com"
 * blocks example.com and all of its subdomains. All lists are merged into one
 * Set; lookup walks parent suffixes, so a single Set holds every domain without
 * a trie.
 */
export class OisdList {
  private set = new Set<string>();
  private version: string | null = null;
  private lastModified: string | null = null;
  private loadedAt = 0;
  private cachePath: string | null;
  private sources: string[];
  private sourceLabel: string;
  private refreshMs: number;
  private loading: Promise<void> | null = null;
  private fromCache = false;
  private lists: OisdListInfo[] = [];

  constructor(opts: { cachePath?: string | null; refreshMs?: number; sources?: string[] } = {}) {
    this.cachePath = opts.cachePath === undefined ? new URL("../.cache/oisd-domainswild.txt", import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1") : opts.cachePath;
    this.sources = (opts.sources && opts.sources.length ? opts.sources : resolveOisdSources()).slice(0, 8);
    this.sourceLabel = this.sources.length === 1 ? "OISD (1 lista)" : "OISD (" + this.sources.length + " listas)";
    this.refreshMs = opts.refreshMs ?? 6 * 60 * 60 * 1000;
  }

  get size() { return this.set.size; }
  get ageMs() { return Date.now() - this.loadedAt; }
  get sourceUrls() { return this.sources.slice(); }

  stats(): OisdStats {
    return {
      source: this.sourceLabel,
      entries: this.set.size,
      version: this.version,
      lastModified: this.lastModified,
      loadedAt: this.loadedAt ? new Date(this.loadedAt).toISOString() : new Date(0).toISOString(),
      cachePath: this.cachePath,
      fromCache: this.fromCache,
      lists: this.lists,
    };
  }

  async init(): Promise<void> {
    if (this.set.size > 0) return;
    await this.load(false);
  }

  async maybeRefresh(): Promise<void> {
    if (this.set.size === 0) { await this.load(false); return; }
    if (Date.now() - this.loadedAt > this.refreshMs) await this.load(true).catch(() => {});
  }

  private cacheFileFor(i: number): string | null {
    if (!this.cachePath) return null;
    if (this.sources.length === 1) return this.cachePath;
    return i === 0 ? this.cachePath : this.cachePath + "." + i;
  }

  private listName(i: number, url: string): string {
    if (url === OISD_SMALL_URL) return "small";
    if (url === OISD_COMPLEMENT_URL) return "complementar";
    return "lista-" + (i + 1);
  }

  private async load(force: boolean): Promise<void> {
    if (this.loading) return this.loading;
    this.loading = (async () => {
      const merged = new Set<string>();
      const lists: OisdListInfo[] = [];
      let anyOk = false;
      let allFromCache = true;
      let lastError: any = null;
      for (let i = 0; i < this.sources.length; i++) {
        const url = this.sources[i];
        const name = this.listName(i, url);
        const file = this.cacheFileFor(i);
        let text: string | null = null;
        let fromCache = false;
        if (file && existsSync(file)) {
          try {
            const age = Date.now() - statSync(file).mtimeMs;
            if (!force || age < 5000) {
              text = readFileSync(file, "utf8");
              fromCache = true;
            }
          } catch {}
        }
        let error: string | undefined;
        if (text === null) {
          try {
            const res = await fetch(url, {
              headers: { "user-agent": "TinyBrowserRoblox/0.1 (+Shield-OISD)", accept: "text/plain" },
              signal: AbortSignal.timeout(60000),
            });
            if (!res.ok) throw new Error("HTTP " + res.status);
            text = await res.text();
            if (file) {
              try {
                mkdirSync(dirname(file), { recursive: true });
                writeFileSync(file, text);
              } catch {}
            }
          } catch (e: any) {
            error = String(e?.message || e).slice(0, 160);
            lastError = e;
          }
        }
        if (text === null) {
          allFromCache = false;
          lists.push({ name, entries: 0, version: null, lastModified: null, fromCache: false, ok: false, error });
          continue;
        }
        const parsed = parseOisd(text);
        for (const d of parsed.domains) merged.add(d);
        lists.push({ name, entries: parsed.domains.size, version: parsed.version, lastModified: parsed.lastModified, fromCache, ok: true });
        anyOk = true;
        if (!fromCache) allFromCache = false;
      }
      if (!anyOk) throw lastError || new Error("OISD download failed");
      const okLists = lists.filter((l) => l.ok);
      this.set = merged;
      this.lists = lists;
      this.version = okLists.map((l) => l.version).filter(Boolean).join(" + ") || null;
      this.lastModified = okLists.map((l) => l.lastModified).filter(Boolean)[0] || null;
      this.loadedAt = Date.now();
      this.fromCache = allFromCache;
    })();
    try {
      await this.loading;
    } finally {
      this.loading = null;
    }
  }

  isBlockedHost(hostname: string): boolean {
    let h = String(hostname || "").toLowerCase().trim().replace(/\.$/, "");
    if (!h) return false;
    while (h) {
      if (this.set.has(h)) return true;
      const dot = h.indexOf(".");
      if (dot < 0) break;
      h = h.slice(dot + 1);
      if (!h.includes(".")) break;
    }
    return false;
  }

  isBlockedUrl(url: string): boolean {
    try {
      return this.isBlockedHost(new URL(url).hostname);
    } catch {
      return false;
    }
  }
}

export function parseOisd(text: string): { domains: Set<string>; version: string | null; lastModified: string | null } {
  const domains = new Set<string>();
  let version: string | null = null;
  let lastModified: string | null = null;
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    if (line.startsWith("#")) {
      const v = line.match(/^#\s*Version:\s*(.+)$/i);
      if (v) version = v[1].trim();
      const lm = line.match(/^#\s*Last modified:\s*(.+)$/i);
      if (lm) lastModified = lm[1].trim();
      continue;
    }
    if (line.startsWith("!") || line.startsWith("@")) continue;
    let d = line.toLowerCase();
    if (d.startsWith("||")) d = d.slice(2);
    if (d.startsWith("*.")) d = d.slice(2);
    else if (d.startsWith(".")) d = d.slice(1);
    // Strip adblock-style anchors/suffixes if present
    d = d.replace(/[\^$].*$/, "").replace(/\/$/, "");
    if (!d || d.includes(" ") || d.includes("/") || !d.includes(".")) continue;
    domains.add(d);
  }
  return { domains, version, lastModified };
}
