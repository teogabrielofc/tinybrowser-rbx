// URL safety helpers shared by the gateway endpoints.

const IPV4_RE = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;

export function normalizeUrl(raw: string): string | null {
  let s = String(raw ?? "").trim();
  if (!s) return null;
  if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
    // Bare host/path like "example.com/wiki" or "localhost:3000"
    s = "https://" + s;
  }
  try {
    const u = new URL(s);
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    if (!u.hostname) return null;
    return u.href;
  } catch {
    return null;
  }
}

export function isHttpUrl(url: string): boolean {
  try {
    const u = new URL(url);
    return (u.protocol === "http:" || u.protocol === "https:") && !!u.hostname;
  } catch {
    return false;
  }
}

export function resolveUrl(href: string | undefined | null, base: string): string | null {
  if (!href) return null;
  const h = String(href).trim();
  if (!h || h.startsWith("#")) return null;
  try {
    const u = new URL(h, base);
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    return u.href;
  } catch {
    return null;
  }
}

export function hostOf(url: string): string {
  try {
    return new URL(url).hostname.toLowerCase();
  } catch {
    return "";
  }
}

export function isPrivateHost(hostname: string): boolean {
  let h = String(hostname || "").toLowerCase().trim();
  if (h.startsWith("[") && h.endsWith("]")) h = h.slice(1, -1);
  h = h.replace(/\.$/, "");
  if (!h) return true;
  if (h === "localhost" || h.endsWith(".localhost") || h.endsWith(".local") || h.endsWith(".internal")) return true;
  if (h === "::" || h === "::1") return true;
  if (h.startsWith("fc") || h.startsWith("fd") || h.startsWith("fe80") || h.startsWith("ff")) {
    // IPv6 unique-local, link-local, multicast (only if it looks like an IPv6 literal)
    if (/^[0-9a-f:]+$/.test(h) && h.includes(":")) return true;
  }
  const mapped = h.match(/^::ffff:(.+)$/);
  if (mapped) return isPrivateHost(mapped[1]);
  const m = h.match(IPV4_RE);
  if (m) {
    const a = Number(m[1]), b = Number(m[2]), c = Number(m[3]), d = Number(m[4]);
    if (a > 255 || b > 255 || c > 255 || d > 255) return true;
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
    if (a >= 224) return true;
    return false;
  }
  // Single-label hostnames ("router", "intranet") are almost always internal.
  if (!h.includes(".") && !h.includes(":")) return true;
  return false;
}

export function safeUrl(raw: string): { ok: boolean; url: string; reason: string } {
  const url = normalizeUrl(raw);
  if (!url) return { ok: false, url: "", reason: "invalid_url" };
  const host = hostOf(url);
  if (isPrivateHost(host)) return { ok: false, url: "", reason: "private_host" };
  return { ok: true, url, reason: "" };
}

export function encodeQuery(params: Record<string, string | undefined>): string {
  const usp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v !== undefined) usp.set(k, v);
  return usp.toString();
}
