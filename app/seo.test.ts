import { migrate } from "drizzle-orm/node-postgres/migrator";
import { inArray } from "drizzle-orm";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { db, pool } from "@/lib/db/client";
import { playerCurrentStatus, playerRecentForm, players, teams } from "@/lib/db/schema";
import sitemap from "./sitemap.ts";
import robots from "./robots.ts";
import { generateMetadata as generatePlayerMetadata } from "./players/[id]/page.tsx";
import { generateMetadata as generateGlossaryMetadata } from "./glossary/[slug]/page.tsx";
import { siteOpenGraph } from "@/lib/seo/open-graph";

const TRACKED_ID = 905001;
const ARCHIVED_ID = 905002;
const PLAYER_IDS = [TRACKED_ID, ARCHIVED_ID];
const TEAM_ID = 995001;

async function cleanup() {
  await db.delete(playerRecentForm).where(inArray(playerRecentForm.playerId, PLAYER_IDS));
  await db.delete(playerCurrentStatus).where(inArray(playerCurrentStatus.playerId, PLAYER_IDS));
  await db.delete(players).where(inArray(players.mlbPlayerId, PLAYER_IDS));
  await db.delete(teams).where(inArray(teams.mlbTeamId, [TEAM_ID]));
}

beforeAll(async () => {
  await migrate(db, { migrationsFolder: "./drizzle" });
  await cleanup();
  await db.insert(teams).values({ mlbTeamId: TEAM_ID, nameEn: "SEO Team", nameZh: "搜尋隊", level: "mlb" });
  await db.insert(players).values([
    { mlbPlayerId: TRACKED_ID, nameEn: "SEO Tracked", nameZh: "SEO 追蹤", lifecycle: "tracked" },
    { mlbPlayerId: ARCHIVED_ID, nameEn: "SEO Archived", nameZh: "SEO 封存", lifecycle: "archived" },
  ]);
  await db.insert(playerCurrentStatus).values({
    playerId: TRACKED_ID, affiliation: "rostered", teamId: TEAM_ID, level: "mlb", health: "active",
  });
  await db.insert(playerRecentForm).values({
    playerId: TRACKED_ID, sentenceZh: "近 5 場打擊率 .400", pattern: "recent_agg",
  });
});

afterAll(async () => {
  await cleanup();
  await pool.end();
});

describe("SEO metadata routes", () => {
  it("includes static pages, every player including archived, and glossary terms in sitemap.xml", async () => {
    const entries = await sitemap();
    const urls = entries.map((entry) => entry.url);

    expect(urls).toEqual(expect.arrayContaining([
      expect.stringMatching(/\/phobos$/),
      expect.stringMatching(/\/phobos\/players$/),
      expect.stringMatching(/\/phobos\/glossary$/),
      expect.stringMatching(new RegExp(`/phobos/players/${TRACKED_ID}$`)),
      expect.stringMatching(new RegExp(`/phobos/players/${ARCHIVED_ID}$`)),
      expect.stringMatching(/\/phobos\/glossary\/wrc-plus$/),
    ]));
    // 站台掛在 /phobos 子路徑：每個對外網址都要帶前綴，否則會指到網域根目錄（另一個專案）。
    expect(urls.every((url) => url.startsWith("https://"))).toBe(true);
    expect(urls.every((url) => new URL(url).pathname.startsWith("/phobos"))).toBe(true);
  });

  it("allows all crawlers and advertises the absolute sitemap URL", () => {
    const result = robots();

    expect(result.rules).toEqual({ userAgent: "*", allow: "/" });
    expect(result.sitemap).toMatch(/^https:\/\/[^/]+\/phobos\/sitemap\.xml$/);
  });

  it("builds player share metadata from the current team, recent form, and MLB logo", async () => {
    const metadata = await generatePlayerMetadata({
      params: Promise.resolve({ id: String(TRACKED_ID) }),
    });
    const openGraph = metadata.openGraph as { title?: string; description?: string; images?: string[] };

    expect(openGraph.title).toContain("SEO 追蹤");
    expect(openGraph.title).toContain("搜尋隊");
    expect(openGraph.description).toBe("近 5 場打擊率 .400");
    // Raster PNG endpoint — SVG og:image isn't rendered by social scrapers.
    expect(openGraph.images).toContain(`https://midfield.mlbstatic.com/v1/team/${TEAM_ID}/spots/96`);
  });

  it("falls back to the site image when a player has no team", async () => {
    const metadata = await generatePlayerMetadata({
      params: Promise.resolve({ id: String(ARCHIVED_ID) }),
    });
    const openGraph = metadata.openGraph as { images?: string[] };

    expect(openGraph.images?.[0]).toMatch(/^https:\/\/[^/]+\/phobos\/og-default\.png$/);
  });

  it("uses a glossary term's blurb for its share description and exposes a site default", async () => {
    const glossaryMetadata = await generateGlossaryMetadata({
      params: Promise.resolve({ slug: "wrc-plus" }),
    });
    const glossaryOpenGraph = glossaryMetadata.openGraph as { description?: string };

    expect(glossaryOpenGraph.description).toContain("聯盟平均");
    expect(siteOpenGraph.images[0]).toMatch(/^https:\/\/[^/]+\/phobos\/og-default\.png$/);
  });
});

describe("canonical URLs", () => {
  it("sets an absolute canonical (with the /phobos prefix) on every public page", async () => {
    const home = await import("./page.tsx");
    const players = await import("./players/page.tsx");
    const glossary = await import("./glossary/page.tsx");
    const player = await generatePlayerMetadata({
      params: Promise.resolve({ id: String(TRACKED_ID) }),
    });
    const term = await generateGlossaryMetadata({
      params: Promise.resolve({ slug: "wrc-plus" }),
    });

    expect(home.metadata.alternates?.canonical).toMatch(/^https:\/\/[^/]+\/phobos$/);
    expect(players.metadata.alternates?.canonical).toMatch(/^https:\/\/[^/]+\/phobos\/players$/);
    expect(glossary.metadata.alternates?.canonical).toMatch(/^https:\/\/[^/]+\/phobos\/glossary$/);
    expect(player.alternates?.canonical).toMatch(new RegExp(`^https://[^/]+/phobos/players/${TRACKED_ID}$`));
    expect(term.alternates?.canonical).toMatch(/^https:\/\/[^/]+\/phobos\/glossary\/wrc-plus$/);
  });
});
