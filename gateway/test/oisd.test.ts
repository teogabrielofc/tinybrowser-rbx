import { afterAll, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { OisdList, parseOisd } from "../src/oisd";

const dir = mkdtempSync(join(tmpdir(), "tb-oisd-"));
const fixture = join(dir, "oisd.txt");
const extraFixture = fixture + ".1";
writeFileSync(fixture, "# Version: 202601010000\n# Last modified: 2026-01-01T00:00:00+0000\n*.example.com\n*.foo.bar\n!comment\nexample.org\n");
writeFileSync(extraFixture, "# Version: 202601010100\n# Last modified: 2026-01-01T01:00:00+0000\n*.tracker.test\n*.example.com\n*.ads.test\n");

afterAll(() => { try { rmSync(dir, { recursive: true, force: true }); } catch {} });

describe("Shield OISD list", () => {
  test("parseOisd reads wildcard entries and metadata", () => {
    const parsed = parseOisd("# Version: 7\n# Last modified: ontem\n*.blocked.test\nexample.com\n! x\nbad line with spaces\n");
    expect(parsed.version).toBe("7");
    expect(parsed.lastModified).toBe("ontem");
    expect(parsed.domains.has("blocked.test")).toBe(true);
    expect(parsed.domains.has("example.com")).toBe(true);
    expect(parsed.domains.has("bad")).toBe(false);
  });
  test("isBlockedHost matches domains and subdomains, not lookalike suffixes", async () => {
    const list = new OisdList({ cachePath: fixture, sources: ["https://small.fixture.test/domainswild"] });
    await list.init();
    expect(list.size).toBe(3);
    expect(list.isBlockedHost("example.com")).toBe(true);
    expect(list.isBlockedHost("a.b.example.com")).toBe(true);
    expect(list.isBlockedHost("EXAMPLE.COM.")).toBe(true);
    expect(list.isBlockedHost("notexample.com")).toBe(false);
    expect(list.isBlockedHost("foo.bar")).toBe(true);
    expect(list.isBlockedHost("x.foo.bar")).toBe(true);
    expect(list.isBlockedHost("example.org")).toBe(true);
    expect(list.isBlockedHost("example.net")).toBe(false);
    expect(list.isBlockedUrl("https://sub.blocked.test/watch")).toBe(false);
    expect(list.isBlockedUrl("https://sub.example.com/watch")).toBe(true);
  });
  test("merges multiple OISD lists into one lookup set", async () => {
    const list = new OisdList({ cachePath: fixture, sources: ["https://small.fixture.test/domainswild", "https://extra.fixture.test/domainswild"] });
    await list.init();
    expect(list.size).toBe(5);
    expect(list.isBlockedHost("ads.test")).toBe(true);
    expect(list.isBlockedHost("x.ads.test")).toBe(true);
    expect(list.isBlockedHost("example.org")).toBe(true);
    expect(list.isBlockedHost("example.net")).toBe(false);
    const st = list.stats();
    expect(st.lists.length).toBe(2);
    expect(st.lists.every((l) => l.ok)).toBe(true);
    expect(st.version).toContain("202601010000");
    expect(st.version).toContain("202601010100");
  });
});
