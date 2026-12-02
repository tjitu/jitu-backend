# JITU BACKEND REPOSITORY MAP

> Quick reference for LLM agents. Consult before reading backend modules. This file is mutable — update it when adding modules or changing architecture.

---

## 1. Directory Structure

```
jitu-backend/
├── src/
│   ├── main.ts           # NestJS bootstrap, CORS, global validation pipe, port 3000
│   ├── app.module.ts     # Root module registering all domain modules
│   ├── health.controller.ts # Health check endpoints
│   ├── prisma.module.ts / prisma.service.ts # Prisma 7 global DB service
│   ├── lib/              # Core libraries (Better Auth server config, helpers)
│   ├── modules/          # Domain-driven NestJS modules
│   │   ├── auth/         # Better Auth & Firebase session/auth endpoints
│   │   ├── tryout/       # Tryout catalog, registration, subtests, leaderboards
│   │   ├── exam/         # Active exam sessions, answers, submissions
│   │   ├── irt/          # 3PL EAP IRT engine, item calibration & UTBK scaled scoring
│   │   ├── history/      # Student attempt history & score review
│   │   ├── daily/        # Daily practice drills & streak tracking
│   │   ├── dashboard/    # Student dashboard aggregations
│   │   ├── profile/      # Student profiles & PTN/jurusan targets
│   │   ├── referral/     # Referral codes & rewards
│   │   ├── shop/         # Coin packages, Midtrans checkout, payment webhooks & orders
│   │   ├── articles/     # Blog/article content endpoints
│   │   └── admin/        # Admin operations (tryouts, questions, users, packages, payments)
│   └── common/           # Guards, interceptors, decorators, filters
├── prisma/
│   └── schema.prisma     # Database schema (Supabase PostgreSQL)
├── generated/
│   └── prisma/           # Generated Prisma 7 Client
├── AGENTS.md             # NestJS module/DTO/anti-pattern conventions
└── docs/
    └── production-vercel.md
```

---

## 2. Key Architecture Patterns

* **Affiliate finance**: `prisma/affiliate.prisma` contains Main DB profiles, terms, quotas, boost activations, agreements, acceptance snapshots, checkout snapshots, journal, payouts and audit. `prisma.config.ts` loads the `prisma/` schema directory.
* **Shared affiliate pricing**: additive `20261127*` migrations define `affiliate_quote`, `affiliate_rates`, atomic activation/allocation, immutable payment attribution, confirmation triggers and cumulative refund adjustments. Nest and student Next checkout use the same database rules.
* **Gateway adapter**: `modules/shop/services/affiliate-pricing.service.ts` validates affiliate quotes and verified refunds; `affiliate-midtrans-expiry.ts` derives gateway expiry from checkout timing. `docs/affiliate-program.md` is the migration/release runbook; `test/affiliate-*.test.cjs` covers PostgreSQL rules and races.

* **ORM**: Prisma 7 with custom output path at `generated/prisma`. Use `PrismaService` injection.
* **Database**: PostgreSQL hosted on Supabase (`DATABASE_URL` pooler).
* **Payment Webhooks**: Midtrans notifications handled inside `shop/` with signature validation.
* **Retired Premium Pass**: Shop catalog excludes Pass packages. `ShopPackageGuard` rejects retired or inactive packages on both purchase routes and voucher validation; existing payment reconciliation and tryout entitlements remain intact. Guard regression tests use `npm test -- --runInBand shop-package.guard.spec.ts`.

* **Registration growth**: `prisma/growth.prisma` and four `20261128*` migrations own private verification/history/events and shared atomic PostgreSQL rules. `src/modules/tryout/tryout-growth.controller.ts`, `growth-registration.ts` and DTOs serve authenticated registration/state/telemetry; exam start/questions enforce approval. See `docs/registration-growth.md` and `npm run test:growth`.

* Free registration now collects WhatsApp/contact email/school first; blank campaign requires follow + community, campaign mode retains follow + campaign tasks. One mutable Main DB `TryoutGrowthSettings` destination is edited through Team `tryout-growth/settings`; contact snapshots and independent community review preserve privacy/audit. See `docs/registration-growth.md`.

* **Tryout lifecycle & prizes**: migrations `20261129000100_tryout_lifecycle` and `20261129000200_free_registration_v2` add `TryoutLifecycle`, `TryoutPrizeTier`, `TryoutRegistration`, `TryoutFinalRanking`, `TryoutPrizeClaim`(+history), `UserNotification` and the `lifecycle_*` / `prize_*` SQL functions (all rules live in SQL). `src/modules/lifecycle/` serves results-state, prize claim and notifications; `common/utils/tryout-results.util.ts` is the lifecycle-aware result gate. See `docs/tryout-lifecycle.md`.

* **Tryout access**: `20261129000300_campaign_result_access` opens registration automatically at the public exam start only with a valid campaign URL. `tryout-access.ts` shares registration/entitlement queries. Finished attempts always retain Benar/Salah/Kosong; scores, ranking and review require period end plus a free/included/purchased entitlement. Next and Nest share atomic `lifecycle_unlock_solution`, preserving the original registration method.

* **Leaderboard highlights**: `20261130000100_leaderboard_highlight` adds independent per-tryout `leaderboardHighlightCount` (0-100, default 10; existing tryouts inherit their configured winner count). Lifecycle updates validate/revision-check/audit the value even after result publication. Nest/Next leaderboard responses expose `highlightCount` without requiring prizes.

* **Campaign repost requirement**: Main DB `20261130000200` through `20261130000400` replace Story/mention requirements with canonical `repost` attestations and independent Like/Repost administrator checks. Apply the three SQL files in one transaction. Pending legacy Story claims/checks are reset for repost and audited; approved attempts/history remain intact. `test/campaign-repost.test.cjs` verifies the transition.
