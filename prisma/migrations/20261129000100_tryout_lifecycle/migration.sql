-- Tryout lifecycle, registration methods, final rankings, prizes and notifications.
-- Additive only: no existing table/function is dropped. Run after 20261128000700.
-- All timestamps are timestamptz; schedule defaults are computed in Asia/Jakarta.

-- Extend the analytics event vocabulary (additive: all previous event names remain valid).
ALTER TABLE "TryoutGrowthEvent" DROP CONSTRAINT IF EXISTS "TryoutGrowthEvent_event_check";
ALTER TABLE "TryoutGrowthEvent" ADD CONSTRAINT "TryoutGrowthEvent_event_check" CHECK (event IN (
 'registration_button_clicked','social_engagement_modal_viewed','social_engagement_link_clicked','social_engagement_modal_abandoned',
 'registration_submitted','registration_approved','registration_rejected','registration_resubmitted',
 'community_invitation_clicked','community_invitation_viewed',
 'registration_opened','registration_method_selected','free_registration_submitted','free_registration_approved','free_registration_rejected',
 'coin_registration_completed','premium_registration_completed','tryout_started','tryout_completed','results_published','results_viewed',
 'discussion_opened','prize_claim_started','prize_claim_completed','prize_transferred','prize_transfer_failed'));

CREATE TABLE "TryoutLifecycle" (
 "tryoutId" text PRIMARY KEY REFERENCES "TryOut"(id) ON DELETE CASCADE,
 managed boolean NOT NULL DEFAULT true,
 "freeEnabled" boolean NOT NULL DEFAULT true,
 "coinEnabled" boolean NOT NULL DEFAULT true,
 "premiumEnabled" boolean NOT NULL DEFAULT true,
 "fullyFree" boolean NOT NULL DEFAULT false,
 "registrationState" text NOT NULL DEFAULT 'CLOSED' CHECK ("registrationState" IN ('CLOSED','OPEN')),
 "registrationOpensAt" timestamptz,
 "registrationClosesAt" timestamptz,
 "resultReleaseAt" timestamptz,
 "campaignPublishedAt" timestamptz,
 "campaignPublishedBy" text,
 "registrationOpenedAt" timestamptz,
 "registrationOpenedBy" text,
 "registrationClosedAt" timestamptz,
 "registrationClosedBy" text,
 "communityUrl" text,
 "prizeEnabled" boolean NOT NULL DEFAULT false,
 "prizeWinnerCount" integer NOT NULL DEFAULT 10 CHECK ("prizeWinnerCount" BETWEEN 1 AND 100),
 "prizeType" text NOT NULL DEFAULT 'Saldo E-Wallet',
 "prizeInfo" text,
 "prizeClaimOpen" boolean NOT NULL DEFAULT true,
 "resultsPublishedAt" timestamptz,
 "resultsPublishedBy" text,
 version integer NOT NULL DEFAULT 1,
 "updatedBy" text,
 "updatedAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE "TryoutPrizeTier" (
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE CASCADE,
 rank integer NOT NULL CHECK (rank BETWEEN 1 AND 100),
 amount bigint NOT NULL CHECK (amount > 0),
 PRIMARY KEY ("tryoutId", rank)
);

CREATE TABLE "TryoutLifecycleAudit" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE CASCADE,
 "actorId" text NOT NULL,
 action text NOT NULL,
 before jsonb,
 after jsonb,
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX lifecycle_audit_idx ON "TryoutLifecycleAudit"("tryoutId","createdAt");

CREATE TABLE "TryoutRegistration" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE CASCADE,
 "userId" text NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
 method text NOT NULL CHECK (method IN ('FREE','COIN','PREMIUM')),
 "coinAmount" integer NOT NULL DEFAULT 0,
 "registeredAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE ("tryoutId","userId")
);
CREATE INDEX registration_method_idx ON "TryoutRegistration"("tryoutId", method);

CREATE TABLE "TryoutRegistrationEvent" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE CASCADE,
 "userId" text NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
 type text NOT NULL,
 method text,
 detail jsonb NOT NULL DEFAULT '{}',
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX registration_event_idx ON "TryoutRegistrationEvent"("tryoutId","userId","createdAt");

CREATE TABLE "PublicHoliday" (
 date date PRIMARY KEY,
 name text NOT NULL
);

CREATE TABLE "TryoutFinalRanking" (
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE CASCADE,
 "userId" text NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
 rank integer NOT NULL,
 score double precision NOT NULL,
 "finishedAt" timestamptz,
 method text NOT NULL DEFAULT 'FREE',
 "publishedAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY ("tryoutId","userId"),
 UNIQUE ("tryoutId", rank)
);

CREATE TABLE "TryoutPrizeClaim" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "tryoutId" text NOT NULL REFERENCES "TryOut"(id) ON DELETE RESTRICT,
 "userId" text NOT NULL,
 rank integer NOT NULL,
 "prizeAmount" bigint NOT NULL CHECK ("prizeAmount" > 0),
 status text NOT NULL DEFAULT 'UNCLAIMED' CHECK (status IN ('UNCLAIMED','PENDING_TRANSFER','TRANSFERRED','TRANSFER_FAILED')),
 provider text CHECK (provider IN ('GOPAY','OVO','DANA')),
 "accountNumber" text,
 "accountHolderName" text,
 "claimedAt" timestamptz,
 "lastSubmittedAt" timestamptz,
 "transferDeadline" timestamptz,
 "transferredAt" timestamptz,
 "transferredAmount" bigint,
 "transactionReference" text,
 "receiptUrl" text,
 "transferredBy" text,
 "transferCompletedAt" timestamptz,
 "failureReason" text,
 "failedAt" timestamptz,
 "correctionRequested" boolean NOT NULL DEFAULT false,
 "requestKey" text,
 version integer NOT NULL DEFAULT 1,
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "updatedAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE ("tryoutId","userId"),
 UNIQUE ("tryoutId", rank)
);
CREATE INDEX prize_claim_status_idx ON "TryoutPrizeClaim"(status, "transferDeadline");

CREATE TABLE "TryoutPrizeClaimHistory" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "claimId" text NOT NULL REFERENCES "TryoutPrizeClaim"(id) ON DELETE CASCADE,
 "tryoutId" text NOT NULL,
 action text NOT NULL,
 "actorId" text NOT NULL,
 before jsonb,
 after jsonb NOT NULL,
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX prize_history_idx ON "TryoutPrizeClaimHistory"("claimId","createdAt");

