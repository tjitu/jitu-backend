-- Update registration copy while preserving the existing validation and function privileges.
DO $$
DECLARE definition text;
BEGIN
 SELECT pg_get_functiondef('growth_submit(text,text,jsonb)'::regprocedure) INTO definition;
 IF position('Like dan repost campaign' IN definition) = 0
  AND position('Like dan repost Feeds' IN definition) = 0 THEN
  RAISE EXCEPTION 'Unexpected registration function: Feeds wording could not be applied.';
 END IF;
 EXECUTE replace(definition, 'Like dan repost campaign', 'Like dan repost Feeds');
END $$;
