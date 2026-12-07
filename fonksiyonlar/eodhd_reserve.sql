CREATE OR REPLACE FUNCTION public.eodhd_reserve(n integer, cap integer DEFAULT NULL::integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE k text := 'eodhd_calls:' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD'); cur int; lim int;
BEGIN
  lim := coalesce(cap, (select value::int from runner_settings where key = 'eodhd_daily_cap'), 60000);
  INSERT INTO runner_settings(key, value) VALUES (k, '0') ON CONFLICT (key) DO NOTHING;
  SELECT value::int INTO cur FROM runner_settings WHERE key = k FOR UPDATE;
  IF cur + n > lim THEN RETURN false; END IF;
  UPDATE runner_settings SET value = (cur + n)::text, updated_at = now() WHERE key = k;
  RETURN true;
END $function$;
