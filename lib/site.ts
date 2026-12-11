import { BASE_PATH } from "./base-path";

/**
 * Canonical public origin (scheme + host only — the `/phobos` path prefix comes
 * from BASE_PATH) for metadata, sitemap, robots, and share cards.
 * Deployment sets NEXT_PUBLIC_SITE_URL; the fallback keeps local builds and
 * preview environments deterministic.
 */
export const DEFAULT_SITE_URL = "https://abbc-space.tw";

export function getSiteUrl(): URL {
  const configured = process.env.NEXT_PUBLIC_SITE_URL ?? DEFAULT_SITE_URL;
  try {
    return new URL(configured);
  } catch {
    return new URL(DEFAULT_SITE_URL);
  }
}

/**
 * Turn a site-relative pathname into an absolute canonical URL, including the
 * BASE_PATH prefix (`siteUrl("/players/1")` → `https://…/phobos/players/1`;
 * `siteUrl("/")` → `https://…/phobos`, matching Next's trailingSlash: false).
 */
export function siteUrl(pathname = "/"): string {
  const path = pathname === "/" ? "" : pathname;
  return new URL(`${BASE_PATH}${path}`, getSiteUrl()).toString();
}

/**
 * Commit the running build came from. `deploy/deploy.sh` sets
 * NEXT_PUBLIC_BUILD_SHA at build time (inlined, so static and dynamic pages
 * agree); it is rendered as `<meta name="phobos-build">` so the deploy health
 * check — and anyone viewing source — can tell which version is live.
 */
export function getBuildSha(): string {
  return process.env.NEXT_PUBLIC_BUILD_SHA || "dev";
}
