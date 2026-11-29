import { Body, Controller, Get, Param, Post, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../../guards/auth.guard';
import { Session, type UserSession } from '../../decorators/session.decorator';
import { PrismaService } from '../../prisma.service';
import { Prisma } from '../../../generated/prisma/client';
import { growthQuery } from '../tryout/growth-registration';
import { resolveTryoutAccess } from '../tryout/tryout-curation.helper';
import { LifecycleEventDto, NotificationReadDto, PrizeClaimDto } from './dto/lifecycle.dto';

/** Participant-facing lifecycle endpoints. All rules live in PostgreSQL lifecycle_* / prize_* functions. */
@Controller()
@UseGuards(AuthGuard)
export class LifecycleController {
  constructor(private readonly db: PrismaService) {}

  /** Own result/entitlement/prize state. Never exposes other users' e-wallet data. */
  @Get('tryout/:id/results-state')
  async resultsState(@Param('id') id: string, @Session() session: UserSession) {
    await resolveTryoutAccess(this.db, id, session.user.id);
    const userId = session.user.id;
    const rows = await growthQuery<{ state: Record<string, unknown> }>(this.db, Prisma.sql`
      SELECT jsonb_build_object(
        'lifecycle', lifecycle_state(${id}),
        'registrationMethod', (SELECT method FROM "TryoutRegistration" WHERE "tryoutId"=${id} AND "userId"=${userId}),
        'discussionAccess', lifecycle_discussion_access(${id}, ${userId}),
        'me', (SELECT jsonb_build_object('rank', r.rank, 'score', r.score, 'total', (SELECT count(*) FROM lifecycle_ranking(${id})))
               FROM lifecycle_ranking(${id}) r WHERE r.user_id=${userId} AND lifecycle_discussion_access(${id},${userId})),
        'prize', CASE WHEN lifecycle_discussion_access(${id},${userId}) THEN prize_claim_state(${id}, ${userId}) ELSE NULL END) AS state`);
    const state = rows[0].state as { lifecycle?: Record<string, unknown> };
    // Administrative lifecycle details are not for participants.
    const lc = state.lifecycle ?? {};
    return { ...state, lifecycle: {
      resultsAvailable: lc.resultsAvailable, resultReleaseAt: lc.resultReleaseAt, fullyFree: lc.fullyFree,
      prize: { enabled: (lc.prize as { enabled?: boolean })?.enabled, winnerCount: (lc.prize as { winnerCount?: number })?.winnerCount,
        type: (lc.prize as { type?: string })?.type },
    } };
  }

  @Post('tryout/:id/prize/claim')
  async claim(@Param('id') id: string, @Session() session: UserSession, @Body() body: PrizeClaimDto) {
    return (await growthQuery<{ claim: unknown }>(this.db, Prisma.sql`
      SELECT prize_claim_submit(${id}, ${session.user.id}, ${JSON.stringify(body)}::jsonb) AS claim`))[0].claim;
  }

  @Post('tryout/:id/lifecycle/events')
  async event(@Param('id') id: string, @Session() session: UserSession, @Body() body: LifecycleEventDto) {
    await resolveTryoutAccess(this.db, id, session.user.id);
    await growthQuery(this.db, Prisma.sql`SELECT growth_client_event(${id},${session.user.id},${JSON.stringify(body)}::jsonb)`);
    return { ok: true };
  }

  @Get('notifications')
  async notifications(@Session() session: UserSession) {
    const items = await growthQuery(this.db, Prisma.sql`
      SELECT id,type,title,message,href,"readAt","createdAt" FROM "UserNotification"
      WHERE "userId"=${session.user.id} ORDER BY "createdAt" DESC,id LIMIT 50`);
    const unread = await growthQuery<{ n: number }>(this.db, Prisma.sql`
      SELECT count(*)::int AS n FROM "UserNotification" WHERE "userId"=${session.user.id} AND "readAt" IS NULL`);
    return { items, unread: unread[0]?.n ?? 0 };
  }

  @Post('notifications/read')
  async read(@Session() session: UserSession, @Body() body: NotificationReadDto) {
    const ids = body.ids?.length ? body.ids.slice(0, 100) : null;
    await growthQuery(this.db, Prisma.sql`
      UPDATE "UserNotification" SET "readAt"=CURRENT_TIMESTAMP
      WHERE "userId"=${session.user.id} AND "readAt" IS NULL AND (${ids}::text[] IS NULL OR id = ANY(${ids}::text[]))
      RETURNING id`);
    return { ok: true };
  }
}
