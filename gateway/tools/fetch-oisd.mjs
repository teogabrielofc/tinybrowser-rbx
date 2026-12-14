// Downloads the default Shield OISD lists into assets/oisd/ so Vercel deployments can
// seed /tmp on cold start without waiting for the network. assets/oisd/ is gitignored.
// Usage: bun run fetch-oisd
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const dir = join(root, "assets", "oisd");
mkdirSync(dir, { recursive: true });
const lists = [
  { file: "small.txt", url: process.env.OISD_SMALL_URL || "https://small.oisd.nl/domainswild" },
  { file: "complement.txt", url: process.env.OISD_COMPLEMENT_URL || "https://nsfw.oisd.nl/domainswild" },
];
for (const list of lists) {
  const res = await fetch(list.url, { headers: { "user-agent": "TinyBrowserRoblox/0.1 (+Shield-OISD)" }, signal: AbortSignal.timeout(60000) });
  if (!res.ok) throw new Error("Falha ao baixar " + list.file + ": HTTP " + res.status);
  const text = await res.text();
  writeFileSync(join(dir, list.file), text);
  console.log("baixado", list.file, text.length, "bytes");
}
