import { and, asc, desc, eq, gte } from "drizzle-orm";
import { alias } from "drizzle-orm/pg-core";
import { z } from "zod";
import { db as defaultDb } from "../db/client.ts";
import {
  seasonBattingStats,
  seasonPitchingStats,
  teams,
} from "../db/schema/index.ts";
import { teamLevel } from "../db/schema/enums.ts";
import { levelLabel, type TeamLevel } from "./player-status.ts";
import { teamDisplayName } from "./team-map.ts";
import {
  deriveBatting,
  derivePitching,
  sumBatting,
  sumPitching,
  type BattingCounting,
  type PitchingCounting,
} from "./stats.ts";

/** Season stats start at 2020 (spec-01 A.3); guard here, don't trust the ETL. */
const SEASON_FLOOR = 2020;

// Highest → lowest; also the display order within a season.
const LEVEL_ORDER = teamLevel.enumValues;
// "低階（1A 以下）" gets the advisory note (spec-02 §2.3).
const LOW_LEVELS = new Set<string>(["a", "rookie"]);

const TeamRefSchema = z
  .object({ id: z.number().int(), name: z.string(), abbrev: z.string().nullable() })
  .nullable();

const battingCounting = {
  g: z.number().int(), pa: z.number().int(), ab: z.number().int(), h: z.number().int(),
  doubles: z.number().int(), triples: z.number().int(), hr: z.number().int(),
  rbi: z.number().int(), r: z.number().int(), sb: z.number().int(), cs: z.number().int(),
  bb: z.number().int(), so: z.number().int(), hbp: z.number().int(), sf: z.number().int(),
};
const battingRates = {
  avg: z.number().nullable(), obp: z.number().nullable(), slg: z.number().nullable(),
  ops: z.number().nullable(), iso: z.number().nullable(), bbPct: z.number().nullable(),
  kPct: z.number().nullable(), babip: z.number().nullable(),
};
// Stored advanced (StatsAPI sabermetrics, MLB-only best-effort); can't be
// recomputed from counting, so a multi-team level total leaves them null.
const battingAdvanced = {
  woba: z.number().nullable(), wrcPlus: z.number().nullable(), war: z.number().nullable(),
};
const BattingLineSchema = z.object({
  team: TeamRefSchema, ...battingCounting, ...battingRates, ...battingAdvanced,
});

const pitchingCounting = {
  g: z.number().int(), gs: z.number().int(), ipOuts: z.number().int(), bf: z.number().int(),
  h: z.number().int(), r: z.number().int(), er: z.number().int(), hr: z.number().int(),
  bb: z.number().int(), so: z.number().int(), w: z.number().int(), l: z.number().int(),
  sv: z.number().int(), hld: z.number().int(),
};
const pitchingRates = {
  era: z.number().nullable(), whip: z.number().nullable(), hr9: z.number().nullable(),
  k9: z.number().nullable(), bb9: z.number().nullable(), kPct: z.number().nullable(),
  bbPct: z.number().nullable(), babip: z.number().nullable(),
};
// Stored advanced: fip/war from sabermetrics, lob_pct self-computed by ETL.
const pitchingAdvanced = {
  fip: z.number().nullable(), lobPct: z.number().nullable(), war: z.number().nullable(),
};
const PitchingLineSchema = z.object({
  team: TeamRefSchema, ...pitchingCounting, ...pitchingRates, ...pitchingAdvanced,
});

const LevelGroupSchema = <T extends z.ZodTypeAny>(line: T) =>
  z.object({
    level: z.enum(teamLevel.enumValues),
    levelLabel: z.string(),
    isLowLevel: z.boolean(),
    rows: z.array(line),
    // Recomputed aggregate across teams in this level; null when a single team.
    total: line.nullable(),
  });

export const SeasonSchema = z.object({
  season: z.number().int(),
  batting: z.array(LevelGroupSchema(BattingLineSchema)),
  pitching: z.array(LevelGroupSchema(PitchingLineSchema)),
});
export type Season = z.infer<typeof SeasonSchema>;

type Team = { id: number; name: string; abbrev: string | null };
// Stored advanced ride alongside the counting stats on per-team rows; a summed
// level total drops them (they don't aggregate), so they're optional here and
// default to null in the line builders.
type BattingAdv = { woba?: number | null; wrcPlus?: number | null; war?: number | null };
type PitchingAdv = { fip?: number | null; lobPct?: number | null; war?: number | null };
type BattingDbRow = BattingCounting &
  BattingAdv & { season: number; level: string; team: Team | null };
type PitchingDbRow = PitchingCounting &
  PitchingAdv & { season: number; level: string; team: Team | null };

function battingLine(c: BattingCounting & BattingAdv, team: Team | null) {
  return {
    team, ...c, ...deriveBatting(c),
    woba: c.woba ?? null, wrcPlus: c.wrcPlus ?? null, war: c.war ?? null,
  };
}
function pitchingLine(c: PitchingCounting & PitchingAdv, team: Team | null) {
  return {
    team, ...c, ...derivePitching(c),
    fip: c.fip ?? null, lobPct: c.lobPct ?? null, war: c.war ?? null,
  };
}

/**
 * Group rows into ordered {level → per-team rows + recomputed total}. The total
 * is present only when a level spans >1 team (else it'd duplicate the row); it
 * is derived from *summed counting*, never averaged rates (spec-01 C.7).
 */
