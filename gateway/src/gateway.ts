// TinyBrowser Roblox Gateway — Bun HTTP server.
// Endpoints: /health, /blockcheck, /fetch, /search, /demo/:name, /img, /shot.

import { OisdList } from "./oisd";
import { renderUrl, renderSearchResult, fail, oisdBrief, type Deps } from "./routing";
import { renderSearch } from "./search";
import { renderImage } from "./images";
import { hostOf } from "./url";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

async function readDemoHtml(name: string): Promise<string | null> {
  const candidates = [
    join(process.cwd(), "demos", name + ".html"),
    fileURLToPath(new URL("../demos/" + name + ".html", import.meta.url)),
  ];
  for (const p of candidates) {
    try { return await readFile(p, "utf8"); } catch {}
  }
  return null;
}

export interface GatewayOptions {
  port?: number;
  hostname?: string;
  cacheTtlMs?: number;
  oisd?: OisdList;
  quiet?: boolean;
}

export function createGateway(opts: GatewayOptions = {}) {
  const oisd = opts.oisd ?? new OisdList();
  const deps: Deps = { oisd };
  const cacheTtl = opts.cacheTtlMs ?? 120_000;
  const pageCache = new Map<string, { at: number; data: any }>();
  const imgCache = new Map<string, { at: number; data: any }>();
  const shotCache = new Map<string, { at: number; data: any }>();
  const MAX_PAGE_CACHE = 120, MAX_IMG_CACHE = 60, MAX_SHOT_CACHE = 10;
  const quiet = opts.quiet ?? false;

  const log = (...args: any[]) => { if (!quiet) console.log(...args); };

  function cacheGet(cache: Map<string, { at: number; data: any }>, key: string) {
    const hit = cache.get(key);
    if (!hit) return null;
    if (Date.now() - hit.at > cacheTtl) { cache.delete(key); return null; }
    return hit.data;
  }
  function cacheSet(cache: Map<string, { at: number; data: any }>, key: string, data: any, max: number) {
    cache.set(key, { at: Date.now(), data });
    if (cache.size > max) {
      const oldest = cache.keys().next().value;
      if (oldest !== undefined) cache.delete(oldest);
    }
  }
  function json(data: any, status = 200, extra: Record<string, string> = {}) {
    return new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", "access-control-allow-origin": "*", "cache-control": "no-store", ...extra } });
  }

  async function demoResult(name: string) {
    if (!/^[a-z0-9_-]{1,32}$/.test(name)) return fail("invalid_demo", "Demo invalida", {}, deps);
    const t0 = Date.now();
    const html = await readDemoHtml(name);
    if (html === null) return fail("demo_not_found", "Demo nao encontrada: " + name, {}, deps);
    const parsed = await renderHtmlString(html, "https://demo.tinybrowser.local/" + name, deps);
    return {
      ...parsed,
      requestedUrl: "tb://demo/" + name,
      url: "tb://demo/" + name,
      demo: name,
      meta: { ...parsed.meta, ms: Date.now() - t0, bytes: html.length },
    };
  }

  async function handle(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: { "access-control-allow-origin": "*", "access-control-allow-methods": "GET,POST,OPTIONS", "access-control-allow-headers": "*" } });
    const expectedToken = process.env.GATEWAY_TOKEN;
    if (expectedToken) {
      const givenToken = req.headers.get("x-tb-token") || url.searchParams.get("token") || "";
      if (givenToken !== expectedToken) return json({ ok: false, error: "unauthorized", message: "Token do gateway invalido ou ausente" }, 401);
    }

    if (path === "/health" || path === "/") {
      await oisd.maybeRefresh().catch(() => {});
      const s = oisd.stats();
      return json({
        ok: true,
        service: "tinybrowser-roblox-gateway",
        version: "0.1.0",
        oisd: { ...s, cachePath: undefined },
        cache: { pages: pageCache.size, images: imgCache.size, shots: shotCache.size },
        uptimeSeconds: Math.round(process.uptime()),
      });
    }

    if (path === "/blockcheck") {
      await oisd.init();
      const target = url.searchParams.get("url") || "";
      let host = "";
      try { host = new URL(target).hostname; } catch { host = target; }
      return json({ ok: true, url: target, host, blocked: oisd.isBlockedHost(host), oisd: oisdBrief(oisd) });
    }

    if (path === "/fetch") {
      await oisd.init();
      const target = url.searchParams.get("url") || "";
      if (!target) return json(fail("invalid_url", "Parametro url obrigatorio", {}, deps), 400);
      const js = url.searchParams.get("js") !== "0";
      const key = "fetch|" + target + "|" + (js ? "1" : "0");
      const cached = cacheGet(pageCache, key);
      if (cached) return json(cached);
      const d: Deps = { oisd, includeScripts: js };
      const result = await renderUrl(target, d);
      if (result.ok) cacheSet(pageCache, key, result, MAX_PAGE_CACHE);
      return json(result);
    }

    if (path === "/search") {
      await oisd.init();
      const q = url.searchParams.get("q") || "";
      const key = "search|" + q.toLowerCase();
      const cached = cacheGet(pageCache, key);
      if (cached) return json(cached);
      const result = await renderSearch(q, deps);
      if (result.ok) cacheSet(pageCache, key, result, MAX_PAGE_CACHE);
      return json(result);
    }

    const demoMatch = path.match(/^\/demo\/([^/]+)$/);
    if (demoMatch) {
      await oisd.init();
      const name = decodeURIComponent(demoMatch[1]).toLowerCase();
      const key = "demo|" + name;
      const cached = cacheGet(pageCache, key);
      if (cached) return json(cached);
      const result = await demoResult(name);
      if (result.ok) cacheSet(pageCache, key, result, MAX_PAGE_CACHE);
      return json(result);
    }

    if (path === "/img") {
      await oisd.init();
      const target = url.searchParams.get("u") || "";
      if (!target) return json(fail("invalid_url", "Parametro u obrigatorio", {}, deps), 400);
      const width = Math.max(32, Math.min(720, parseInt(url.searchParams.get("w") || "360", 10) || 360));
      const height = Math.max(32, Math.min(1200, parseInt(url.searchParams.get("h") || "560", 10) || 560));
      const key = "img|" + target + "|" + width + "x" + height;
      const cached = cacheGet(imgCache, key);
      if (cached) return json(cached);
      const result = await renderImage(target, deps, { maxWidth: width, maxHeight: height });
      if (result.ok) cacheSet(imgCache, key, result, MAX_IMG_CACHE);
      return json(result);
    }

    if (path === "/shot") {
      await oisd.init();
      const target = url.searchParams.get("url") || "";
      if (!target) return json(fail("invalid_url", "Parametro url obrigatorio", {}, deps), 400);
      const width = Math.max(320, Math.min(640, parseInt(url.searchParams.get("w") || "480", 10) || 480));
      const key = "shot|" + target + "|" + width;
      const cached = shotCache.get(key);
      if (cached && Date.now() - cached.at < 300_000) return json(cached.data);
      const result = await renderShot(target, deps, width);
      if (result.ok) cacheSet(shotCache, key, result, MAX_SHOT_CACHE);
      return json(result);
    }

    return json({ ok: false, error: "not_found", message: "Rota nao encontrada: " + path }, 404);
  }

  async function renderHtmlString(html: string, pageUrl: string, d: Deps) {
    return renderSearchResult(html, pageUrl, d);
  }

  async function renderShot(target: string, d: Deps, width: number) {
    try {
      const mod = await import("./visual");
      return await mod.renderShot(target, d, { width });
    } catch (e: any) {
      return fail("visual_unavailable", "Modo visual (tinybrowser WASM) indisponivel: " + (e?.message || String(e)), {}, d);
    }
  }

  let server: ReturnType<typeof Bun.serve> | null = null;
  async function start() {
    await oisd.init().catch((e) => log("[oisd] falha ao carregar lista:", e?.message || e));
    const port = opts.port ?? Number(process.env.PORT || 48765);
    const hostname = opts.hostname ?? process.env.HOST ?? "127.0.0.1";
    server = Bun.serve({
      port, hostname,
      async fetch(req) {
        const t0 = Date.now();
        try {
          const res = await handle(req);
          const u = new URL(req.url);
          log("[gw] " + req.method + " " + u.pathname + " " + res.status + " " + (Date.now() - t0) + "ms");
          return res;
        } catch (e: any) {
          log("[gw] ERRO", e?.stack || e);
          return json({ ok: false, error: "internal_error", message: String(e?.message || e) }, 500);
        }
      },
    });
    const s = oisd.stats();
    console.log("[gateway] TinyBrowser Roblox Gateway em http://" + hostname + ":" + port);
    console.log("[gateway] Shield OISD: " + s.entries + " dominios (versao " + (s.version || "?") + ")");
    const timer = setInterval(() => { oisd.maybeRefresh().catch(() => {}); }, 30 * 60 * 1000);
    (timer as any).unref?.();
    return server;
  }

  return { start, handle, oisd, deps, stats: () => ({ oisd: oisd.stats(), pages: pageCache.size, images: imgCache.size }), get server() { return server; } };
}

export { hostOf };

if (import.meta.main) {
  const gw = createGateway();
  await gw.start();
}
