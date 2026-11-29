import { Prisma } from '../../../generated/prisma/client';

type Db = { $queryRaw: (query: Prisma.Sql) => Promise<unknown> };
interface Access { highlightCount: number; id: string; registrationOpen: boolean; fullyFree: boolean; hasResultAccess: boolean }

export async function loadTryoutAccess(db: Db, ids: string[], userId?: string) {
  if (!ids.length) return new Map<string, Access>();
  const rows = await db.$queryRaw(Prisma.sql`
    SELECT t.id, (s.state->>'registrationOpen')::boolean AS "registrationOpen",
      (s.state->>'fullyFree')::boolean AS "fullyFree",
      (s.state->>'leaderboardHighlightCount')::integer AS "highlightCount",
      lifecycle_result_access(t.id,${userId ?? null}) AS "hasResultAccess"
    FROM public."TryOut" t CROSS JOIN LATERAL (SELECT lifecycle_state(t.id) AS state) s
    WHERE t.id IN (${Prisma.join(ids)})`) as Access[] | undefined;
  return new Map((rows ?? []).map(row => [row.id, row]));
}

export async function visibleResultTryoutIds(db: Db, userId: string) {
  const rows = await db.$queryRaw(Prisma.sql`
    SELECT DISTINCT t.id FROM public."TryOut" t JOIN public."TryOutAttempt" a ON a.try_out_id=t.id
    WHERE a."userId"=${userId} AND a.status='FINISHED' AND lifecycle_discussion_access(t.id,${userId})`) as Array<{ id: string }> | undefined;
  return (rows ?? []).map(row => row.id);
}
