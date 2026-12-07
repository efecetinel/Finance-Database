CREATE OR REPLACE FUNCTION public.claim_jobs(p_kind text, p_n integer)
 RETURNS SETOF jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  update jobs set status='bekliyor', started_at=null where status='çalışıyor' and started_at < now() - interval '10 minutes';
  return query
  update jobs set status='çalışıyor', started_at=now(), error=null
   where id in (select id from jobs where status='bekliyor' and kind=p_kind order by id for update skip locked limit p_n)
  returning *;
end $function$;
