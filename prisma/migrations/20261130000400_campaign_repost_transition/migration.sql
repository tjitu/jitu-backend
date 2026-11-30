CREATE OR REPLACE FUNCTION growth_client_event(p_tryout text,p_user text,p_input jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE kind text:=p_input->>'event'; event_id text:=p_input->>'eventId'; link text:=p_input->>'link'; method text:=p_input->>'method';
BEGIN
 IF kind IS NULL OR kind NOT IN ('registration_button_clicked','registration_method_selected','social_engagement_modal_viewed',
  'social_engagement_link_clicked','social_engagement_modal_abandoned','community_invitation_clicked','community_invitation_viewed',
  'results_viewed','discussion_opened','prize_claim_started')
  OR event_id IS NULL OR event_id !~ '^[0-9a-fA-F-]{36}$' OR length(COALESCE(p_input->>'sessionId',''))>100 THEN
  RAISE EXCEPTION 'GROWTH_REQUIREMENTS: Event tidak valid.';
 END IF;
 IF kind='social_engagement_link_clicked' AND (link IS NULL OR link NOT IN ('follow','likeTag','repost','story','community')) THEN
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

-- Preserve approved access and historical evidence; pending approvals must verify the new action.
DO $$ DECLARE t record; v "TryoutRegistrationVerification"; previous jsonb; c jsonb; BEGIN
 FOR t IN SELECT id,"growthConfig","growthVersion" FROM "TryOut"
  WHERE "growthConfig" IS DISTINCT FROM growth_validate_config("growthConfig") FOR UPDATE LOOP
  c:=growth_validate_config(t."growthConfig");
  UPDATE "TryOut" SET "growthConfig"=c,"growthVersion"="growthVersion"+1,"growthUpdatedBy"='system:campaign-repost' WHERE id=t.id;
  INSERT INTO "TryoutVerificationHistory"("tryoutId",action,"actorId",before,after)
   VALUES(t.id,'CONFIG_UPDATED','system:campaign-repost',jsonb_build_object('config',t."growthConfig",'version',t."growthVersion"),
    jsonb_build_object('config',c,'version',t."growthVersion"+1));
 END LOOP;
 FOR v IN SELECT * FROM "TryoutRegistrationVerification" WHERE status='PENDING_VERIFICATION'
  AND (NOT ("configSnapshot"->'items' ? 'repost') OR COALESCE(("configSnapshot"->>'mentionRequired')::boolean,false)) FOR UPDATE LOOP
  previous:=to_jsonb(v);
  UPDATE "TryoutRegistrationVerification" SET
   "configSnapshot"=growth_validate_config(v."configSnapshot"),
   "configVersion"=(SELECT "growthVersion" FROM "TryOut" WHERE id=v."tryoutId"),
   "submittedChecklist"=jsonb_build_object('follow',COALESCE((v."submittedChecklist"->>'follow')::boolean,false),
    'likeTag',COALESCE((v."submittedChecklist"->>'likeTag')::boolean,false),'repost',false),
   "adminChecklist"=(v."adminChecklist"-'story'-'mention'-'repost'),version=version+1,"updatedAt"=CURRENT_TIMESTAMP
  WHERE id=v.id RETURNING * INTO v;
  INSERT INTO "TryoutVerificationHistory"("tryoutId","verificationId",action,"actorId",before,after)
   VALUES(v."tryoutId",v.id,'REQUIREMENTS_UPDATED','system:campaign-repost',previous,to_jsonb(v));
 END LOOP;
END $$;
