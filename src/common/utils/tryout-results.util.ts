import { Prisma } from '../../../generated/prisma/client';

/** Legacy rule: results are released at the scheduled end; an unset date stays unavailable. */
export function areTryoutResultsAvailable(scheduledEnd: Date | null | undefined, now = new Date()): boolean {
  return scheduledEnd != null && scheduledEnd.getTime() <= now.getTime();
}

type RawDb = { $queryRaw: (query: Prisma.Sql) => Promise<unknown> };
interface TryoutEndRef { id: string; scheduledEnd?: Date | null }

/**
 * Lifecycle-aware result availability. Managed tryouts release results only after an administrator
 * publishes them (H+1); legacy tryouts keep the scheduledEnd rule. Falls back to the legacy rule if the
 * lifecycle migration is not applied yet or the lookup fails, so existing behaviour never regresses.
 */
export async function loadResultsAvailability(db: RawDb, tryouts: TryoutEndRef[]): Promise<Map<string, boolean>> {
  const out = new Map<string, boolean>();
  const unique = Array.from(new Map(tryouts.filter((t) => t?.id).map((t) => [t.id, t])).values());
  if (unique.length === 0) return out;
  for (const t of unique) out.set(t.id, areTryoutResultsAvailable(t.scheduledEnd ?? null));
  try {
    const rows = (await db.$queryRaw(
      Prisma.sql`SELECT id, lifecycle_results_available(id) AS available FROM public."TryOut" WHERE id IN (${Prisma.join(unique.map((t) => t.id))})`,
    )) as Array<{ id: string; available: boolean }> | undefined;
    for (const row of rows ?? []) if (typeof row?.available === 'boolean') out.set(row.id, row.available);
  } catch {
    /* lifecycle functions unavailable: keep legacy rule */
  }
  return out;
}

export async function isTryoutResultsAvailable(db: RawDb, tryout: TryoutEndRef): Promise<boolean> {
  if (!tryout.id) return areTryoutResultsAvailable(tryout.scheduledEnd ?? null);
  return (await loadResultsAvailability(db, [tryout])).get(tryout.id) ?? false;
}

/** True when the tryout is configured as entirely free (price 0 or the explicit fully-free flag). */
export async function isFullyFreeTryout(db: RawDb, tryoutId: string): Promise<boolean> {
  try {
    const rows = (await db.$queryRaw(
      Prisma.sql`SELECT (COALESCE(t."solutionPrice",0)<=0 OR COALESCE(l."fullyFree",false)) AS fully
        FROM public."TryOut" t LEFT JOIN public."TryoutLifecycle" l ON l."tryoutId"=t.id WHERE t.id=${tryoutId}`,
    )) as Array<{ fully: boolean }> | undefined;
    return Boolean(rows?.[0]?.fully);
  } catch {
    return false;
  }
}
