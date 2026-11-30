-- Canonical campaign repost settings; Story/mention are retired.
CREATE OR REPLACE FUNCTION growth_defaults() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('enabled',true,'manualVerification',true,
  'profileUrl','https://www.instagram.com/jituptn/','campaignUrl','',
  'items',jsonb_build_object('follow',jsonb_build_object('enabled',true,'required',true),
    'likeTag',jsonb_build_object('enabled',true,'required',true),'repost',jsonb_build_object('enabled',true,'required',true),'story',jsonb_build_object('enabled',false,'required',false)),
  'mentionRequired',false,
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
 -- Read legacy settings without treating an old Story confirmation as a repost confirmation.
 IF NOT COALESCE(p_input->'items' ? 'repost',false) AND COALESCE(p_input->'items' ? 'story',false) THEN
  c:=jsonb_set(c,'{items,repost}',p_input->'items'->'story',true);
 END IF;
 c:=jsonb_set(c,'{mentionRequired}','false');
 c:=jsonb_set(c,'{enabled}','true');
 IF jsonb_typeof(c->'items')<>'object' OR jsonb_typeof(c->'prize')<>'object' OR jsonb_typeof(c->'community')<>'object' THEN
  RAISE EXCEPTION 'GROWTH_CONFIG: Format pengaturan tidak valid.';
 END IF;
 c:=jsonb_set(c,'{prize}',(d->'prize')||(c->'prize'));
 c:=jsonb_set(c,'{community}',(d->'community')||(c->'community'));
 FOREACH k IN ARRAY ARRAY['enabled','manualVerification','mentionRequired'] LOOP
  IF jsonb_typeof(c->k)<>'boolean' THEN RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan harus berupa boolean.'; END IF;
 END LOOP;
 FOREACH k IN ARRAY ARRAY['follow','likeTag','repost'] LOOP
  item:=(d->'items'->k)||COALESCE(c->'items'->k,'{}');
  IF jsonb_typeof(item)<>'object' OR jsonb_typeof(item->'enabled')<>'boolean' OR jsonb_typeof(item->'required')<>'boolean' THEN
   RAISE EXCEPTION 'GROWTH_CONFIG: Pengaturan checklist tidak valid.';
  END IF;
  c:=jsonb_set(c,ARRAY['items',k],jsonb_build_object('enabled',item->'enabled','required',item->'required'),true);
 END LOOP;
 -- Legacy community checklist item is retired; never required.
 c:=jsonb_set(c,'{items}',(c->'items')-'community');
 c:=jsonb_set(c,'{items,follow}','{"enabled":true,"required":true}');
 -- Disabled legacy flags keep older clients readable; neither flag grants repost eligibility.
 c:=jsonb_set(c,'{items,story}','{"enabled":false,"required":false}');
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
 -- Without a campaign post the like/tag/repost requirements cannot be performed.
 IF btrim(c->>'campaignUrl')='' THEN
  c:=jsonb_set(c,'{items,likeTag,enabled}','false');
  c:=jsonb_set(c,'{items,repost,enabled}','false');
  c:=jsonb_set(c,'{mentionRequired}','false');
 END IF;
 RETURN c;
END $$;
