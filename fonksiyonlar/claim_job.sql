CREATE OR REPLACE FUNCTION public.claim_job()
 RETURNS SETOF jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE jobs SET status = 'bekliyor', started_at = NULL
   WHERE status = 'çalışıyor' AND started_at < now() - interval '10 minutes';
  RETURN QUERY
  UPDATE jobs SET status = 'çalışıyor', started_at = now(), error = NULL
   WHERE id = (SELECT id FROM jobs WHERE status = 'bekliyor' ORDER BY id
               FOR UPDATE SKIP LOCKED LIMIT 1)
  RETURNING *;
END $function$;
