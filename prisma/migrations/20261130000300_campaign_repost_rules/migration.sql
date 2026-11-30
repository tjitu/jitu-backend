-- Participant attestations and independent administrator verification.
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
 FOREACH k IN ARRAY ARRAY['follow','likeTag','repost'] LOOP
  IF checks ? k AND jsonb_typeof(checks->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist tidak valid.'; END IF;
  IF (c->'items'->k->>'enabled')::boolean AND (c->'items'->k->>'required')::boolean
   AND COALESCE(checks->>k,'false')<>'true' THEN
   RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Lengkapi seluruh persyaratan wajib, termasuk Like dan repost campaign. Muat ulang halaman jika persyaratan belum muncul.';
  END IF;
 END LOOP;
 checks:=jsonb_build_object('follow',COALESCE((checks->>'follow')::boolean,false),
  'likeTag',COALESCE((checks->>'likeTag')::boolean,false),'repost',COALESCE((checks->>'repost')::boolean,false));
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
 IF jsonb_typeof(checks)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(checks) x WHERE x NOT IN ('follow','like','tag','repost','story','mention','community')) THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist admin tidak valid.';
 END IF;
 FOREACH k IN ARRAY ARRAY['follow','like','tag','repost','story','mention','community'] LOOP
  IF checks ? k AND jsonb_typeof(checks->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Checklist admin tidak valid.'; END IF;
 END LOOP;
 checks:=(v."adminChecklist"||checks)-'story'-'mention';
 IF (c->'items'->'follow'->>'enabled')::boolean AND (c->'items'->'follow'->>'required')::boolean THEN required:=required||ARRAY['follow']; END IF;
 IF (c->'items'->'likeTag'->>'enabled')::boolean AND (c->'items'->'likeTag'->>'required')::boolean THEN required:=required||ARRAY['like','tag']; END IF;
 IF COALESCE((c->'items'->'repost'->>'enabled')::boolean,false) AND COALESCE((c->'items'->'repost'->>'required')::boolean,false) THEN
  required:=required||ARRAY['like','repost'];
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
