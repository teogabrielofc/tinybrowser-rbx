import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { createGateway } from "../src/gateway";

let gw: ReturnType<typeof createGateway>;
let base = "";

beforeAll(async () => {
  gw = createGateway({ port: 0, hostname: "127.0.0.1", quiet: true, cacheTtlMs: 60_000 });
  await gw.start();
  const addr = gw.server!.hostname === "127.0.0.1" ? "http://127.0.0.1:" + gw.server!.port : "http://localhost:" + gw.server!.port;
  base = addr;
}, 60000);

afterAll(() => { try { gw.server?.stop(true); } catch {} });

async function getJson(path: string) {
  const r = await fetch(base + path);
  return { status: r.status, body: await r.json() as any };
}

describe("gateway HTTP", () => {
  test("health reports OISD status", async () => {
    const { status, body } = await getJson("/health");
    expect(status).toBe(200);
    expect(body.ok).toBe(true);
    expect(body.service).toBe("tinybrowser-roblox-gateway");
    expect(body.oisd.entries).toBeGreaterThan(0);
  });
  test("blockcheck flags OISD domains", async () => {
    const blocked = await getJson("/blockcheck?url=" + encodeURIComponent("https://www.googlesyndication.com/"));
    expect(blocked.body.blocked).toBe(true);
    const clean = await getJson("/blockcheck?url=" + encodeURIComponent("https://example.com/"));
    expect(clean.body.blocked).toBe(false);
  });
  test("demo pages render through the pipeline", async () => {
    const js = await getJson("/demo/js");
    expect(js.body.ok).toBe(true);
    expect(js.body.title).toContain("TinyJS");
    expect(js.body.scripts.length).toBe(1);
    expect(js.body.page.bg).toBe("#0b1220");
    const css = await getJson("/demo/css");
    expect(css.body.ok).toBe(true);
    expect(css.body.page.classStyles.accent?.fg).toBe("#4f46e5");
    const media = await getJson("/demo/media");
    expect(media.body.page.nodes.some((n: any) => n.t === "container")).toBe(true);
    const missing = await getJson("/demo/nao-existe");
    expect(missing.body.ok).toBe(false);
    expect(missing.body.error).toBe("demo_not_found");
  });
  test("fetch blocks OISD domains before any network request", async () => {
    const r = await getJson("/fetch?url=" + encodeURIComponent("https://googlesyndication.com/"));
    expect(r.body.ok).toBe(false);
    expect(r.body.error).toBe("blocked");
    expect(r.body.code).toBe("OISD_BLOCKED");
    expect(r.body.host).toBe("googlesyndication.com");
    const priv = await getJson("/fetch?url=" + encodeURIComponent("http://127.0.0.1:48765/health"));
    expect(priv.body.ok).toBe(false);
    expect(priv.body.error).toBe("private_host");
  });
  test("invalid query returns structured errors", async () => {
    const r = await getJson("/fetch");
    expect(r.status).toBe(400);
    expect(r.body.ok).toBe(false);
    const nf = await getJson("/rota-inexistente");
    expect(nf.status).toBe(404);
    expect(nf.body.error).toBe("not_found");
  });
});
