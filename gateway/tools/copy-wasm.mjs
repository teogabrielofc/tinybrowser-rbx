// Copies the tinybrowser core WASM modules into assets/tinybrowser so Vercel's
// includeFiles can ship them with the function. Run after upgrading @tinybrowser/wasm.
import { copyFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const srcDir = join(root, "node_modules", "@tinybrowser", "wasm", "dist", "wasm");
const dstDir = join(root, "assets", "tinybrowser");
mkdirSync(dstDir, { recursive: true });
for (const name of ["tinybrowser.core.wasm", "tinybrowser.core2.wasm", "tinybrowser.core3.wasm"]) {
  copyFileSync(join(srcDir, name), join(dstDir, name));
  console.log("copiado", name);
}
