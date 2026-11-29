-- Presentation-only leaderboard highlights, independent of prizes and finalized rankings.
BEGIN;
ALTER TABLE "TryoutLifecycle" ADD COLUMN "leaderboardHighlightCount" integer NOT NULL DEFAULT 10
 CHECK ("leaderboardHighlightCount" BETWEEN 0 AND 100);
UPDATE "TryoutLifecycle" SET "leaderboardHighlightCount"="prizeWinnerCount";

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
  'leaderboardHighlightCount',l."leaderboardHighlightCount",
  'fullyFree',fully,'fullyFreeFlag',l."fullyFree",'solutionPrice',price,'communityUrl',communityUrl,
  'communityUrlOverride',l."communityUrl",
  'resultsPublished',l."resultsPublishedAt" IS NOT NULL,'resultsPublishedAt',l."resultsPublishedAt",
  'resultsAvailable',ends IS NOT NULL AND ends<=CURRENT_TIMESTAMP,
  'prize',jsonb_build_object('enabled',l."prizeEnabled",'winnerCount',l."prizeWinnerCount",'type',l."prizeType",
    'info',COALESCE(l."prizeInfo",''),'claimOpen',l."prizeClaimOpen")||prize,
  'version',l.version);
END $$;

CREATE OR REPLACE FUNCTION lifecycle_update(p_tryout text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE l "TryoutLifecycle"; before_row jsonb; n "TryoutLifecycle"; tier jsonb; wc integer; seen integer[]:='{}'; r integer; a numeric;
 opens timestamptz; closes timestamptz; rel timestamptz; t "TryOut"; k text; url text;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input)<>'object' OR octet_length(p_input::text)>20000 THEN RAISE EXCEPTION 'GROWTH_CONFIG: Konfigurasi tidak valid.'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) x WHERE x NOT IN ('version','managed','freeEnabled','coinEnabled','premiumEnabled','fullyFree',
  'registrationOpensAt','registrationClosesAt','resultReleaseAt','communityUrl','leaderboardHighlightCount','prizeEnabled','prizeWinnerCount','prizeType','prizeInfo','prizeClaimOpen','prizeTiers')) THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan tidak dikenal.';
 END IF;
 FOREACH k IN ARRAY ARRAY['managed','freeEnabled','coinEnabled','premiumEnabled','fullyFree','prizeEnabled','prizeClaimOpen'] LOOP
  IF p_input ? k AND jsonb_typeof(p_input->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan % harus berupa boolean.',k; END IF;
 END LOOP;
 IF p_input ? 'leaderboardHighlightCount' THEN
  IF jsonb_typeof(p_input->'leaderboardHighlightCount') IS DISTINCT FROM 'number' THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Jumlah peringkat yang disorot harus bilangan bulat 0-100.';
  END IF;
  IF (p_input->>'leaderboardHighlightCount')::numeric NOT BETWEEN 0 AND 100
   OR (p_input->>'leaderboardHighlightCount')::numeric<>trunc((p_input->>'leaderboardHighlightCount')::numeric) THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Jumlah peringkat yang disorot harus bilangan bulat 0-100.';
  END IF;
 END IF;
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
  "leaderboardHighlightCount"=COALESCE((p_input->>'leaderboardHighlightCount')::integer,"leaderboardHighlightCount"),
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
COMMIT;
