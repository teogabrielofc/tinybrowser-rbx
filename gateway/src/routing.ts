import { extractPage } from "./extract";
import { oisdBrief, fail, type Deps } from "./render";

export { renderUrl, fail, oisdBrief, type Deps } from "./render";

export async function renderSearchResult(html: string, pageUrl: string, deps: Deps, metaExtra: Record<string, any> = {}) {
  const parsed = extractPage(html, pageUrl, { includeScripts: deps.includeScripts !== false, isBlocked: (u) => deps.oisd.isBlockedUrl(u) });
  return {
    ok: true as const,
    requestedUrl: pageUrl,
    url: pageUrl,
    status: 200,
    contentType: "text/html",
    title: parsed.title,
    description: parsed.description,
    siteName: parsed.siteName,
    themeColor: parsed.themeColor,
    lang: parsed.lang,
    page: parsed.page,
    scripts: parsed.scripts,
    meta: { ...parsed.meta, ms: 0, truncated: parsed.meta.truncated, ...metaExtra },
    oisd: oisdBrief(deps.oisd),
  };
}
