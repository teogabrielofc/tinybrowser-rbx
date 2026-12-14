// Image decoding/resizing with sharp (libvips). Works in Bun, Node and Vercel Functions.
import sharp from "sharp";

export interface RasterOptions { maxWidth: number; maxHeight: number; maxPixels: number; }
export interface RasterResult { w: number; h: number; raw: Buffer; source: { w: number; h: number }; }

export async function toRgba(bytes: Uint8Array | Buffer, opts: RasterOptions): Promise<RasterResult> {
  const input = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const meta = await sharp(input, { animated: false }).metadata();
  let sw = meta.width || 0;
  let sh = meta.height || 0;
  if ((meta.orientation || 1) >= 5) { const tmp = sw; sw = sh; sh = tmp; }
  if (!sw || !sh) throw new Error("dimensoes invalidas da imagem");
  const scale = Math.min(1, opts.maxWidth / sw, opts.maxHeight / sh, Math.sqrt(opts.maxPixels / (sw * sh)));
  const targetW = Math.max(1, Math.round(sw * scale));
  const targetH = Math.max(1, Math.round(sh * scale));
  const { data, info } = await sharp(input, { animated: false })
    .rotate()
    .resize({ width: targetW, height: targetH, fit: "inside", withoutEnlargement: true })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  if (info.channels !== 4) throw new Error("formato RGBA inesperado: " + info.channels + " canais");
  return { w: info.width, h: info.height, raw: data, source: { w: Math.round(sw), h: Math.round(sh) } };
}
