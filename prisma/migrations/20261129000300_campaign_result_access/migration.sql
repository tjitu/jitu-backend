-- Registration follows the public exam schedule and configured Instagram campaign.
BEGIN;

CREATE OR REPLACE FUNCTION lifecycle_default_opens(p_start timestamp) RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
 SELECT p_start AT TIME ZONE 'UTC';
$$;

CREATE OR REPLACE FUNCTION lifecycle_state(p_tryout text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t "TryOut"; l "TryoutLifecycle"; opens timestamptz; closes timestamptz; rel timestamptz; price integer; fully boolean;
 open_now boolean; ends timestamptz; starts timestamptz; published boolean; communityUrl text; prize jsonb;
BEGIN
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 l:=lifecycle_row(p_tryout);
 starts:=t."scheduledStart" AT TIME ZONE 'UTC'; ends:=t."scheduledEnd" AT TIME ZONE 'UTC';
 opens:=starts;
 closes:=COALESCE(l."registrationClosesAt",ends);
 rel:=COALESCE(l."resultReleaseAt",lifecycle_default_release(t."scheduledEnd"));
 price:=COALESCE(t."solutionPrice",0); fully:=l."fullyFree" OR price<=0;
 published:=COALESCE(to_jsonb(t)->>'curation_status','PUBLISHED')='PUBLISHED';
 open_now:=published AND COALESCE((to_jsonb(t)->>'isPublic')::boolean,true)
  AND starts IS NOT NULL AND CURRENT_TIMESTAMP>=starts
  AND ends IS NOT NULL AND CURRENT_TIMESTAMP<ends
  AND (closes IS NULL OR CURRENT_TIMESTAMP<closes)
  AND l."registrationClosedAt" IS NULL
  AND (l."freeEnabled" OR (price>0 AND (l."coinEnabled" OR l."premiumEnabled")))
  AND COALESCE(btrim(t."growthConfig"->>'campaignUrl'),'') ~ '^https://(www\.)?instagram\.com/(p|reel|tv)/[A-Za-z0-9_-]+/?(\?[^[:space:]]*)?$';
 communityUrl:=COALESCE(NULLIF(l."communityUrl",''),NULLIF(t."growthConfig"->'community'->>'url',''),growth_community_url());
 prize:=lifecycle_prize_json(p_tryout);
 RETURN jsonb_build_object('tryoutId',t.id,'tryoutName',t.title,'managed',l.managed,'published',published,
  'registrationState',CASE WHEN open_now THEN 'OPEN' ELSE 'CLOSED' END,'registrationOpen',open_now,
  'registrationOpensAt',opens,'registrationClosesAt',closes,'registrationOpenedAt',l."registrationOpenedAt",
  'examStart',starts,'examEnd',ends,'resultReleaseAt',rel,
  'campaignPublishedAt',l."campaignPublishedAt",'campaignPublished',l."campaignPublishedAt" IS NOT NULL,
  'methods',jsonb_build_object('free',l."freeEnabled",'coin',l."coinEnabled" AND price>0,'premium',l."premiumEnabled" AND price>0),
  'methodSettings',jsonb_build_object('free',l."freeEnabled",'coin',l."coinEnabled",'premium',l."premiumEnabled"),
  'fullyFree',fully,'fullyFreeFlag',l."fullyFree",'solutionPrice',price,'communityUrl',communityUrl,
  'communityUrlOverride',l."communityUrl",
  'resultsPublished',l."resultsPublishedAt" IS NOT NULL,'resultsPublishedAt',l."resultsPublishedAt",
  'resultsAvailable',ends IS NOT NULL AND ends<=CURRENT_TIMESTAMP,
  'prize',jsonb_build_object('enabled',l."prizeEnabled",'winnerCount',l."prizeWinnerCount",'type',l."prizeType",
    'info',COALESCE(l."prizeInfo",''),'claimOpen',l."prizeClaimOpen")||prize,
  'version',l.version);
END $$;

CREATE OR REPLACE FUNCTION lifecycle_assert_registration_open(p_tryout text,p_user text,p_method text) RETURNS void LANGUAGE plpgsql AS $$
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
  RAISE EXCEPTION 'GROWTH_CLOSED: Periode Pendaftaran belum Dimulai.';
 END IF;
 IF NOT COALESCE((s->'methods'->>key)::boolean,false) THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Metode pendaftaran ini tidak tersedia untuk tryout ini.';
 END IF;
END $$;

CREATE OR REPLACE FUNCTION lifecycle_open_registration(p_tryout text,p_actor text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; t "TryOut"; s jsonb; url text;
BEGIN
 l:=lifecycle_row(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout FOR UPDATE;
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 s:=lifecycle_state(p_tryout);
 IF NOT (s->>'published')::boolean THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Tryout belum dipublikasikan.'; END IF;
 IF (s->>'registrationOpen')::boolean THEN RETURN s; END IF;
 IF t."scheduledEnd" IS NULL OR (t."scheduledEnd" AT TIME ZONE 'UTC')<=CURRENT_TIMESTAMP THEN
  RAISE EXCEPTION 'GROWTH_CLOSED: Periode ujian sudah berakhir atau belum dijadwalkan.';
 END IF;
 IF s->>'registrationOpensAt' IS NOT NULL AND (s->>'registrationOpensAt')::timestamptz>CURRENT_TIMESTAMP THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Jadwal pembukaan pendaftaran belum tercapai.';
 END IF;
  url:=COALESCE(t."growthConfig"->>'campaignUrl','');
  IF url !~ '^https://(www\.)?instagram\.com/(p|reel|tv)/[A-Za-z0-9_-]+/?(\?[^[:space:]]*)?$' THEN
   RAISE EXCEPTION 'GROWTH_FORBIDDEN: URL postingan kampanye Instagram belum valid.';
  END IF;
 UPDATE "TryoutLifecycle" SET "registrationState"='OPEN',"registrationOpenedAt"=COALESCE("registrationOpenedAt",CURRENT_TIMESTAMP),
  "registrationOpenedBy"=COALESCE("registrationOpenedBy",p_actor),"registrationClosedAt"=NULL,"registrationClosedBy"=NULL,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout;
 INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,'REGISTRATION_OPENED','{}');
 PERFORM growth_server_event(p_tryout,NULL,'registration_opened',NULL,jsonb_build_object('actor',p_actor));
 RETURN lifecycle_state(p_tryout);
END $$;

CREATE OR REPLACE FUNCTION lifecycle_close_registration(p_tryout text,p_actor text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle";
BEGIN
 l:=lifecycle_row(p_tryout);
 UPDATE "TryoutLifecycle" SET "registrationState"='CLOSED',"registrationClosedAt"=CURRENT_TIMESTAMP,"registrationClosedBy"=p_actor,
  version=version+1,"updatedAt"=CURRENT_TIMESTAMP,"updatedBy"=p_actor WHERE "tryoutId"=p_tryout AND "registrationClosedAt" IS NULL;
 IF FOUND THEN INSERT INTO "TryoutLifecycleAudit"("tryoutId","actorId",action,after) VALUES (p_tryout,p_actor,'REGISTRATION_CLOSED','{}'); END IF;
 RETURN lifecycle_state(p_tryout);
END $$;

-- Participant access opens at the exam end; admin publication still snapshots prizes/rankings.
CREATE OR REPLACE FUNCTION lifecycle_results_available(p_tryout text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT COALESCE((SELECT "scheduledEnd" IS NOT NULL AND ("scheduledEnd" AT TIME ZONE 'UTC')<=CURRENT_TIMESTAMP
  FROM "TryOut" WHERE id=p_tryout),false);
$$;

CREATE OR REPLACE FUNCTION lifecycle_ranking(p_tryout text)
RETURNS TABLE(user_id text, rank integer, score double precision, finished_at timestamptz, method text) LANGUAGE plpgsql STABLE AS $$
DECLARE l "TryoutLifecycle";
BEGIN
 IF NOT lifecycle_results_available(p_tryout) THEN RETURN; END IF;
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 IF FOUND AND l.managed AND l."resultsPublishedAt" IS NOT NULL THEN
  RETURN QUERY SELECT f."userId",f.rank,f.score,f."finishedAt",f.method FROM "TryoutFinalRanking" f WHERE f."tryoutId"=p_tryout ORDER BY f.rank;
 ELSE
  RETURN QUERY SELECT * FROM lifecycle_live_ranking(p_tryout) ORDER BY 2;
 END IF;
END $$;

-- Entitlement is separate from release timing; answer counts never require this entitlement.
CREATE OR REPLACE FUNCTION lifecycle_result_access(p_tryout text,p_user text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT EXISTS(SELECT 1 FROM "TryOut" t LEFT JOIN "TryoutLifecycle" l ON l."tryoutId"=t.id
  WHERE t.id=p_tryout AND (
   COALESCE(t."solutionPrice",0)<=0 OR COALESCE(l."fullyFree",false)
   OR EXISTS(SELECT 1 FROM "UnlockedSolution" WHERE "tryOutId"=p_tryout AND "userId"=p_user)
   OR (p_tryout<>'sandbox-test-one-coin' AND EXISTS(SELECT 1 FROM "user" WHERE id=p_user AND "isPremium"=true
    AND ("premiumExpiresAt" IS NULL OR ("premiumExpiresAt" AT TIME ZONE 'UTC')>CURRENT_TIMESTAMP)))));
$$;

CREATE OR REPLACE FUNCTION lifecycle_discussion_access(p_tryout text,p_user text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT lifecycle_results_available(p_tryout) AND lifecycle_result_access(p_tryout,p_user)
  AND EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user);
$$;

-- One transaction/row lock serializes duplicate upgrade requests across Nest and Next.
CREATE OR REPLACE FUNCTION lifecycle_unlock_solution(p_tryout text,p_user text,p_expected integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE u "user"; price integer; fully boolean; method text; spent integer:=0; unlock_id text;
BEGIN
 SELECT * INTO u FROM "user" WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Pengguna tidak ditemukan.'; END IF;
 SELECT "solutionPrice" INTO price FROM "TryOut" WHERE id=p_tryout FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 IF p_expected IS NOT NULL AND p_expected<>price THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Biaya pembahasan berubah. Muat ulang halaman lalu konfirmasi kembali.';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user) THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Daftar tryout terlebih dahulu sebelum membuka pembahasan.';
 END IF;
 SELECT id INTO unlock_id FROM "UnlockedSolution" WHERE "tryOutId"=p_tryout AND "userId"=p_user;
 IF FOUND THEN RETURN jsonb_build_object('message','Pembahasan sudah terbuka','id',unlock_id); END IF;
 fully:=price<=0 OR COALESCE((SELECT "fullyFree" FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout),false);
 method:=CASE WHEN p_tryout<>'sandbox-test-one-coin' AND u."isPremium" AND
  (u."premiumExpiresAt" IS NULL OR (u."premiumExpiresAt" AT TIME ZONE 'UTC')>CURRENT_TIMESTAMP) THEN 'PREMIUM' ELSE 'COIN' END;
 IF NOT fully AND method='COIN' THEN
  IF COALESCE(u."tokenBalance",0)<price THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Coin tidak cukup. Buka Shop untuk mendapatkan coin.'; END IF;
  UPDATE "user" SET "tokenBalance"="tokenBalance"-price,"updatedAt"=NOW() WHERE id=p_user;
  INSERT INTO "TokenTransaction"(id,"userId",amount,type,"referenceId","createdAt")
   VALUES(gen_random_uuid()::text,p_user,-price,'PURCHASE_SOLUTION',p_tryout,NOW());
  spent:=price;
 END IF;
 unlock_id:=gen_random_uuid()::text;
 INSERT INTO "UnlockedSolution"(id,"userId","tryOutId","unlockedAt") VALUES(unlock_id,p_user,p_tryout,NOW());
 PERFORM lifecycle_record_entitlement(p_tryout,p_user,CASE WHEN fully THEN 'FREE' ELSE method END,spent);
 RETURN jsonb_build_object('id',unlock_id,'userId',p_user,'tryOutId',p_tryout,'message','Hasil dan pembahasan terbuka.');
END $$;

REVOKE ALL ON FUNCTION lifecycle_result_access(text,text), lifecycle_unlock_solution(text,text,integer) FROM PUBLIC;
DO $$ DECLARE role_name text; BEGIN
 FOREACH role_name IN ARRAY ARRAY['anon','authenticated'] LOOP
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN
   EXECUTE format('REVOKE ALL ON FUNCTION lifecycle_result_access(text,text), lifecycle_unlock_solution(text,text,integer) FROM %I',role_name);
  END IF;
 END LOOP;
END $$;
COMMIT;
