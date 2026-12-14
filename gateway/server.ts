// Root entrypoint used by Vercel Functions (zero-config Node server).
// Local development uses src/gateway.ts with Bun.serve (bun run start).
import { copyFileSync, existsSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { createGateway } from "./src/gateway";
import { OisdList } from "./src/oisd";

// Cold-start optimization: if the default lists were bundled into assets/oisd/
// (bun run fetch-oisd, included in the deployment via vercel.json includeFiles),
// copy them to /tmp so OisdList reads local files instead of downloading ~10 MB.
function seedBundledOisd() {
  if (process.env.OISD_LIST_URL || process.env.OISD_LIST_URLS) return;
  const cachePath = process.env.OISD_CACHE_PATH || "/tmp/oisd-domainswild.txt";
  const pairs = [["small.txt", cachePath], ["complement.txt", cachePath + ".1"]];
  for (const [asset, target] of pairs) {
    const src = join(process.cwd(), "assets", "oisd", asset);
    if (!existsSync(src) || existsSync(target)) continue;
    try {
      mkdirSync(dirname(target), { recursive: true });
      copyFileSync(src, target);
    } catch {}
  }
}
seedBundledOisd();

const oisd = new OisdList({ cachePath: process.env.OISD_CACHE_PATH || "/tmp/oisd-domainswild.txt" });
const gw = createGateway({ oisd, quiet: process.env.GATEWAY_DEBUG !== "1" });

export default {
  async fetch(request: Request): Promise<Response> {
    return gw.handle(request);
  },
};
