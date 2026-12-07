CREATE OR REPLACE FUNCTION public.claim_other_job(p_skip text[])
 RETURNS SETOF jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  update jobs set status='bekliyor', started_at=null where status='çalışıyor' and started_at < now() - interval '10 minutes';
  return query
  update jobs set status='çalışıyor', started_at=now(), error=null
   where id = (select id from jobs where status='bekliyor' and kind <> all(p_skip) order by id for update skip locked limit 1)
  returning *;
end $function$;
