import { describe, expect, test } from "bun:test";
import { normalizeUrl, resolveUrl, isPrivateHost, safeUrl, hostOf } from "../src/url";

describe("url safety", () => {
  test("normalizeUrl adds https and rejects non-http schemes", () => {
    expect(normalizeUrl("example.com/wiki")).toBe("https://example.com/wiki");
    expect(normalizeUrl("http://example.com/")).toBe("http://example.com/");
    expect(normalizeUrl("javascript:alert(1)")).toBeNull();
    expect(normalizeUrl("file:///C:/Windows/win.ini")).toBeNull();
    expect(normalizeUrl("")).toBeNull();
  });
  test("resolveUrl resolves relative links and drops mailto/javascript", () => {
    expect(resolveUrl("/a/b?x=1", "https://site.test/dir/page")).toBe("https://site.test/a/b?x=1");
    expect(resolveUrl("../c", "https://site.test/dir/page")).toBe("https://site.test/c");
    expect(resolveUrl("mailto:a@b.c", "https://site.test/")).toBeNull();
    expect(resolveUrl("javascript:void(0)", "https://site.test/")).toBeNull();
    expect(resolveUrl("#frag", "https://site.test/")).toBeNull();
  });
  test("private hosts are blocked", () => {
    for (const h of ["localhost", "foo.localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254", "0.0.0.0", "::1", "fc00::1", "fe80::1", "::ffff:127.0.0.1", "intranet"]) {
      expect(isPrivateHost(h)).toBe(true);
    }
    for (const h of ["example.com", "8.8.8.8", "172.32.0.1", "sub.domain.co.uk"]) expect(isPrivateHost(h)).toBe(false);
  });
  test("safeUrl combines scheme and host checks", () => {
    expect(safeUrl("https://example.com/x").ok).toBe(true);
    expect(safeUrl("http://127.0.0.1:8080/").ok).toBe(false);
    expect(safeUrl("ftp://example.com/").ok).toBe(false);
    expect(hostOf("https://www.Example.com/x")).toBe("www.example.com");
  });
});