CREATE TABLE "UserNotification" (
 id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
 "userId" text NOT NULL REFERENCES "user"(id) ON DELETE CASCADE,
 type text NOT NULL,
 title text NOT NULL,
 message text NOT NULL,
 href text,
 "dedupeKey" text NOT NULL UNIQUE,
 "readAt" timestamptz,
 "createdAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX user_notification_idx ON "UserNotification"("userId","createdAt" DESC);

-- ---------------------------------------------------------------- helpers
CREATE FUNCTION lifecycle_default_opens(p_start timestamp) RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
 -- H-2 at 08:00 WIB, counted from the exam start date (Asia/Jakarta).
 SELECT CASE WHEN p_start IS NULL THEN NULL ELSE
  ((((p_start AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Jakarta')::date - 2)::timestamp + interval '8 hours') AT TIME ZONE 'Asia/Jakarta' END;
$$;

CREATE FUNCTION lifecycle_default_release(p_end timestamp) RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
 -- H+1 at 08:00 WIB, counted from the exam end date (Asia/Jakarta).
 SELECT CASE WHEN p_end IS NULL THEN NULL ELSE
  ((((p_end AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Jakarta')::date + 1)::timestamp + interval '8 hours') AT TIME ZONE 'Asia/Jakarta' END;
$$;

CREATE FUNCTION notify_user(p_user text,p_type text,p_title text,p_message text,p_href text,p_dedupe text) RETURNS void LANGUAGE sql AS $$
 INSERT INTO "UserNotification"("userId",type,title,message,href,"dedupeKey")
 VALUES (p_user,p_type,p_title,p_message,p_href,p_dedupe) ON CONFLICT ("dedupeKey") DO NOTHING;
$$;

CREATE FUNCTION prize_add_business_days(p_from timestamptz,p_days integer) RETURNS timestamptz LANGUAGE plpgsql STABLE AS $$
DECLARE d date:=(p_from AT TIME ZONE 'Asia/Jakarta')::date; n integer:=0;
BEGIN
 WHILE n<p_days LOOP
  d:=d+1;
  IF EXTRACT(isodow FROM d)<6 AND NOT EXISTS(SELECT 1 FROM "PublicHoliday" WHERE date=d) THEN n:=n+1; END IF;
 END LOOP;
 -- Deadline is the end (23:59:59.999) of the last business day, Asia/Jakarta.
 RETURN ((d+1)::timestamp AT TIME ZONE 'Asia/Jakarta') - interval '1 millisecond';
END $$;

CREATE FUNCTION lifecycle_row(p_tryout text) RETURNS "TryoutLifecycle" LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; price integer;
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF FOUND THEN RETURN l; END IF;
 SELECT "solutionPrice" INTO price FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 INSERT INTO "TryoutLifecycle"("tryoutId",managed,"coinEnabled","premiumEnabled")
 VALUES (p_tryout,true,price>0,price>0) ON CONFLICT ("tryoutId") DO NOTHING;
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 RETURN l;
END $$;

CREATE FUNCTION lifecycle_prize_json(p_tryout text) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object(
  'tiers',COALESCE((SELECT jsonb_agg(jsonb_build_object('rank',rank,'amount',amount) ORDER BY rank) FROM "TryoutPrizeTier" WHERE "tryoutId"=p_tryout),'[]'),
  'budget',COALESCE((SELECT sum(amount) FROM "TryoutPrizeTier" t JOIN "TryoutLifecycle" l ON l."tryoutId"=t."tryoutId"
     WHERE t."tryoutId"=p_tryout AND t.rank<=l."prizeWinnerCount"),0));
$$;

CREATE FUNCTION lifecycle_state(p_tryout text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t "TryOut"; l "TryoutLifecycle"; opens timestamptz; closes timestamptz; rel timestamptz; price integer; fully boolean;
 open_now boolean; ends timestamptz; starts timestamptz; published boolean; communityUrl text; prize jsonb;
BEGIN
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 l:=lifecycle_row(p_tryout);
 starts:=t."scheduledStart" AT TIME ZONE 'UTC'; ends:=t."scheduledEnd" AT TIME ZONE 'UTC';
 opens:=COALESCE(l."registrationOpensAt",lifecycle_default_opens(t."scheduledStart"));
 closes:=COALESCE(l."registrationClosesAt",ends);
 rel:=COALESCE(l."resultReleaseAt",lifecycle_default_release(t."scheduledEnd"));
 price:=COALESCE(t."solutionPrice",0); fully:=l."fullyFree" OR price<=0;
 open_now:=CASE WHEN NOT l.managed THEN (ends IS NULL OR ends>CURRENT_TIMESTAMP)
  ELSE l."registrationState"='OPEN' AND (opens IS NULL OR CURRENT_TIMESTAMP>=opens) AND (closes IS NULL OR CURRENT_TIMESTAMP<closes) END;
 published:=COALESCE(to_jsonb(t)->>'curation_status','PUBLISHED')='PUBLISHED';
 communityUrl:=COALESCE(NULLIF(l."communityUrl",''),NULLIF(t."growthConfig"->'community'->>'url',''),growth_community_url());
 prize:=lifecycle_prize_json(p_tryout);
 RETURN jsonb_build_object('tryoutId',t.id,'tryoutName',t.title,'managed',l.managed,'published',published,
  'registrationState',l."registrationState",'registrationOpen',open_now,
  'registrationOpensAt',opens,'registrationClosesAt',closes,'registrationOpenedAt',l."registrationOpenedAt",
  'examStart',starts,'examEnd',ends,'resultReleaseAt',rel,
  'campaignPublishedAt',l."campaignPublishedAt",'campaignPublished',l."campaignPublishedAt" IS NOT NULL,
  'methods',jsonb_build_object('free',l."freeEnabled",'coin',l."coinEnabled" AND price>0,'premium',l."premiumEnabled" AND price>0),
  'methodSettings',jsonb_build_object('free',l."freeEnabled",'coin',l."coinEnabled",'premium',l."premiumEnabled"),
  'fullyFree',fully,'fullyFreeFlag',l."fullyFree",'solutionPrice',price,'communityUrl',communityUrl,
  'communityUrlOverride',l."communityUrl",
  'resultsPublished',l."resultsPublishedAt" IS NOT NULL,'resultsPublishedAt',l."resultsPublishedAt",
  'resultsAvailable',CASE WHEN l.managed THEN l."resultsPublishedAt" IS NOT NULL ELSE ends IS NOT NULL AND ends<=CURRENT_TIMESTAMP END,
  'prize',jsonb_build_object('enabled',l."prizeEnabled",'winnerCount',l."prizeWinnerCount",'type',l."prizeType",
    'info',COALESCE(l."prizeInfo",''),'claimOpen',l."prizeClaimOpen")||prize,
  'version',l.version);
END $$;

CREATE FUNCTION lifecycle_results_available(p_tryout text) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE l "TryoutLifecycle"; e timestamp;
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF FOUND AND l.managed THEN RETURN l."resultsPublishedAt" IS NOT NULL; END IF;
 SELECT "scheduledEnd" INTO e FROM "TryOut" WHERE id=p_tryout;
 RETURN e IS NOT NULL AND (e AT TIME ZONE 'UTC')<=CURRENT_TIMESTAMP;
END $$;

CREATE FUNCTION lifecycle_assert_registration_open(p_tryout text,p_user text,p_method text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s jsonb; key text:=lower(CASE p_method WHEN 'FREE' THEN 'free' WHEN 'COIN' THEN 'coin' ELSE 'premium' END);
BEGIN
 IF p_method NOT IN ('FREE','COIN','PREMIUM') THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Metode pendaftaran tidak valid.'; END IF;
 IF EXISTS(SELECT 1 FROM "user" WHERE id=p_user AND COALESCE("isSandbox",false)) THEN RETURN; END IF;
 s:=lifecycle_state(p_tryout);
 IF NOT (s->>'published')::boolean THEN RETURN; END IF; -- preview/QC tryouts follow their own access rules
 IF EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user) THEN RETURN; END IF;
 IF NOT (s->>'registrationOpen')::boolean THEN
  IF s->>'examEnd' IS NOT NULL AND (s->>'examEnd')::timestamptz<=CURRENT_TIMESTAMP THEN
   RAISE EXCEPTION 'GROWTH_CLOSED: Masa pendaftaran tryout sudah berakhir.';
  END IF;
  RAISE EXCEPTION 'GROWTH_CLOSED: Pendaftaran tryout belum dibuka.';
 END IF;
 IF NOT COALESCE((s->'methods'->>key)::boolean,false) THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Metode pendaftaran ini tidak tersedia untuk tryout ini.';
 END IF;
END $$;

CREATE FUNCTION lifecycle_record_registration(p_tryout text,p_user text,p_method text,p_coin integer DEFAULT 0) RETURNS void LANGUAGE plpgsql AS $$
DECLARE inserted integer;
BEGIN
 INSERT INTO "TryoutRegistration"("tryoutId","userId",method,"coinAmount")
 VALUES (p_tryout,p_user,p_method,COALESCE(p_coin,0)) ON CONFLICT ("tryoutId","userId") DO NOTHING;
 GET DIAGNOSTICS inserted=ROW_COUNT;
 IF inserted>0 THEN
  INSERT INTO "TryoutRegistrationEvent"("tryoutId","userId",type,method,detail)
  VALUES (p_tryout,p_user,'REGISTERED',p_method,jsonb_build_object('coinAmount',COALESCE(p_coin,0)));
  IF p_method='COIN' THEN PERFORM growth_server_event(p_tryout,p_user,'coin_registration_completed',NULL,jsonb_build_object('coinAmount',COALESCE(p_coin,0))); END IF;
  IF p_method='PREMIUM' THEN PERFORM growth_server_event(p_tryout,p_user,'premium_registration_completed',NULL,'{}'); END IF;
 END IF;
END $$;

CREATE FUNCTION lifecycle_record_entitlement(p_tryout text,p_user text,p_method text,p_coin integer DEFAULT 0) RETURNS void LANGUAGE sql AS $$
 INSERT INTO "TryoutRegistrationEvent"("tryoutId","userId",type,method,detail)
 VALUES (p_tryout,p_user,'DISCUSSION_UNLOCKED',p_method,jsonb_build_object('coinAmount',COALESCE(p_coin,0)));
$$;

CREATE FUNCTION lifecycle_discussion_access(p_tryout text,p_user text) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE t "TryOut"; l "TryoutLifecycle";
BEGIN
 IF NOT lifecycle_results_available(p_tryout) THEN RETURN false; END IF;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 -- Fully free tryouts: every registered participant gets the included discussions.
 IF COALESCE(t."solutionPrice",0)<=0 OR (FOUND AND l."fullyFree") THEN
  RETURN EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user);
 END IF;
 RETURN EXISTS(SELECT 1 FROM "UnlockedSolution" WHERE "tryOutId"=p_tryout AND "userId"=p_user)
  OR EXISTS(SELECT 1 FROM "user" WHERE id=p_user AND "isPremium"=true AND ("premiumExpiresAt" IS NULL OR ("premiumExpiresAt" AT TIME ZONE 'UTC')>CURRENT_TIMESTAMP));
END $$;

-- --------------------------------------------------------------- ranking
-- Deterministic order: score DESC, earlier finish first, then attempt id.
CREATE FUNCTION lifecycle_live_ranking(p_tryout text)
RETURNS TABLE(user_id text, rank integer, score double precision, finished_at timestamptz, method text) LANGUAGE sql STABLE AS $$
 SELECT x."userId",(row_number() OVER (ORDER BY x.total_score DESC, x.finished_at ASC, x.id ASC))::integer,
  x.total_score::double precision,(x.finished_at AT TIME ZONE 'UTC'),COALESCE(r.method,'FREE')
 FROM "TryOutAttempt" x
 JOIN "TryOut" t ON t.id=x.try_out_id
 JOIN "user" u ON u.id=x."userId"
 LEFT JOIN "TryoutRegistration" r ON r."tryoutId"=x.try_out_id AND r."userId"=x."userId"
 WHERE x.try_out_id=p_tryout AND x.status='FINISHED' AND x.finished_at IS NOT NULL
  AND t."scheduledEnd" IS NOT NULL AND x.finished_at<=t."scheduledEnd"
  AND COALESCE(u."isSandbox",false)=false AND COALESCE(u."isBanned",false)=false;
$$;

CREATE FUNCTION lifecycle_ranking(p_tryout text)
RETURNS TABLE(user_id text, rank integer, score double precision, finished_at timestamptz, method text) LANGUAGE plpgsql STABLE AS $$
DECLARE l "TryoutLifecycle";
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF FOUND AND l.managed THEN
  RETURN QUERY SELECT f."userId",f.rank,f.score,f."finishedAt",f.method FROM "TryoutFinalRanking" f WHERE f."tryoutId"=p_tryout ORDER BY f.rank;
 ELSE
  RETURN QUERY SELECT * FROM lifecycle_live_ranking(p_tryout) ORDER BY 2;
 END IF;
END $$;

-- ------------------------------------------------------------ readiness
CREATE FUNCTION lifecycle_prize_problem(p_tryout text) RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE l "TryoutLifecycle"; n integer; bad integer;
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF NOT FOUND OR NOT l."prizeEnabled" THEN RETURN NULL; END IF;
 SELECT count(*) INTO n FROM "TryoutPrizeTier" WHERE "tryoutId"=p_tryout AND rank<=l."prizeWinnerCount";
 SELECT count(*) INTO bad FROM "TryoutPrizeTier" WHERE "tryoutId"=p_tryout AND rank>l."prizeWinnerCount";
 IF n<>l."prizeWinnerCount" THEN RETURN format('Nominal hadiah harus diisi untuk peringkat 1-%s (baru %s).',l."prizeWinnerCount",n); END IF;
 IF bad>0 THEN RETURN 'Ada nominal hadiah di luar jumlah pemenang.'; END IF;
 RETURN NULL;
END $$;

CREATE FUNCTION lifecycle_readiness(p_tryout text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t "TryOut"; l "TryoutLifecycle"; ended boolean; active integer; finished integer; late integer; pending integer; problem text; registrations integer;
BEGIN
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 l:=lifecycle_row(p_tryout);
 ended:=t."scheduledEnd" IS NOT NULL AND (t."scheduledEnd" AT TIME ZONE 'UTC')<=CURRENT_TIMESTAMP;
 SELECT count(*) FILTER(WHERE a.status='IN_PROGRESS'),
  count(*) FILTER(WHERE a.status='FINISHED' AND a.finished_at<=t."scheduledEnd"),
  count(*) FILTER(WHERE a.status='FINISHED' AND a.finished_at>t."scheduledEnd")
 INTO active,finished,late FROM "TryOutAttempt" a JOIN "user" u ON u.id=a."userId"
 WHERE a.try_out_id=p_tryout AND COALESCE(u."isSandbox",false)=false;
 SELECT count(*) INTO pending FROM "TryoutRegistrationVerification" WHERE "tryoutId"=p_tryout AND status='PENDING_VERIFICATION';
 SELECT count(*) INTO registrations FROM "TryoutRegistration" WHERE "tryoutId"=p_tryout;
 problem:=lifecycle_prize_problem(p_tryout);
 RETURN jsonb_build_object('examEnded',ended,'activeAttempts',active,'finishedAttempts',finished,'lateAttempts',late,
  'pendingVerifications',pending,'registrations',registrations,'prizeProblem',problem,'prizeValid',problem IS NULL,
  'alreadyPublished',l."resultsPublishedAt" IS NOT NULL,
  'scoringReady',ended AND active=0,'leaderboardReady',ended AND finished>0,
  'ready',ended AND active=0 AND problem IS NULL AND l."resultsPublishedAt" IS NULL);
END $$;

-- ---------------------------------------------------------- configuration
CREATE FUNCTION lifecycle_update(p_tryout text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; before_row jsonb; n "TryoutLifecycle"; tier jsonb; wc integer; seen integer[]:='{}'; r integer; a numeric;
 opens timestamptz; closes timestamptz; rel timestamptz; t "TryOut"; k text; url text;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input)<>'object' OR octet_length(p_input::text)>20000 THEN RAISE EXCEPTION 'GROWTH_CONFIG: Konfigurasi tidak valid.'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) x WHERE x NOT IN ('version','managed','freeEnabled','coinEnabled','premiumEnabled','fullyFree',
  'registrationOpensAt','registrationClosesAt','resultReleaseAt','communityUrl','prizeEnabled','prizeWinnerCount','prizeType','prizeInfo','prizeClaimOpen','prizeTiers')) THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan tidak dikenal.';
 END IF;
 FOREACH k IN ARRAY ARRAY['managed','freeEnabled','coinEnabled','premiumEnabled','fullyFree','prizeEnabled','prizeClaimOpen'] LOOP
  IF p_input ? k AND jsonb_typeof(p_input->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan % harus berupa boolean.',k; END IF;
 END LOOP;
 l:=lifecycle_row(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout FOR UPDATE;
 IF COALESCE((p_input->>'version')::integer,-1)<>l.version THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Pengaturan telah berubah. Muat ulang sebelum menyimpan.';
 END IF;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 before_row:=to_jsonb(l);
 IF p_input ? 'managed' AND NOT (p_input->>'managed')::boolean AND l.managed THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Siklus terkelola tidak dapat dinonaktifkan.';
 END IF;
 IF l."resultsPublishedAt" IS NOT NULL AND (p_input ? 'prizeEnabled' OR p_input ? 'prizeWinnerCount' OR p_input ? 'prizeTiers') THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Konfigurasi hadiah tidak dapat diubah setelah hasil dipublikasikan.';
 END IF;
 IF p_input ? 'communityUrl' THEN
  url:=NULLIF(btrim(COALESCE(p_input->>'communityUrl','')),'');
  IF url IS NOT NULL AND (length(url)>2048 OR url !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+(:443)?(/[^[:space:]]*)?$') THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Isi URL HTTPS komunitas yang valid.';
  END IF;
 END IF;
 opens:=CASE WHEN p_input ? 'registrationOpensAt' THEN (p_input->>'registrationOpensAt')::timestamptz ELSE l."registrationOpensAt" END;
 closes:=CASE WHEN p_input ? 'registrationClosesAt' THEN (p_input->>'registrationClosesAt')::timestamptz ELSE l."registrationClosesAt" END;
 rel:=CASE WHEN p_input ? 'resultReleaseAt' THEN (p_input->>'resultReleaseAt')::timestamptz ELSE l."resultReleaseAt" END;
 IF opens IS NOT NULL AND closes IS NOT NULL AND closes<=opens THEN RAISE EXCEPTION 'GROWTH_CONFIG: Penutupan pendaftaran harus setelah pembukaan.'; END IF;
 IF rel IS NOT NULL AND t."scheduledEnd" IS NOT NULL AND rel<(t."scheduledEnd" AT TIME ZONE 'UTC') THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Rilis hasil harus setelah periode ujian berakhir.';
 END IF;
 IF p_input ? 'prizeWinnerCount' AND (jsonb_typeof(p_input->'prizeWinnerCount')<>'number' OR (p_input->>'prizeWinnerCount')::numeric NOT BETWEEN 1 AND 100
   OR (p_input->>'prizeWinnerCount')::numeric<>trunc((p_input->>'prizeWinnerCount')::numeric)) THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Jumlah pemenang harus 1-100.';
 END IF;
 IF p_input ? 'prizeType' AND length(btrim(COALESCE(p_input->>'prizeType','')))NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'GROWTH_CONFIG: Jenis hadiah tidak valid.'; END IF;
 IF p_input ? 'prizeInfo' AND length(COALESCE(p_input->>'prizeInfo',''))>500 THEN RAISE EXCEPTION 'GROWTH_CONFIG: Informasi hadiah terlalu panjang.'; END IF;
 wc:=COALESCE((p_input->>'prizeWinnerCount')::integer,l."prizeWinnerCount");
 UPDATE "TryoutLifecycle" SET
  managed=COALESCE((p_input->>'managed')::boolean,managed),
  "freeEnabled"=COALESCE((p_input->>'freeEnabled')::boolean,"freeEnabled"),
  "coinEnabled"=COALESCE((p_input->>'coinEnabled')::boolean,"coinEnabled"),
  "premiumEnabled"=COALESCE((p_input->>'premiumEnabled')::boolean,"premiumEnabled"),
  "fullyFree"=COALESCE((p_input->>'fullyFree')::boolean,"fullyFree"),
  "registrationOpensAt"=opens,"registrationClosesAt"=closes,"resultReleaseAt"=rel,
  "communityUrl"=CASE WHEN p_input ? 'communityUrl' THEN url ELSE "communityUrl" END,
  "prizeEnabled"=COALESCE((p_input->>'prizeEnabled')::boolean,"prizeEnabled"),
  "prizeWinnerCount"=wc,
  "prizeType"=COALESCE(NULLIF(btrim(p_input->>'prizeType'),''),"prizeType"),
  "prizeInfo"=CASE WHEN p_input ? 'prizeInfo' THEN NULLIF(btrim(p_input->>'prizeInfo'),'') ELSE "prizeInfo" END,
  "prizeClaimOpen"=COALESCE((p_input->>'prizeClaimOpen')::boolean,"prizeClaimOpen"),
  version=version+1,"updatedBy"=p_actor,"updatedAt"=CURRENT_TIMESTAMP
 WHERE "tryoutId"=p_tryout RETURNING * INTO n;
 IF NOT (n."freeEnabled" OR n."coinEnabled" OR n."premiumEnabled") THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Aktifkan minimal satu metode pendaftaran.';
 END IF;
 IF p_input ? 'prizeTiers' THEN
  IF jsonb_typeof(p_input->'prizeTiers')<>'array' OR jsonb_array_length(p_input->'prizeTiers')>100 THEN RAISE EXCEPTION 'GROWTH_CONFIG: Nominal hadiah tidak valid.'; END IF;
  DELETE FROM "TryoutPrizeTier" WHERE "tryoutId"=p_tryout;
  FOR tier IN SELECT * FROM jsonb_array_elements(p_input->'prizeTiers') LOOP
   IF jsonb_typeof(tier->'rank')<>'number' OR jsonb_typeof(tier->'amount')<>'number' THEN RAISE EXCEPTION 'GROWTH_CONFIG: Nominal hadiah tidak valid.'; END IF;
   r:=(tier->>'rank')::numeric; a:=(tier->>'amount')::numeric;
   IF r<>(tier->>'rank')::numeric OR r NOT BETWEEN 1 AND wc OR a<>trunc(a) OR a<=0 OR a>100000000 OR r=ANY(seen) THEN
    RAISE EXCEPTION 'GROWTH_CONFIG: Nominal hadiah harus bilangan bulat positif untuk peringkat 1-% tanpa duplikat.',wc;
   END IF;
   seen:=seen||r;
   INSERT INTO "TryoutPrizeTier"("tryoutId",rank,amount) VALUES (p_tryout,r,a::bigint);
  END LOOP;
 END IF;
 -- Methods cannot be disabled in a way that strands an already-open registration without any method.
 INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,before,after) VALUES (p_tryout,p_actor,'UPDATE_CONFIG',before_row,to_jsonb(n));
 RETURN lifecycle_state(p_tryout);
END $$;

CREATE FUNCTION lifecycle_confirm_campaign(p_tryout text,p_actor text,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; t "TryOut"; url text;
BEGIN
 l:=lifecycle_row(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout FOR UPDATE;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF p_confirmed THEN
  url:=COALESCE(t."growthConfig"->>'campaignUrl','');
  IF url !~ '^https://(www\.)?instagram\.com/(p|reel|tv)/[A-Za-z0-9_-]+/?(\?[^[:space:]]*)?$' THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Isi URL postingan kampanye Instagram yang valid sebelum konfirmasi.';
  END IF;
  UPDATE "TryoutLifecycle" SET "campaignPublishedAt"=COALESCE("campaignPublishedAt",CURRENT_TIMESTAMP),
   "campaignPublishedBy"=COALESCE("campaignPublishedBy",p_actor),version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout;
 ELSE
  IF l."registrationState"='OPEN' THEN RAISE EXCEPTION 'GROWTH_CONFLICT: Tutup pendaftaran sebelum membatalkan konfirmasi kampanye.'; END IF;
  UPDATE "TryoutLifecycle" SET "campaignPublishedAt"=NULL,"campaignPublishedBy"=NULL,version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout;
 END IF;
 INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,CASE WHEN p_confirmed THEN 'CAMPAIGN_CONFIRMED' ELSE 'CAMPAIGN_UNCONFIRMED' END,
  jsonb_build_object('campaignUrl',COALESCE(t."growthConfig"->>'campaignUrl','')));
 RETURN lifecycle_state(p_tryout);
END $$;

CREATE FUNCTION lifecycle_open_registration(p_tryout text,p_actor text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; t "TryOut"; s jsonb; url text;
BEGIN
 l:=lifecycle_row(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout FOR UPDATE;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 s:=lifecycle_state(p_tryout);
 IF NOT (s->>'published')::boolean THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Tryout belum dipublikasikan.'; END IF;
 IF l."registrationState"='OPEN' THEN RETURN s; END IF;
 IF t."scheduledEnd" IS NULL OR (t."scheduledEnd" AT TIME ZONE 'UTC')<=CURRENT_TIMESTAMP THEN
  RAISE EXCEPTION 'GROWTH_CLOSED: Periode ujian sudah berakhir atau belum dijadwalkan.';
 END IF;
 IF s->>'registrationOpensAt' IS NOT NULL AND (s->>'registrationOpensAt')::timestamptz>CURRENT_TIMESTAMP THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Jadwal pembukaan pendaftaran belum tercapai.';
 END IF;
 IF l."freeEnabled" THEN
  url:=COALESCE(t."growthConfig"->>'campaignUrl','');
  IF url !~ '^https://(www\.)?instagram\.com/(p|reel|tv)/[A-Za-z0-9_-]+/?(\?[^[:space:]]*)?$' THEN
   RAISE EXCEPTION 'GROWTH_FORBIDDEN: URL postingan kampanye Instagram belum valid.';
  END IF;
  IF l."campaignPublishedAt" IS NULL THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Konfirmasi publikasi kampanye Instagram terlebih dahulu.'; END IF;
 END IF;
 UPDATE "TryoutLifecycle" SET "registrationState"='OPEN',"registrationOpenedAt"=COALESCE("registrationOpenedAt",CURRENT_TIMESTAMP),
  "registrationOpenedBy"=COALESCE("registrationOpenedBy",p_actor),"registrationClosedAt"=NULL,"registrationClosedBy"=NULL,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout;
 INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,'REGISTRATION_OPENED','{}');
 PERFORM growth_server_event(p_tryout,NULL,'registration_opened',NULL,jsonb_build_object('actor',p_actor));
 RETURN lifecycle_state(p_tryout);
END $$;

CREATE FUNCTION lifecycle_close_registration(p_tryout text,p_actor text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle";
BEGIN
 l:=lifecycle_row(p_tryout);
 UPDATE "TryoutLifecycle" SET "registrationState"='CLOSED',"registrationClosedAt"=CURRENT_TIMESTAMP,"registrationClosedBy"=p_actor,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout AND "registrationState"='OPEN';
 IF FOUND THEN INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,'REGISTRATION_CLOSED','{}'); END IF;
 RETURN lifecycle_state(p_tryout);
END $$;

-- ------------------------------------------------------- result publication
CREATE FUNCTION lifecycle_publish_results(p_tryout text,p_actor text,p_force boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; t "TryOut"; ready jsonb; ranked integer; winners integer:=0; title text; rec record;
BEGIN
 l:=lifecycle_row(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout FOR UPDATE;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF l."resultsPublishedAt" IS NOT NULL THEN RAISE EXCEPTION 'GROWTH_CONFLICT: Hasil sudah dipublikasikan.'; END IF;
 IF NOT l.managed THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Tryout lama dirilis otomatis saat periode berakhir. Aktifkan manajemen siklus terlebih dahulu.'; END IF;
 ready:=lifecycle_readiness(p_tryout);
 IF NOT (ready->>'examEnded')::boolean THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Periode ujian belum berakhir.'; END IF;
 IF NOT (ready->>'prizeValid')::boolean THEN RAISE EXCEPTION 'GROWTH_CONFIG: %',ready->>'prizeProblem'; END IF;
 IF (ready->>'activeAttempts')::integer>0 AND NOT p_force THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Masih ada % peserta yang sedang mengerjakan. Selesaikan atau gunakan publikasi paksa.',ready->>'activeAttempts';
 END IF;
 DELETE FROM "TryoutFinalRanking" WHERE "tryoutId"=p_tryout;
 INSERT INTO "TryoutFinalRanking"("tryoutId","userId",rank,score,"finishedAt",method)
 SELECT p_tryout,user_id,rank,score,finished_at,method FROM lifecycle_live_ranking(p_tryout);
 GET DIAGNOSTICS ranked=ROW_COUNT;
 IF l."prizeEnabled" THEN
  INSERT INTO "TryoutPrizeClaim"("tryoutId","userId",rank,"prizeAmount")
  SELECT p_tryout,f."userId",f.rank,pt.amount FROM "TryoutFinalRanking" f
  JOIN "TryoutPrizeTier" pt ON pt."tryoutId"=f."tryoutId" AND pt.rank=f.rank
  WHERE f."tryoutId"=p_tryout AND f.rank<=l."prizeWinnerCount" ON CONFLICT ("tryoutId","userId") DO NOTHING;
  GET DIAGNOSTICS winners=ROW_COUNT;
 END IF;
 UPDATE "TryoutLifecycle" SET "resultsPublishedAt"=CURRENT_TIMESTAMP,"resultsPublishedBy"=p_actor,version=version+1,
  "updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout;
 FOR rec IN SELECT f."userId" FROM "TryoutFinalRanking" f WHERE f."tryoutId"=p_tryout LOOP
  PERFORM notify_user(rec."userId",'RESULTS_RELEASED','Hasil Tryout Sudah Tersedia!',
   format('Skor IRT dan ranking %s sudah bisa kamu lihat.',t.title),'/tryout/'||p_tryout||'/leaderboard','results:'||p_tryout||':'||rec."userId");
 END LOOP;
 IF l."prizeEnabled" THEN
  FOR rec IN SELECT c."userId" FROM "TryoutPrizeClaim" c WHERE c."tryoutId"=p_tryout LOOP
   PERFORM notify_user(rec."userId",'PRIZE_WINNER',format('Selamat, Kamu Masuk %s Besar!',l."prizeWinnerCount"),
    'Klaim hadiah saldo e-wallet kamu melalui halaman ranking.','/tryout/'||p_tryout||'/leaderboard','prize-winner:'||p_tryout||':'||rec."userId");
  END LOOP;
 END IF;
 INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,'RESULTS_PUBLISHED',
  jsonb_build_object('ranked',ranked,'winners',winners,'forced',p_force,'readiness',ready));
 PERFORM growth_server_event(p_tryout,NULL,'results_published',NULL,jsonb_build_object('ranked',ranked,'winners',winners));
 RETURN jsonb_build_object('ranked',ranked,'winners',winners);
END $$;

-- ------------------------------------------------------------- prize claims
CREATE FUNCTION prize_mask_number(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE WHEN p IS NULL THEN NULL WHEN length(p)<=6 THEN repeat('*',length(p))
  ELSE left(p,2)||repeat('*',length(p)-6)||right(p,4) END;
$$;

CREATE FUNCTION prize_claim_json(c "TryoutPrizeClaim",p_reveal boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE l "TryoutLifecycle";
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=c."tryoutId";
 RETURN jsonb_build_object('claimId',c.id,'eligible',true,'rank',c.rank,'amount',c."prizeAmount",'status',c.status,
  'provider',c.provider,'accountNumber',CASE WHEN p_reveal THEN c."accountNumber" ELSE prize_mask_number(c."accountNumber") END,
  'accountHolderName',c."accountHolderName",'claimedAt',c."claimedAt",'transferDeadline',c."transferDeadline",
  'overdue',c.status='PENDING_TRANSFER' AND c."transferDeadline"<CURRENT_TIMESTAMP,
  'transferredAt',c."transferredAt",'transferredAmount',c."transferredAmount",'failureReason',c."failureReason",
  'correctionRequested',c."correctionRequested",'version',c.version,'claimOpen',COALESCE(l."prizeClaimOpen",false),
  'winnerCount',COALESCE(l."prizeWinnerCount",0),'prizeType',COALESCE(l."prizeType",'Saldo E-Wallet'));
END $$;

CREATE FUNCTION prize_claim_state(p_tryout text,p_user text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c "TryoutPrizeClaim"; l "TryoutLifecycle";
BEGIN
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 SELECT * INTO c FROM "TryoutPrizeClaim" WHERE "tryoutId"=p_tryout AND "userId"=p_user;
 IF NOT FOUND THEN
  RETURN jsonb_build_object('eligible',false,'prizeEnabled',COALESCE(l."prizeEnabled",false),'winnerCount',COALESCE(l."prizeWinnerCount",0));
 END IF;
 RETURN prize_claim_json(c);
END $$;

CREATE FUNCTION prize_claim_submit(p_tryout text,p_user text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c "TryoutPrizeClaim"; l "TryoutLifecycle"; t "TryOut"; prov text; num text; holder text; req text; before_row jsonb; action text;
BEGIN
 SELECT * INTO c FROM "TryoutPrizeClaim" WHERE "tryoutId"=p_tryout AND "userId"=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Kamu tidak memenuhi syarat klaim hadiah.'; END IF;
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF NOT l."prizeEnabled" OR l."resultsPublishedAt" IS NULL OR NOT l."prizeClaimOpen" THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Klaim hadiah belum tersedia.'; END IF;
 req:=COALESCE(p_input->>'requestKey','');
 IF c.status IN ('PENDING_TRANSFER','TRANSFERRED') THEN
  IF c."requestKey" IS NOT DISTINCT FROM NULLIF(req,'') THEN RETURN prize_claim_json(c); END IF;
  RAISE EXCEPTION 'GROWTH_CONFLICT: Hadiah sudah diklaim.';
 END IF;
 IF c.status='TRANSFER_FAILED' AND NOT c."correctionRequested" THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Perubahan data e-wallet belum diminta oleh admin.';
 END IF;
 IF req !~ '^[0-9a-fA-F-]{36}$' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Identitas pengajuan tidak valid.'; END IF;
 prov:=upper(COALESCE(p_input->>'provider',''));
 IF prov NOT IN ('GOPAY','OVO','DANA') THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Pilih e-wallet GoPay, OVO, atau DANA.'; END IF;
 num:=regexp_replace(COALESCE(p_input->>'accountNumber',''),'[[:space:]().-]','','g');
 IF num LIKE '+62%' THEN num:='0'||substring(num FROM 4); ELSIF num LIKE '62%' THEN num:='0'||substring(num FROM 3); END IF;
 IF num !~ '^08[0-9]{8,12}$' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Isi nomor e-wallet yang valid (08xxxxxxxxxx).'; END IF;
 holder:=regexp_replace(btrim(COALESCE(p_input->>'accountHolderName','')),'[[:space:]]+',' ','g');
 IF holder !~ '^[[:alpha:]][[:alpha:] .,''-]{1,99}$' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Isi nama pemilik akun sesuai e-wallet.'; END IF;
 IF COALESCE((p_input->>'version')::integer,c.version)<>c.version THEN RAISE EXCEPTION 'GROWTH_CONFLICT: Data klaim berubah. Muat ulang halaman.'; END IF;
 before_row:=to_jsonb(c); action:=CASE WHEN c.status='TRANSFER_FAILED' THEN 'CORRECTED' ELSE 'CLAIMED' END;
 UPDATE "TryoutPrizeClaim" SET status='PENDING_TRANSFER',provider=prov,"accountNumber"=num,"accountHolderName"=holder,
  "claimedAt"=COALESCE("claimedAt",CURRENT_TIMESTAMP),"lastSubmittedAt"=CURRENT_TIMESTAMP,
  "transferDeadline"=prize_add_business_days(CURRENT_TIMESTAMP,15),"correctionRequested"=false,"requestKey"=req,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP WHERE id=c.id RETURNING * INTO c;
 INSERT INTO "TryoutPrizeClaimHistory"("claimId","tryoutId",action,"actorId",before,after)
 VALUES (c.id,p_tryout,action,p_user,before_row,to_jsonb(c)-'accountNumber');
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 PERFORM notify_user(p_user,'PRIZE_CLAIM_CONFIRMED','Klaim Hadiah Berhasil','Hadiahmu akan ditransfer maksimal 15 hari kerja.',
  '/tryout/'||p_tryout||'/leaderboard','prize-claim:'||c.id||':'||c.version);
 PERFORM growth_server_event(p_tryout,p_user,'prize_claim_completed',NULL,jsonb_build_object('rank',c.rank,'provider',prov,'action',action));
 RETURN prize_claim_json(c);
END $$;

CREATE FUNCTION prize_mark_transferred(p_claim text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c "TryoutPrizeClaim"; t "TryOut"; before_row jsonb; amt numeric; on_ts timestamptz; ref text; receipt text; formatted text;
BEGIN
 SELECT * INTO c FROM "TryoutPrizeClaim" WHERE id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Klaim hadiah tidak ditemukan.'; END IF;
 IF c.status<>'PENDING_TRANSFER' OR COALESCE((p_input->>'version')::integer,-1)<>c.version THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Klaim sudah diproses atau berubah. Muat ulang sebelum melanjutkan.';
 END IF;
 amt:=COALESCE((p_input->>'amount')::numeric,c."prizeAmount");
 IF amt<=0 OR amt<>trunc(amt) OR amt>1000000000 THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Nominal transfer tidak valid.'; END IF;
 on_ts:=COALESCE((p_input->>'transferDate')::timestamptz,CURRENT_TIMESTAMP);
 IF on_ts>CURRENT_TIMESTAMP+interval '5 minutes' OR on_ts<c."claimedAt" THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Tanggal transfer tidak valid.'; END IF;
 ref:=NULLIF(btrim(COALESCE(p_input->>'reference','')),'');
 IF ref IS NOT NULL AND length(ref)>100 THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Referensi transaksi terlalu panjang.'; END IF;
 receipt:=NULLIF(btrim(COALESCE(p_input->>'receiptUrl','')),'');
 IF receipt IS NOT NULL AND (length(receipt)>2048 OR receipt !~ '^https://[^[:space:]]+$') THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: URL bukti transfer harus HTTPS.'; END IF;
 before_row:=to_jsonb(c)-'accountNumber';
 UPDATE "TryoutPrizeClaim" SET status='TRANSFERRED',"transferredAt"=on_ts,"transferredAmount"=amt::bigint,"transactionReference"=ref,
  "receiptUrl"=receipt,"transferredBy"=p_actor,"transferCompletedAt"=CURRENT_TIMESTAMP,"failureReason"=NULL,"correctionRequested"=false,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP WHERE id=c.id RETURNING * INTO c;
 INSERT INTO "TryoutPrizeClaimHistory"("claimId","tryoutId",action,"actorId",before,after)
 VALUES (c.id,c."tryoutId",'TRANSFERRED',p_actor,before_row,to_jsonb(c)-'accountNumber');
 SELECT * INTO t FROM "TryOut" WHERE id=c."tryoutId";
 formatted:='Rp '||replace(to_char(amt,'FM999,999,999,999'),',','.');
 PERFORM notify_user(c."userId",'PRIZE_TRANSFERRED','Hadiah Telah Ditransfer!',
  format('Hadiah sebesar %s untuk %s telah ditransfer ke akun %s kamu.',formatted,t.title,
   CASE c.provider WHEN 'GOPAY' THEN 'GoPay' ELSE c.provider END),'/tryout/'||c."tryoutId"||'/leaderboard','prize-transferred:'||c.id);
 PERFORM growth_server_event(c."tryoutId",c."userId",'prize_transferred',NULL,
  jsonb_build_object('turnaroundSeconds',EXTRACT(epoch FROM (c."transferCompletedAt"-c."claimedAt")),'amount',amt));
 RETURN prize_claim_json(c);
END $$;

CREATE FUNCTION prize_mark_failed(p_claim text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c "TryoutPrizeClaim"; before_row jsonb; reason text;
BEGIN
 SELECT * INTO c FROM "TryoutPrizeClaim" WHERE id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Klaim hadiah tidak ditemukan.'; END IF;
 IF c.status<>'PENDING_TRANSFER' OR COALESCE((p_input->>'version')::integer,-1)<>c.version THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Klaim sudah diproses atau berubah. Muat ulang sebelum melanjutkan.';
 END IF;
 reason:=btrim(COALESCE(p_input->>'reason',''));
 IF length(reason) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Isi alasan transfer bermasalah (3-500 karakter).'; END IF;
 before_row:=to_jsonb(c)-'accountNumber';
 UPDATE "TryoutPrizeClaim" SET status='TRANSFER_FAILED',"failureReason"=reason,"failedAt"=CURRENT_TIMESTAMP,
  "correctionRequested"=COALESCE((p_input->>'allowCorrection')::boolean,true),version=version+1,"updatedAt"=CURRENT_TIMESTAMP
 WHERE id=c.id RETURNING * INTO c;
 INSERT INTO "TryoutPrizeClaimHistory"("claimId","tryoutId",action,"actorId",before,after)
 VALUES (c.id,c."tryoutId",'TRANSFER_FAILED',p_actor,before_row,to_jsonb(c)-'accountNumber');
 PERFORM notify_user(c."userId",'PRIZE_TRANSFER_FAILED','Transfer Hadiah Bermasalah',
  'Terdapat kendala dalam transfer hadiahmu. Silakan periksa detail klaim hadiah.','/tryout/'||c."tryoutId"||'/leaderboard',
  'prize-failed:'||c.id||':'||c.version);
 PERFORM growth_server_event(c."tryoutId",c."userId",'prize_transfer_failed',NULL,jsonb_build_object('reason',reason));
 RETURN prize_claim_json(c);
END $$;

CREATE FUNCTION prize_request_correction(p_claim text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c "TryoutPrizeClaim"; before_row jsonb;
BEGIN
 SELECT * INTO c FROM "TryoutPrizeClaim" WHERE id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Klaim hadiah tidak ditemukan.'; END IF;
 IF c.status<>'TRANSFER_FAILED' OR COALESCE((p_input->>'version')::integer,-1)<>c.version THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Klaim sudah diproses atau berubah. Muat ulang sebelum melanjutkan.';
 END IF;
 before_row:=to_jsonb(c)-'accountNumber';
 UPDATE "TryoutPrizeClaim" SET "correctionRequested"=true,version=version+1,"updatedAt"=CURRENT_TIMESTAMP WHERE id=c.id RETURNING * INTO c;
 INSERT INTO "TryoutPrizeClaimHistory"("claimId","tryoutId",action,"actorId",before,after)
 VALUES (c.id,c."tryoutId",'CORRECTION_REQUESTED',p_actor,before_row,to_jsonb(c)-'accountNumber');
 PERFORM notify_user(c."userId",'PRIZE_TRANSFER_FAILED','Transfer Hadiah Bermasalah',
  'Terdapat kendala dalam transfer hadiahmu. Silakan periksa detail klaim hadiah.','/tryout/'||c."tryoutId"||'/leaderboard',
  'prize-failed:'||c.id||':'||c.version);
 RETURN prize_claim_json(c);
END $$;

-- ------------------------------------------------------- attempt analytics
CREATE FUNCTION lifecycle_attempt_event() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
  IF NEW.status='IN_PROGRESS' AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM 'IN_PROGRESS') THEN
   INSERT INTO "TryoutGrowthEvent"(id,"tryoutId","userId",event,source,metadata)
   VALUES ('attempt:'||NEW.id||':started',NEW.try_out_id,NEW."userId",'tryout_started','SERVER','{}') ON CONFLICT (id) DO NOTHING;
  ELSIF NEW.status='FINISHED' AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM 'FINISHED') THEN
   INSERT INTO "TryoutGrowthEvent"(id,"tryoutId","userId",event,source,metadata)
   VALUES ('attempt:'||NEW.id||':completed',NEW.try_out_id,NEW."userId",'tryout_completed','SERVER','{}') ON CONFLICT (id) DO NOTHING;
  END IF;
 EXCEPTION WHEN OTHERS THEN NULL; -- analytics must never break an exam
 END;
 RETURN NEW;
END $$;
CREATE TRIGGER lifecycle_attempt_event_trg AFTER INSERT OR UPDATE OF status ON "TryOutAttempt"
 FOR EACH ROW EXECUTE FUNCTION lifecycle_attempt_event();

-- ----------------------------------------------------------- backfill
-- Existing tryouts keep their previous behaviour (managed=false): registration stays open until
-- the exam ends and results release at scheduledEnd. Administrators can switch a tryout to
-- managed lifecycle in Team Dashboard.
INSERT INTO "TryoutLifecycle"("tryoutId",managed,"coinEnabled","premiumEnabled","registrationState","fullyFree")
SELECT id,false,COALESCE("solutionPrice",0)>0,COALESCE("solutionPrice",0)>0,'OPEN',COALESCE("solutionPrice",0)<=0 FROM "TryOut"
ON CONFLICT ("tryoutId") DO NOTHING;

INSERT INTO "TryoutRegistration"("tryoutId","userId",method,"registeredAt")
SELECT a.try_out_id,a."userId",
 CASE WHEN EXISTS(SELECT 1 FROM "UnlockedSolution" s WHERE s."tryOutId"=a.try_out_id AND s."userId"=a."userId") THEN 'COIN' ELSE 'FREE' END,
 COALESCE(a.started_at AT TIME ZONE 'UTC',CURRENT_TIMESTAMP)
FROM "TryOutAttempt" a WHERE EXISTS(SELECT 1 FROM "user" u WHERE u.id=a."userId")
ON CONFLICT ("tryoutId","userId") DO NOTHING;

-- ------------------------------------------------------------- security
ALTER TABLE "TryoutLifecycle" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutPrizeTier" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutLifecycleAudit" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutRegistration" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutRegistrationEvent" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "PublicHoliday" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutFinalRanking" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutPrizeClaim" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "TryoutPrizeClaimHistory" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "UserNotification" ENABLE ROW LEVEL SECURITY;
DO $$ DECLARE r record; role_name text; tbl text; BEGIN
 FOREACH tbl IN ARRAY ARRAY['TryoutLifecycle','TryoutPrizeTier','TryoutLifecycleAudit','TryoutRegistration','TryoutRegistrationEvent',
  'PublicHoliday','TryoutFinalRanking','TryoutPrizeClaim','TryoutPrizeClaimHistory','UserNotification'] LOOP
  EXECUTE format('REVOKE ALL ON %I FROM PUBLIC',tbl);
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN EXECUTE format('REVOKE ALL ON %I FROM %I',tbl,role_name); END IF;
  END LOOP;
 END LOOP;
 FOR r IN SELECT oid::regprocedure AS signature FROM pg_proc WHERE pronamespace='public'::regnamespace
  AND (proname LIKE 'lifecycle\_%' OR proname LIKE 'prize\_%' OR proname='notify_user') LOOP
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',r.signature);
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN EXECUTE format('REVOKE ALL ON FUNCTION %s FROM %I',r.signature,role_name); END IF;
  END LOOP;
 END LOOP;
END $$;
