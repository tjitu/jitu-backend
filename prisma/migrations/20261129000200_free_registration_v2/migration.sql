-- Free Registration v2: Instagram checklist + username + manual verification only.
-- Removes mandatory WhatsApp/email/school and mandatory community membership from the NEW flow
-- while keeping all existing tables, history and previously stored contact snapshots.
-- Registration is gated by the tryout lifecycle (see 20261129000100).

CREATE OR REPLACE FUNCTION growth_defaults() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('enabled',true,'manualVerification',true,
  'profileUrl','https://www.instagram.com/jituptn/','campaignUrl','',
  'items',jsonb_build_object('follow',jsonb_build_object('enabled',true,'required',true),
    'likeTag',jsonb_build_object('enabled',true,'required',true),'story',jsonb_build_object('enabled',true,'required',true)),
  'mentionRequired',true,
  'prize',jsonb_build_object('enabled',false,'winners',10,'type','Saldo E-Wallet','info',''),
  'community',jsonb_build_object('enabled',true,'url',''));
$$;

CREATE OR REPLACE FUNCTION growth_validate_config(p_input jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c jsonb; d jsonb:=growth_defaults(); k text; item jsonb;
BEGIN
 IF p_input IS NULL OR jsonb_typeof(p_input)<>'object' OR octet_length(p_input::text)>12000 THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Konfigurasi pendaftaran tidak valid.';
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_input) x WHERE x NOT IN
   ('enabled','manualVerification','profileUrl','campaignUrl','items','mentionRequired','prize','community')) THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan tidak dikenal.';
 END IF;
 c:=d||p_input;
 c:=jsonb_set(c,'{enabled}','true');
 IF jsonb_typeof(c->'items')<>'object' OR jsonb_typeof(c->'prize')<>'object' OR jsonb_typeof(c->'community')<>'object' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Format pengaturan tidak valid.';
 END IF;
 c:=jsonb_set(c,'{prize}',(d->'prize')||(c->'prize'));
 c:=jsonb_set(c,'{community}',(d->'community')||(c->'community'));
 FOREACH k IN ARRAY ARRAY['enabled','manualVerification','mentionRequired'] LOOP
  IF jsonb_typeof(c->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan harus berupa boolean.'; END IF;
 END LOOP;
 FOREACH k IN ARRAY ARRAY['follow','likeTag','story'] LOOP
  item:=(d->'items'->k)||COALESCE(c->'items'->k,'{}');
  IF jsonb_typeof(item)<>'object' OR jsonb_typeof(item->'enabled')<>'boolean' OR jsonb_typeof(item->'required')<>'boolean' THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan checklist tidak valid.';
  END IF;
  c:=jsonb_set(c,ARRAY['items',k],jsonb_build_object('enabled',item->'enabled','required',item->'required'),true);
 END LOOP;
 -- Legacy community checklist item is retired; never required.
 c:=jsonb_set(c,'{items}',(c->'items')-'community');
 c:=jsonb_set(c,'{items,follow}','{"enabled":true,"required":true}');
 IF NOT (c->'items'->'story'->>'enabled')::boolean THEN c:=jsonb_set(c,'{mentionRequired}','false'); END IF;
 IF jsonb_typeof(c->'prize'->'enabled')<>'boolean' OR jsonb_typeof(c->'community'->'enabled')<>'boolean' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan hadiah atau komunitas tidak valid.';
 END IF;
 IF jsonb_typeof(c->'prize'->'winners')<>'number' OR COALESCE(c->'prize'->>'winners','') !~ '^[0-9]{1,3}$' OR (c->'prize'->>'winners')::int NOT BETWEEN 1 AND 100 THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Jumlah pemenang harus 1-100.';
 END IF;
 IF length(COALESCE(c->'prize'->>'type','')) NOT BETWEEN 1 AND 80 OR length(COALESCE(c->'prize'->>'info',''))>500 THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Informasi hadiah tidak valid.';
 END IF;
 IF COALESCE(c->>'profileUrl','') !~ '^https://(www\.)?instagram\.com/[A-Za-z0-9._]+/?$' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Isi URL profil Instagram yang valid.';
 END IF;
 IF COALESCE(c->>'campaignUrl','')<>'' AND COALESCE(c->>'campaignUrl','') !~ '^https://(www\.)?instagram\.com/(p|reel|tv)/[A-Za-z0-9_-]+/?(\?[^[:space:]]*)?$' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Isi URL postingan kampanye Instagram yang valid.';
 END IF;
 IF COALESCE(c->'community'->>'url','')<>'' AND COALESCE(c->'community'->>'url','') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+(:443)?(/[^[:space:]]*)?$' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Isi URL HTTPS komunitas yang valid.';
 END IF;
 RETURN c;
END $$;

CREATE OR REPLACE FUNCTION growth_effective_config(p_input jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE c jsonb:=growth_validate_config(p_input);
BEGIN
 -- Without a campaign post the like/tag/story requirements cannot be performed.
 IF btrim(c->>'campaignUrl')='' THEN
  c:=jsonb_set(c,'{items,likeTag,enabled}','false');
  c:=jsonb_set(c,'{items,story,enabled}','false');
  c:=jsonb_set(c,'{mentionRequired}','false');
 END IF;
 RETURN c;
END $$;

CREATE OR REPLACE FUNCTION growth_admit(p_tryout text,p_user text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 PERFORM id FROM "user" WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Pengguna tidak ditemukan.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user) THEN
  INSERT INTO "TryOutAttempt" (id,"userId",try_out_id,status,total_score,current_subtest_order,started_at)
  VALUES (gen_random_uuid()::text,p_user,p_tryout,'NOT_STARTED',0,0,CURRENT_TIMESTAMP AT TIME ZONE 'UTC');
 END IF;
 PERFORM lifecycle_record_registration(p_tryout,p_user,'FREE',0);
END $$;

CREATE OR REPLACE FUNCTION growth_user_state(p_tryout text,p_user text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t "TryOut"; v "TryoutRegistrationVerification"; c jsonb; registered boolean; history jsonb; s jsonb; l "TryoutLifecycle";
 method text; phase text; opens timestamptz; ended boolean;
BEGIN
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 s:=lifecycle_state(p_tryout);
 SELECT * INTO l FROM "TryoutLifecycle" WHERE "tryoutId"=p_tryout;
 c:=growth_effective_config(t."growthConfig");
 c:=jsonb_set(c,'{community}',jsonb_build_object('enabled',COALESCE(s->>'communityUrl','')<>'','url',COALESCE(s->>'communityUrl','')));
 IF l.managed THEN
  c:=jsonb_set(c,'{prize}',jsonb_build_object('enabled',l."prizeEnabled",'winners',l."prizeWinnerCount",'type',l."prizeType",'info',COALESCE(l."prizeInfo",'')));
 END IF;
 SELECT * INTO v FROM "TryoutRegistrationVerification" WHERE "tryoutId"=p_tryout AND "userId"=p_user;
 SELECT EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user) INTO registered;
 SELECT r.method INTO method FROM "TryoutRegistration" r WHERE r."tryoutId"=p_tryout AND r."userId"=p_user;
 SELECT COALESCE(jsonb_agg(jsonb_build_object('action',h.action,'createdAt',h."createdAt",'status',h.after->>'status',
  'rejectionReasons',h.after->'rejectionReasons') ORDER BY h."createdAt",h.id),'[]') INTO history
 FROM "TryoutVerificationHistory" h WHERE h."verificationId"=v.id;
 ended:=s->>'examEnd' IS NOT NULL AND (s->>'examEnd')::timestamptz<=CURRENT_TIMESTAMP;
 opens:=(s->>'registrationOpensAt')::timestamptz;
 phase:=CASE WHEN (s->>'registrationOpen')::boolean THEN 'OPEN' WHEN ended THEN 'ENDED' ELSE 'NOT_OPEN' END;
 RETURN jsonb_build_object('tryoutId',t.id,'tryoutName',t.title,
  'config',CASE WHEN v.status='PENDING_VERIFICATION' THEN jsonb_set(v."configSnapshot",'{community}',c->'community') ELSE c END,
  'configVersion',t."growthVersion",'isRegistered',registered,'registrationMethod',method,
  'registrationClosed',NOT (s->>'registrationOpen')::boolean,'registrationPhase',phase,
  'registrationOpensAt',s->'registrationOpensAt','methods',s->'methods','fullyFree',s->'fullyFree',
  'solutionPrice',s->'solutionPrice','resultsAvailable',s->'resultsAvailable',
  'exempt',EXISTS(SELECT 1 FROM "user" WHERE id=p_user AND COALESCE("isSandbox",false)),
  'verification',CASE WHEN v.id IS NULL THEN NULL ELSE jsonb_build_object('id',v.id,'status',v.status,
   'instagramUsername',v."instagramUsername",'submittedChecklist',v."submittedChecklist",'version',v.version,
   'submittedAt',v."submittedAt",'verifiedAt',v."verifiedAt",'approvalMethod',v."approvalMethod",
   'rejectionReasons',v."rejectionReasons",'history',history) END);
END $$;

CREATE OR REPLACE FUNCTION growth_submit(p_tryout text,p_user text,p_input jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t "TryOut"; v "TryoutRegistrationVerification"; previous jsonb; c jsonb; checks jsonb;
 username text; k text; req text; new_status text; action text; sandbox boolean; banned boolean;
BEGIN
 SELECT * INTO t FROM "TryOut" WHERE id=p_tryout FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 SELECT COALESCE("isSandbox",false),COALESCE("isBanned",false) INTO sandbox,banned FROM "user" WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Pengguna tidak ditemukan.'; END IF;
 IF banned THEN RAISE EXCEPTION 'GROWTH_FORBIDDEN: Akun tidak dapat mendaftar.'; END IF;
 IF sandbox THEN RETURN NULL; END IF;
 IF COALESCE(to_jsonb(t)->>'curation_status','PUBLISHED')<>'PUBLISHED' THEN
  RAISE EXCEPTION 'GROWTH_FORBIDDEN: Pendaftaran tryout belum tersedia.';
 END IF;
 SELECT * INTO v FROM "TryoutRegistrationVerification" WHERE "tryoutId"=p_tryout AND "userId"=p_user FOR UPDATE;
 c:=growth_effective_config(t."growthConfig");
 IF v.id IS NULL AND EXISTS(SELECT 1 FROM "TryOutAttempt" WHERE try_out_id=p_tryout AND "userId"=p_user) THEN RETURN NULL; END IF;
 IF v.status='APPROVED' THEN
  PERFORM growth_admit(p_tryout,p_user); RETURN growth_user_state(p_tryout,p_user);
 END IF;
 IF v.status='PENDING_VERIFICATION' OR (v.id IS NOT NULL AND v."requestKey"=p_input->>'requestKey') THEN
  RETURN growth_user_state(p_tryout,p_user);
 END IF;
 PERFORM lifecycle_assert_registration_open(p_tryout,p_user,'FREE');
 IF COALESCE((p_input->>'configVersion')::integer,-1)<>t."growthVersion" THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Persyaratan berubah. Muat ulang sebelum mendaftar.';
 END IF;
 IF v.id IS NOT NULL AND COALESCE((p_input->>'version')::integer,-1)<>v.version THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Pendaftaran telah berubah. Muat ulang halaman.';
 END IF;
 req:=p_input->>'requestKey';
 IF length(COALESCE(p_input->>'sessionId',''))>100 THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Identitas sesi tidak valid.'; END IF;
 IF req IS NULL OR req !~ '^[0-9a-fA-F-]{36}$' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Identitas pengajuan tidak valid.'; END IF;
 checks:=COALESCE(p_input->'checklist','{}');
 IF jsonb_typeof(checks)<>'object' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist tidak valid.'; END IF;
 FOREACH k IN ARRAY ARRAY['follow','likeTag','story'] LOOP
  IF checks ? k AND jsonb_typeof(checks->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist tidak valid.'; END IF;
  IF (c->'items'->k->>'enabled')::boolean AND (c->'items'->k->>'required')::boolean
   AND COALESCE(checks->>k,'false')<>'true' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Lengkapi seluruh persyaratan wajib.'; END IF;
 END LOOP;
 checks:=jsonb_build_object('follow',COALESCE((checks->>'follow')::boolean,false),
  'likeTag',COALESCE((checks->>'likeTag')::boolean,false),'story',COALESCE((checks->>'story')::boolean,false));
 username:=lower(regexp_replace(btrim(COALESCE(p_input->>'instagramUsername','')),'^@',''));
 IF length(username) NOT BETWEEN 1 AND 30 OR username !~ '^[a-z0-9_][a-z0-9._]*$' OR username ~ '\.$|\.\.' THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Masukkan username Instagram yang valid.';
 END IF;
 previous:=CASE WHEN v.id IS NULL THEN NULL ELSE to_jsonb(v) END;
 action:=CASE WHEN v.id IS NULL THEN 'SUBMITTED' ELSE 'RESUBMITTED' END;
 new_status:=CASE WHEN (c->>'manualVerification')::boolean THEN 'PENDING_VERIFICATION' ELSE 'APPROVED' END;
 INSERT INTO "TryoutRegistrationVerification" ("tryoutId","userId",status,"instagramUsername","submittedChecklist",
  "configSnapshot","configVersion","requestKey","approvalMethod","contactDetails")
 VALUES (p_tryout,p_user,new_status,username,checks,c,t."growthVersion",req,
  CASE WHEN new_status='APPROVED' THEN 'CHECKLIST' ELSE NULL END,'{}')
 ON CONFLICT ("tryoutId","userId") DO UPDATE SET status=EXCLUDED.status,"instagramUsername"=EXCLUDED."instagramUsername",
  "submittedChecklist"=EXCLUDED."submittedChecklist","configSnapshot"=EXCLUDED."configSnapshot","configVersion"=EXCLUDED."configVersion",
  "adminChecklist"='{}',"rejectionReasons"='{}',"verifiedAt"=NULL,"verifiedBy"=NULL,"approvalMethod"=EXCLUDED."approvalMethod",
  "requestKey"=EXCLUDED."requestKey",version="TryoutRegistrationVerification".version+1,
  "submissionNumber"="TryoutRegistrationVerification"."submissionNumber"+1,"submittedAt"=CURRENT_TIMESTAMP,"updatedAt"=CURRENT_TIMESTAMP
 RETURNING * INTO v;
 INSERT INTO "TryoutVerificationHistory" ("tryoutId","verificationId",action,"actorId",before,after)
 VALUES (p_tryout,v.id,action,p_user,previous,to_jsonb(v));
 PERFORM growth_server_event(p_tryout,p_user,CASE WHEN action='SUBMITTED' THEN 'registration_submitted' ELSE 'registration_resubmitted' END,COALESCE(p_input->>'sessionId',req),
  jsonb_build_object('submissionNumber',v."submissionNumber",'engagementVerified',false));
 PERFORM growth_server_event(p_tryout,p_user,'free_registration_submitted',COALESCE(p_input->>'sessionId',req),
  jsonb_build_object('submissionNumber',v."submissionNumber"));
 IF new_status='APPROVED' THEN
  PERFORM growth_admit(p_tryout,p_user);
  PERFORM growth_server_event(p_tryout,p_user,'registration_approved',COALESCE(p_input->>'sessionId',req),'{"method":"CHECKLIST","engagementVerified":false}');
 END IF;
 RETURN growth_user_state(p_tryout,p_user);
END $$;

CREATE OR REPLACE FUNCTION growth_review(p_tryout text,p_id text,p_actor text,p_input jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v "TryoutRegistrationVerification"; before_row jsonb; checks jsonb; c jsonb; k text; tname text;
 action text:=p_input->>'action'; reasons text[]; required text[]:='{}';
BEGIN
 PERFORM u.id FROM "user" u JOIN "TryoutRegistrationVerification" r ON r."userId"=u.id
 WHERE r.id=p_id AND r."tryoutId"=p_tryout FOR UPDATE OF u;
 SELECT * INTO v FROM "TryoutRegistrationVerification" WHERE id=p_id AND "tryoutId"=p_tryout FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Pengajuan tidak ditemukan.'; END IF;
 IF v.version<>COALESCE((p_input->>'version')::int,-1) OR v.status<>'PENDING_VERIFICATION' THEN
  RAISE EXCEPTION 'GROWTH_CONFLICT: Pengajuan telah diproses atau berubah. Muat ulang sebelum melanjutkan.';
 END IF;
 IF action IS NULL OR action NOT IN ('SAVE_PROGRESS','APPROVE','REJECT') OR length(COALESCE(p_actor,''))=0 THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Tindakan verifikasi tidak valid.';
 END IF;
 checks:=COALESCE(p_input->'checklist','{}'); c:=v."configSnapshot";
 IF jsonb_typeof(checks)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(checks) x WHERE x NOT IN ('follow','like','tag','story','mention','community')) THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist admin tidak valid.';
 END IF;
 FOREACH k IN ARRAY ARRAY['follow','like','tag','story','mention','community'] LOOP
  IF checks ? k AND jsonb_typeof(checks->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist admin tidak valid.'; END IF;
 END LOOP;
 checks:=v."adminChecklist"||checks;
 IF (c->'items'->'follow'->>'enabled')::boolean AND (c->'items'->'follow'->>'required')::boolean THEN required:=required||ARRAY['follow']; END IF;
 IF (c->'items'->'likeTag'->>'enabled')::boolean AND (c->'items'->'likeTag'->>'required')::boolean THEN required:=required||ARRAY['like','tag']; END IF;
 IF (c->'items'->'story'->>'enabled')::boolean AND (c->'items'->'story'->>'required')::boolean THEN
  required:=required||ARRAY['story'];
  IF (c->>'mentionRequired')::boolean THEN required:=required||ARRAY['mention']; END IF;
 END IF;
 -- Community membership never affects approval (retired from the verification rules).
 IF action='APPROVE' THEN
  FOREACH k IN ARRAY required LOOP
   IF COALESCE(checks->>k,'false')<>'true' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Konfirmasi seluruh persyaratan wajib sebelum menyetujui.'; END IF;
  END LOOP;
 END IF;
 reasons:='{}';
 IF action='REJECT' THEN
  IF jsonb_typeof(p_input->'rejectionReasons') IS DISTINCT FROM 'array'
   OR jsonb_array_length(p_input->'rejectionReasons') NOT BETWEEN 1 AND 8 THEN
   RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Pilih atau tulis alasan penolakan.';
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_input->'rejectionReasons') x
    WHERE jsonb_typeof(x)<>'string' OR length(btrim(x#>>'{}')) NOT BETWEEN 2 AND 500) THEN
   RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Alasan penolakan harus 2-500 karakter.';
  END IF;
  SELECT array_agg(DISTINCT btrim(x)) INTO reasons FROM jsonb_array_elements_text(p_input->'rejectionReasons') x;
 END IF;
 before_row:=to_jsonb(v);
 UPDATE "TryoutRegistrationVerification" SET "adminChecklist"=checks,version=version+1,"updatedAt"=CURRENT_TIMESTAMP,
  status=CASE action WHEN 'APPROVE' THEN 'APPROVED' WHEN 'REJECT' THEN 'REJECTED' ELSE status END,
  "verifiedAt"=CASE WHEN action<>'SAVE_PROGRESS' THEN CURRENT_TIMESTAMP ELSE NULL END,
  "verifiedBy"=CASE WHEN action<>'SAVE_PROGRESS' THEN p_actor ELSE NULL END,
  "approvalMethod"=CASE WHEN action='APPROVE' THEN 'MANUAL' ELSE NULL END,"rejectionReasons"=reasons
 WHERE id=p_id RETURNING * INTO v;
 INSERT INTO "TryoutVerificationHistory" ("tryoutId","verificationId",action,"actorId",before,after)
 VALUES(p_tryout,v.id,action,p_actor,before_row,to_jsonb(v));
 SELECT title INTO tname FROM "TryOut" WHERE id=p_tryout;
 IF action='APPROVE' THEN
  PERFORM growth_admit(p_tryout,v."userId");
  PERFORM notify_user(v."userId",'REGISTRATION_APPROVED','Pendaftaran Disetujui',
   format('Pendaftaranmu untuk %s telah disetujui.',tname),'/tryout/'||p_tryout,'reg-approved:'||v.id||':'||v."submissionNumber");
 END IF;
 IF action='REJECT' THEN
  PERFORM notify_user(v."userId",'REGISTRATION_REJECTED','Pendaftaran Belum Disetujui',
   format('Pendaftaranmu untuk %s belum disetujui. Lihat detail untuk informasi selengkapnya.',tname),'/tryout/'||p_tryout,
   'reg-rejected:'||v.id||':'||v."submissionNumber");
 END IF;
 IF action IN ('APPROVE','REJECT') THEN
  PERFORM growth_server_event(p_tryout,v."userId",CASE action WHEN 'APPROVE' THEN 'registration_approved' ELSE 'registration_rejected' END,
   v."requestKey",jsonb_build_object('method','MANUAL','engagementVerified',action='APPROVE'));
  PERFORM growth_server_event(p_tryout,v."userId",CASE action WHEN 'APPROVE' THEN 'free_registration_approved' ELSE 'free_registration_rejected' END,
   v."requestKey",jsonb_build_object('turnaroundSeconds',EXTRACT(epoch FROM (v."verifiedAt"-v."submittedAt"))));
 END IF;
 RETURN to_jsonb(v);
END $$;

CREATE OR REPLACE FUNCTION growth_client_event(p_tryout text,p_user text,p_input jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE kind text:=p_input->>'event'; event_id text:=p_input->>'eventId'; link text:=p_input->>'link'; method text:=p_input->>'method';
BEGIN
 IF kind IS NULL OR kind NOT IN ('registration_button_clicked','registration_method_selected','social_engagement_modal_viewed',
  'social_engagement_link_clicked','social_engagement_modal_abandoned','community_invitation_clicked','community_invitation_viewed',
  'results_viewed','discussion_opened','prize_claim_started')
  OR event_id IS NULL OR event_id !~ '^[0-9a-fA-F-]{36}$' OR length(COALESCE(p_input->>'sessionId',''))>100 THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Event tidak valid.';
 END IF;
 IF kind='social_engagement_link_clicked' AND (link IS NULL OR link NOT IN ('follow','likeTag','story','community')) THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Tautan event tidak valid.';
 END IF;
 IF kind='registration_method_selected' AND (method IS NULL OR method NOT IN ('FREE','COIN','PREMIUM','PAID')) THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Metode event tidak valid.';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM "TryOut" WHERE id=p_tryout) THEN RAISE EXCEPTION 'GROWTH_NOT_FOUND: Tryout tidak ditemukan.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user,20261128));
 IF (SELECT count(*) FROM "TryoutGrowthEvent" WHERE "userId"=p_user AND source='CLIENT' AND "createdAt">CURRENT_TIMESTAMP-interval '1 minute')>=60 THEN RETURN; END IF;
 INSERT INTO "TryoutGrowthEvent" (id,"tryoutId","userId",event,source,"sessionId",metadata)
 VALUES ('client:'||p_user||':'||event_id,p_tryout,p_user,kind,'CLIENT',p_input->>'sessionId',
  CASE WHEN link IS NOT NULL THEN jsonb_build_object('link',link) WHEN method IS NOT NULL THEN jsonb_build_object('method',method) ELSE '{}'::jsonb END)
 ON CONFLICT(id) DO NOTHING;
END $$;

-- Aggregate lifecycle analytics (registration conversion by method, completion, prizes, overdue).
CREATE OR REPLACE FUNCTION lifecycle_analytics(p_tryout text) RETURNS jsonb LANGUAGE sql AS $$
 WITH ev AS (
  SELECT event,count(*)::int AS events,count(DISTINCT "userId")::int AS users FROM "TryoutGrowthEvent" WHERE "tryoutId"=p_tryout GROUP BY event
 ), reg AS (
  SELECT method,count(*)::int AS n FROM "TryoutRegistration" WHERE "tryoutId"=p_tryout GROUP BY method
 ), claims AS (
  SELECT count(*)::int AS winners,
   count(*) FILTER(WHERE status<>'UNCLAIMED')::int AS claimed,
   count(*) FILTER(WHERE status='TRANSFERRED')::int AS transferred,
   count(*) FILTER(WHERE status='TRANSFER_FAILED')::int AS failed,
   count(*) FILTER(WHERE status='PENDING_TRANSFER' AND "transferDeadline"<CURRENT_TIMESTAMP)::int AS overdue,
   avg(EXTRACT(epoch FROM ("transferCompletedAt"-"claimedAt"))) FILTER(WHERE status='TRANSFERRED') AS transfer_turnaround
  FROM "TryoutPrizeClaim" WHERE "tryoutId"=p_tryout
 ), att AS (
  SELECT count(*) FILTER(WHERE status IN ('IN_PROGRESS','FINISHED'))::int AS started,count(*) FILTER(WHERE status='FINISHED')::int AS finished,count(*)::int AS registered
  FROM "TryOutAttempt" WHERE try_out_id=p_tryout
 )
 SELECT jsonb_build_object(
  'events',COALESCE((SELECT jsonb_object_agg(event,jsonb_build_object('events',events,'users',users)) FROM ev),'{}'),
  'registrationsByMethod',COALESCE((SELECT jsonb_object_agg(method,n) FROM reg),'{}'),
  'participation',(SELECT to_jsonb(att) FROM att),
  'prizes',(SELECT to_jsonb(claims) FROM claims));
$$;

-- ------------------------------------------------------------------ data
-- Per-tryout community URL: clear stored copies of the former global URL so those tryouts fall back to the
-- shared default unless an administrator sets their own. Requirements did not become stricter, so the
-- configuration version is intentionally not bumped (open forms and pending snapshots stay valid).
UPDATE "TryOut" SET "growthConfig"=jsonb_set("growthConfig",'{community,url}','""')
WHERE "growthConfig"->'community'->>'url'=growth_community_url();

DO $$ DECLARE r record; role_name text; BEGIN
 FOR r IN SELECT oid::regprocedure AS signature FROM pg_proc WHERE pronamespace='public'::regnamespace
  AND (proname LIKE 'growth\_%' OR proname LIKE 'lifecycle\_%') LOOP
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',r.signature);
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN EXECUTE format('REVOKE ALL ON FUNCTION %s FROM %I',r.signature,role_name); END IF;
  END LOOP;
 END LOOP;
END $$;
