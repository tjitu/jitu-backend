# Tryout lifecycle, results and prizes

Applies to the Main DB (shared by `jitu-backend`, `jitu-frontend`, `team-backend`, `team-frontend`). All business rules live in PostgreSQL `lifecycle_*`, `prize_*`, `growth_*` and `notify_user` functions; Nest and Next are thin adapters. All times are `timestamptz`; schedule defaults use Asia/Jakarta.

## Lifecycle

| Phase | Behavior |
|---|---|
| Published, before exam start or without an Instagram campaign URL | Public catalog remains visible. Cards say **Lihat Tryout**; details say **Periode Pendaftaran belum Dimulai**. Every registration method is blocked server-side. |
| Exam start through exam end | Registration opens automatically when the tryout is public/published and a valid Instagram campaign URL exists. No campaign confirmation or Open button is required. An explicit admin closure and disabled registration methods still apply. |
| Participant finishes before exam end | Only Benar, Salah and Kosong, including per-subtest counts. No IRT, ranking, question review or discussions. |
| Exam period ended | Full results open automatically according to entitlement. New registration closes. |
| Admin publishes prizes | Existing readiness checks, deterministic ranking snapshot, prize winners and claim availability remain transactional. Publication is independent from participant result access. |

All schedule instants use UTC storage and Asia/Jakarta presentation. The effective registration opening is `scheduledStart`; earlier H-2 defaults and `registrationOpensAt` overrides no longer open registration early. `registrationClosesAt` can still close it earlier. Removing a campaign URL blocks new registrations immediately; existing registered attempts retain access.

## Registration methods and entitlements

| Participant access | After exam end |
|---|---|
| Free registration, positive solution price, no unlock or active Premium Pass | Benar/Salah/Kosong only, with a coin upgrade and Shop CTA. |
| Coin registration or later solution purchase | Full results, IRT, ranking and discussions. |
| Active Premium Pass | Included full results according to the existing premium rules. |
| Solution price zero or fully-free configuration | Full results for both free and premium participants. |

Free registration still uses the configurable Instagram checklist and username with manual approval when enabled. No contact details or community membership are required. Community invitations remain optional.

A participant who registered free can buy coins in Shop, return to the original tryout and explicitly confirm the displayed solution price. `lifecycle_unlock_solution` locks the user and price, checks registration and the confirmed price, deducts coins, creates one unlock and records one entitlement event in a single transaction. Concurrent retries cannot charge twice. The original `TryoutRegistration.method` remains FREE; `TryoutRegistrationEvent` records the later entitlement. Registration closure does not block this purchase. Fully-free and active-premium access never deduct coins.

Cards/details use shared access queries in both adapters. Scores also respect the same gate in dashboard statistics, history, profile, exam finish responses, leaderboard and results-state. Counts remain visible independently of the full-result entitlement.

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
3. `20261129000300_campaign_result_access` - automatic campaign/schedule registration, period-end result release, entitlements and atomic upgrades.

The deployed database has no Prisma migration baseline: apply these as reviewed SQL (`psql -f` / Supabase SQL editor), never `prisma migrate reset/deploy`. Both are additive; rolling back means redeploying the previous applications and leaving the tables unused (old functions are replaced, so restore them from `20261128000700` if a full revert is needed).

## Tests

`npm run test:growth` in `jitu-backend` (needs localhost PostgreSQL via `GROWTH_TEST_DATABASE_URL`): registration gate, method synchronization, exam-start defaults and period-end access, deterministic ranking, prize claims, business-day deadlines, payout confirmation/failure, notifications, privileges. `npm run test:lifecycle` in `team-backend`: authorization, identity, ordering, DTO validation. `node --test tests/growth-ui.test.cjs tests/prize-ui.test.cjs` in `jitu-frontend`.

Apply `20261129000300_campaign_result_access/migration.sql` to Main DB before deploying these application changes. Existing deployments use reviewed SQL (no Prisma baseline); this migration is transactional and replaces shared functions without resetting data. Both student repositories must deploy together.

## Leaderboard highlights

Apply transactional `20261130000100_leaderboard_highlight/migration.sql` to Main DB before deploying the four applications. It adds `TryoutLifecycle.leaderboardHighlightCount` (0-100, default 10); existing rows inherit `prizeWinnerCount`. Shared `lifecycle_state`/`lifecycle_update` expose, validate and audit the independent setting. Highlight updates remain possible after final publication and do not change final rankings, prize tiers or claims. Student leaderboard adapters return `highlightCount`; search/filter display never promotes a lower national rank into the highlighted group. Run `node --test test/leaderboard-highlight.test.cjs` and frontend `npm run test:leaderboard`.