function groupLevels<C, L>(
  rows: Array<{ level: string; team: Team | null } & C>,
  line: (c: C, team: Team | null) => L,
  sum: (rows: C[]) => C,
) {
  const byLevel = new Map<string, Array<{ team: Team | null } & C>>();
  for (const row of rows) {
    if (!byLevel.has(row.level)) byLevel.set(row.level, []);
    byLevel.get(row.level)!.push(row);
  }
  return LEVEL_ORDER.filter((lv) => byLevel.has(lv)).map((level) => {
    // 同一級別內依隊伍 id 排序（無隊伍者放最後），與輸入順序無關。
    const teamRows = [...byLevel.get(level)!].sort(
      (a, b) => (a.team?.id ?? Number.MAX_SAFE_INTEGER) - (b.team?.id ?? Number.MAX_SAFE_INTEGER),
    );
    return {
      level,
      levelLabel: levelLabel(level as (typeof LEVEL_ORDER)[number]) ?? level,
      isLowLevel: LOW_LEVELS.has(level),
      rows: teamRows.map((r) => line(r as unknown as C, r.team)),
      total: teamRows.length > 1 ? line(sum(teamRows as unknown as C[]), null) : null,
    };
  });
}

/** Pure: assemble season groups (desc) from batting + pitching rows. */
export function buildSeasons(
  batting: BattingDbRow[],
  pitching: PitchingDbRow[],
): Season[] {
  const seasons = [...new Set([...batting, ...pitching].map((r) => r.season))].sort(
    (a, b) => b - a,
  );
  return seasons.map((season) => ({
    season,
    batting: groupLevels(
      batting.filter((r) => r.season === season),
      battingLine,
      sumBatting,
    ),
    pitching: groupLevels(
      pitching.filter((r) => r.season === season),
      pitchingLine,
      sumPitching,
    ),
  }));
}

type TeamCols = {
  teamId: number | null;
  teamNameEn: string | null;
  teamNameZh: string | null;
  teamAbbrev: string | null;
  teamLevel: TeamLevel | null;
  parentNameZh: string | null;
};

/** 季數據表一列跨多層級，所以隊名**保留**層級（「紅襪 3A（Worcester）」）。 */
function teamOf(c: TeamCols): Team | null {
  if (c.teamId === null || c.teamLevel === null) return null;
  return {
    id: c.teamId,
    name: teamDisplayName({
      nameZh: c.teamNameZh,
      nameEn: c.teamNameEn ?? "",
      level: c.teamLevel,
      parentNameZh: c.parentNameZh,
    }),
    abbrev: c.teamAbbrev,
  };
}

/** Load a player's season stats (2020+, per season × level × team) grouped. */
export async function getPlayerSeasons(id: number, db = defaultDb): Promise<Season[]> {
  const b = seasonBattingStats;
  const p = seasonPitchingStats;
  // 小聯盟顯示名要用母隊中文名推導（spec-01 C.2）。
  const parentTeams = alias(teams, "parent_teams");

  const battingRows = await db
    .select({
      season: b.season, level: b.level,
      teamId: b.teamId, teamNameEn: teams.nameEn, teamNameZh: teams.nameZh, teamAbbrev: teams.abbrev,
      teamLevel: teams.level, parentNameZh: parentTeams.nameZh,
      g: b.g, pa: b.pa, ab: b.ab, h: b.h, doubles: b.doubles, triples: b.triples, hr: b.hr,
      rbi: b.rbi, r: b.r, sb: b.sb, cs: b.cs, bb: b.bb, so: b.so, hbp: b.hbp, sf: b.sf,
      woba: b.woba, wrcPlus: b.wrcPlus, war: b.war,
    })
    .from(b)
    .leftJoin(teams, eq(teams.mlbTeamId, b.teamId))
    .leftJoin(parentTeams, eq(parentTeams.mlbTeamId, teams.parentOrgTeamId))
    .where(and(eq(b.playerId, id), gte(b.season, SEASON_FLOOR)))
    // 穩定排序鍵：同季同級別的隊伍順序不依賴 DB 回傳順序（W04 還原後曾變動）。
    .orderBy(desc(b.season), asc(b.teamId));

  const pitchingRows = await db
    .select({
      season: p.season, level: p.level,
      teamId: p.teamId, teamNameEn: teams.nameEn, teamNameZh: teams.nameZh, teamAbbrev: teams.abbrev,
      teamLevel: teams.level, parentNameZh: parentTeams.nameZh,
      g: p.g, gs: p.gs, ipOuts: p.ipOuts, bf: p.bf, h: p.h, r: p.r, er: p.er, hr: p.hr,
      bb: p.bb, so: p.so, w: p.w, l: p.l, sv: p.sv, hld: p.hld,
      fip: p.fip, lobPct: p.lobPct, war: p.war,
    })
    .from(p)
    .leftJoin(teams, eq(teams.mlbTeamId, p.teamId))
    .leftJoin(parentTeams, eq(parentTeams.mlbTeamId, teams.parentOrgTeamId))
    .where(and(eq(p.playerId, id), gte(p.season, SEASON_FLOOR)))
    .orderBy(desc(p.season), asc(p.teamId));

  const batting: BattingDbRow[] = battingRows.map(
    ({ teamId, teamNameEn, teamNameZh, teamAbbrev, teamLevel, parentNameZh, ...c }) => ({
      ...c,
      team: teamOf({ teamId, teamNameEn, teamNameZh, teamAbbrev, teamLevel, parentNameZh }),
    }),
  );
  const pitching: PitchingDbRow[] = pitchingRows.map(
    ({ teamId, teamNameEn, teamNameZh, teamAbbrev, teamLevel, parentNameZh, ...c }) => ({
      ...c,
      team: teamOf({ teamId, teamNameEn, teamNameZh, teamAbbrev, teamLevel, parentNameZh }),
    }),
  );

  return z.array(SeasonSchema).parse(buildSeasons(batting, pitching));
}
