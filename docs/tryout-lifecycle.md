# Tryout lifecycle, results and prizes

Applies to the Main DB (shared by `jitu-backend`, `jitu-frontend`, `team-backend`, `team-frontend`). All business rules live in PostgreSQL `lifecycle_*`, `prize_*`, `growth_*` and `notify_user` functions; Nest and Next are thin adapters. All times are `timestamptz`; schedule defaults use Asia/Jakarta.

## Lifecycle

| Phase | Behavior |
|---|---|
| Published | Tryout is in the public catalog (`isPublic` + `curation_status='PUBLISHED'`). Publication, registration, exam and results are independent. |
| H-2 (default 08:00 WIB, two days before the exam start date) | Instagram campaign goes live. Admin confirms it manually, then explicitly opens registration. |
| H-1 | Reminder and participant verification (manual queue). |
| H-0 .. exam end | Exam period. |
| H+1 (default 08:00 WIB, day after the exam end date) | Admin publishes results: final IRT scores, ranking snapshot, discussions per entitlement, prize winners and claim availability, all in one transaction. |

Defaults are computed from `TryOut.scheduledStart/scheduledEnd`; `registrationOpensAt`, `registrationClosesAt` and `resultReleaseAt` can be overridden in Team Dashboard.

Registration opens only when **all** hold: tryout published; opening time reached; exam not ended; at least one method enabled; and, if Free Registration is enabled, a valid Instagram campaign URL **and** admin confirmation that the post is live; then an admin presses Open. Free, Coin and Premium share that single gate (`lifecycle_assert_registration_open`). Already-registered participants are never locked out when registration closes.

Results are never provisional: for managed tryouts nothing (score, rank, leaderboard, discussions, prize claims) is available until `lifecycle_publish_results`. The ranking is deterministic (score desc, earlier finish, attempt id), excludes sandbox/banned users and attempts finished after the exam end, and is frozen in `TryoutFinalRanking`.

### Backward compatibility

The migration creates a `TryoutLifecycle` row with `managed=false` for every existing tryout: registration stays open until the exam ends and results release at `scheduledEnd` exactly as before. An administrator can switch a tryout to managed ("Aktifkan siklus terkelola", one way). Tryouts created after the migration are managed by default (registration closed until opened).

## Registration methods and entitlements

| Method | Rules |
|---|---|
| Free | Instagram checklist + username, manual verification (`PENDING_VERIFICATION` → `APPROVED`/`REJECTED`). No access until approved. Score, rank and leaderboard only. |
| Coin | Existing atomic coin deduction (user row lock, one `UnlockedSolution`). Immediate registration. Discussions unlocked. |
| Premium | Active `isPremium` entitlement, no deduction. Immediate registration. Discussions per existing premium rules. |

`TryoutRegistration` stores the original method (never rewritten); `TryoutRegistrationEvent` keeps entitlement history (e.g. a Free participant who later unlocks discussions). Fully free tryouts (`solutionPrice = 0` or the `fullyFree` flag) give every registered participant the discussions. Discussion access is enforced server-side in `getSubtestQuestions` / `lifecycle_discussion_access`.

Free Registration v2 requires only follow/like+tag/story checklist items (each configurable per tryout in `growthConfig.items`) and the Instagram username. WhatsApp/email/school and community membership are no longer collected or required; old `contactDetails` snapshots are preserved untouched. The community invitation URL is per tryout (`TryoutLifecycle.communityUrl`), falling back to the shared default (`TryoutGrowthSettings`).

## Prizes

Configured per tryout in `TryoutLifecycle` (enabled, winner count default 10, type, claim open) and `TryoutPrizeTier` (amount per rank). Publishing validates that every rank 1..N has an amount and snapshots winners into `TryoutPrizeClaim` (`UNCLAIMED`) with the amount from the tier; the participant can never submit an amount or rank.

Statuses: `UNCLAIMED` → `PENDING_TRANSFER` (claim; stores claim time and a deadline of 15 business days in Asia/Jakarta, excluding weekends and `PublicHoliday` rows) → `TRANSFERRED` or `TRANSFER_FAILED`. A failed claim returns to `PENDING_TRANSFER` only after an admin allows correction and the participant resubmits (deadline restarts from resubmission). The system never executes transfers; an authorized admin records them (amount, date, reference, optional receipt URL, admin id). Every transition is optimistic-version checked, audited in `TryoutPrizeClaimHistory` (account numbers are never stored in history) and notifies the participant once (`UserNotification.dedupeKey`).

Account numbers are returned to the owner masked (`08******7890`), shown in full only to `SYSTEM_OWNER`/`SYSTEM_ADMIN` in the Team prize tracker, and never appear in leaderboard endpoints.

## Endpoints

Student (Next `/api/proxy` is the browser path; Nest mirrors it):
`GET /tryout/:id/growth`, `POST /tryout/:id/register`, `GET /tryout/:id/leaderboard`, `GET /tryout/:id/results-state`, `POST /tryout/:id/prize/claim`, `POST /tryout/:id/lifecycle/events`, `GET /notifications`, `POST /notifications/read`.

Team (`SYSTEM_OWNER`/`SYSTEM_ADMIN` only, fresh membership check):
`GET|PATCH /team/control-center/tryouts/:id/lifecycle`, `POST .../lifecycle/campaign-confirmation`, `.../registration/open|close`, `.../results/publish`, `GET .../lifecycle/audit|analytics`, `GET /team/control-center/prizes[/summary|/holidays|/:claimId]`, `POST .../prizes/:claimId/transferred|failed|request-correction`, `POST|DELETE .../prizes/holidays`.

## Analytics

Server events in `TryoutGrowthEvent`: `registration_opened`, `free_registration_submitted/approved/rejected`, `coin_registration_completed`, `premium_registration_completed`, `tryout_started/completed` (DB trigger on `TryOutAttempt.status`), `results_published`, `prize_claim_completed`, `prize_transferred`, `prize_transfer_failed`. Client events: `registration_method_selected`, `social_engagement_*`, `community_invitation_*`, `results_viewed`, `discussion_opened`, `prize_claim_started`. `lifecycle_analytics(tryout)` returns registrations by method, participation/completion, prize claim conversion and overdue count; `growth_analytics` keeps verification turnaround and community CTR. Average transfer turnaround is `claims.transfer_turnaround` (seconds) and per-event metadata.

## Migrations and rollout

Apply in order, before deploying the new applications:

1. `20261129000100_tryout_lifecycle` – tables, event vocabulary, lifecycle/prize/notification functions, backfill (all existing tryouts `managed=false`; registration methods inferred from existing attempts/unlocks), RLS and privilege revokes.
2. `20261129000200_free_registration_v2` – Free Registration v2 functions, per-tryout community fallback.

The deployed database has no Prisma migration baseline: apply these as reviewed SQL (`psql -f` / Supabase SQL editor), never `prisma migrate reset/deploy`. Both are additive; rolling back means redeploying the previous applications and leaving the tables unused (old functions are replaced, so restore them from `20261128000700` if a full revert is needed).

## Tests

`npm run test:growth` in `jitu-backend` (needs localhost PostgreSQL via `GROWTH_TEST_DATABASE_URL`): registration gate, method synchronization, H-2/H+1 defaults, deterministic ranking, prize claims, business-day deadlines, payout confirmation/failure, notifications, privileges. `npm run test:lifecycle` in `team-backend`: authorization, identity, ordering, DTO validation. `node --test tests/growth-ui.test.cjs tests/prize-ui.test.cjs` in `jitu-frontend`.
