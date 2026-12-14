// Image proxy: fetches (already Shield-OISD-checked) images, then normalizes any
// browser image format into raw RGBA pixels with sharp. The Roblox client paints
// those pixels into an EditableImage, so no Roblox asset uploads are needed.
// sharp (libvips) keeps the same code running locally on Bun and on Node.js /
// Vercel Functions without external binaries.

import { fetchResource, HttpError, fail, type Deps } from "./render";
import { toRgba } from "./raster";

export interface ImageOptions {
  maxWidth?: number;
  maxHeight?: number;
  maxPixels?: number;
  timeoutMs?: number;
}

export async function renderImage(rawUrl: string, deps: Deps, opts: ImageOptions = {}) {
  const maxWidth = Math.max(32, Math.min(900, opts.maxWidth ?? 360));
  const maxHeight = Math.max(32, Math.min(1600, opts.maxHeight ?? 560));
  const maxPixels = Math.max(1000, Math.min(240_000, opts.maxPixels ?? 80_000));
  let res;
  try {
    res = await fetchResource(rawUrl, deps, { maxBytes: 6_000_000, timeoutMs: opts.timeoutMs ?? 9000, accept: "image/avif,image/webp,image/apng,image/*,*/*;q=0.5" });
  } catch (e) {
    if (e instanceof HttpError) return fail(e.code, e.message, e.extra, deps);
    return fail("fetch_failed", "Falha ao buscar imagem: " + (e as any)?.message, {}, deps);
  }
  if (res.status >= 400) return fail("http_error", "Imagem respondeu HTTP " + res.status, { url: res.finalUrl, status: res.status }, deps);
  const mime = res.mime;
  if (!mime.startsWith("image/")) return fail("unsupported_image", "Recurso nao e uma imagem (" + (mime || "?") + ")", { url: res.finalUrl }, deps);
  if (mime.includes("svg")) return fail("unsupported_image", "Imagens SVG nao sao suportadas", { url: res.finalUrl }, deps);
  try {
    const rgba = await toRgba(res.bytes, { maxWidth, maxHeight, maxPixels });
    return {
      ok: true as const,
      url: rawUrl,
      w: rgba.w, h: rgba.h,
      format: "rgba",
      data: rgba.raw.toString("base64"),
      bytes: rgba.raw.byteLength,
      source: rgba.source,
      mime,
      oisd: { entries: deps.oisd.stats().entries, version: deps.oisd.stats().version },
    };
  } catch (e: any) {
    return fail("image_decode_failed", "Nao foi possivel decodificar a imagem: " + String(e?.message || e).slice(0, 160), { url: res.finalUrl }, deps);
  }
}
