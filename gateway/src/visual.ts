// Visual mode: embeds the real tinybrowser engine (@tinybrowser/wasm 0.0.24,
// QuickJS-ng + its own HTML/CSS engine) inside the Bun gateway to screenshot
// JavaScript-heavy pages. Every request the engine makes passes through our
// Shield OISD/private-host guard, and the PNG it renders is converted to RGBA
// pixels for Roblox EditableImage with sharp. Structured mode stays the default; this is
// the fallback that proves the tinybrowser port end-to-end.

import { readFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { safeUrl, hostOf } from "./url";
import { fail, HttpError, type Deps } from "./render";
import { toRgba } from "./raster";

let loadPromise: Promise<{ instantiate: any; createTinyBrowser: any; headerWebSocket: any; bytes: Record<string, Uint8Array> }> | null = null;
async function loadEngine() {
  if (!loadPromise) {
    loadPromise = (async () => {
      const { instantiate } = await import("@tinybrowser/wasm/instantiate");
      const { createTinyBrowser, headerWebSocket } = await import("@tinybrowser/wasm/promise");
      const names = ["tinybrowser.core.wasm", "tinybrowser.core2.wasm", "tinybrowser.core3.wasm"];
      // Local dev: gateway/assets/tinybrowser. Vercel: included via vercel.json includeFiles and cwd = function root.
      const dirs = [
        process.env.TINYBROWSER_WASM_DIR,
        join(process.cwd(), "assets", "tinybrowser"),
        fileURLToPath(new URL("../assets/tinybrowser/", import.meta.url)),
      ].filter(Boolean) as string[];
      const bytes: Record<string, Uint8Array> = {};
      for (const name of names) {
        let file: string | null = null;
        for (const dir of dirs) {
          const candidate = join(dir, name);
          if (existsSync(candidate)) { file = candidate; break; }
        }
        if (!file) throw new Error("wasm do tinybrowser nao encontrado (rode tools/copy_wasm ou verifique assets/tinybrowser): " + name);
        bytes[name] = new Uint8Array(await readFile(file));
      }
      return { instantiate, createTinyBrowser, headerWebSocket, bytes };
    })();
    loadPromise.catch(() => { loadPromise = null; });
  }
  return loadPromise;
}

export interface ShotOptions { width?: number; height?: number; maxWidth?: number; maxHeight?: number; maxPixels?: number; timeoutMs?: number; }

export async function renderShot(rawUrl: string, deps: Deps, opts: ShotOptions = {}) {
  const t0 = Date.now();
  const check = safeUrl(rawUrl);
  if (!check.ok) return fail(check.reason, check.reason === "private_host" ? "Enderecos privados sao bloqueados pelo gateway" : "URL invalida", {}, deps);
  if (deps.oisd.isBlockedUrl(check.url)) {
    return fail("blocked", "Dominio bloqueado pelo Shield OISD", { host: hostOf(check.url), url: check.url, code: "OISD_BLOCKED" }, deps);
  }
  const viewW = Math.max(320, Math.min(720, Math.round(opts.width ?? 480)));
  const viewH = Math.max(220, Math.min(720, Math.round(opts.height ?? Math.round(viewW / 1.56))));
  const maxWidth = Math.max(160, Math.min(720, Math.round(opts.maxWidth ?? 440)));
  const maxHeight = Math.max(120, Math.min(900, Math.round(opts.maxHeight ?? 640)));
  const maxPixels = Math.max(20000, Math.min(130000, Math.round(opts.maxPixels ?? 96000)));
  const timeoutMs = Math.max(5000, Math.min(45000, Math.round(opts.timeoutMs ?? 22000)));

  let browser: any = null;
  const blockedHosts = new Set<string>();
  try {
    const engine = await loadEngine();
    const guardFetch = async (input: any, init?: any) => {
      let target = "";
      try {
        if (typeof input === "string") target = input;
        else if (input instanceof URL) target = input.href;
        else if (input && typeof input.url === "string") target = input.url;
      } catch {}
      if (target) {
        const c = safeUrl(target);
        if (!c.ok) throw new Error("TinyBrowser guard: " + c.reason);
        if (deps.oisd.isBlockedUrl(target)) {
          blockedHosts.add(hostOf(target));
          throw new Error("TinyBrowser guard: blocked by Shield OISD");
        }
      }
      return fetch(input, init);
    };
    browser = await engine.createTinyBrowser({
      instantiate: engine.instantiate,
      module: { bytes: engine.bytes },
      fetch: guardFetch,
      webSocket: engine.headerWebSocket,
      files: {},
    });
    const context = browser.createUserContext({ identity: { userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 TinyBrowserVisual/0.1" } });
    const tab = context.createTab();
    if (typeof tab.setViewport === "function") { try { await tab.setViewport(viewW, viewH); } catch {} }
    const nav = await tab.navigate(check.url, { waitUntil: "load", timeoutMs });
    if (!nav || nav.ok === false) {
      const reason = nav ? (nav.reason || nav.error || "navigation-failed") : "navigation-failed";
      await browser.close().catch(() => {});
      return fail("visual_failed", "tinybrowser nao conseguiu carregar a pagina (" + reason + ")", { url: check.url, reason }, deps);
    }
    const shotBytes: Uint8Array = await tab.captureScreenshot({ width: viewW, height: viewH, format: { tag: "png" } });
    const rgba = await toRgba(shotBytes, { maxWidth, maxHeight, maxPixels });
    let title = check.url;
    try { title = (typeof tab.title === "function" ? tab.title() : "") || check.url; } catch {}
    await browser.close().catch(() => {});
    browser = null;
    return {
      ok: true as const,
      url: check.url,
      finalUrl: nav.url || check.url,
      title,
      w: rgba.w, h: rgba.h,
      format: "rgba",
      data: rgba.raw.toString("base64"),
      bytes: rgba.raw.byteLength,
      source: rgba.source,
      engine: "tinybrowser-wasm 0.0.24 (QuickJS-ng)",
      blockedSubresources: blockedHosts.size,
      blockedHosts: Array.from(blockedHosts).slice(0, 10),
      ms: Date.now() - t0,
      oisd: { entries: deps.oisd.stats().entries, version: deps.oisd.stats().version },
    };
  } catch (e: any) {
    if (browser) { try { await browser.close(); } catch {} }
    if (e instanceof HttpError) return fail(e.code, e.message, e.extra, deps);
    return fail("visual_failed", "Modo visual falhou: " + String(e?.message || e).slice(0, 220), { url: check.url }, deps);
  }
}
