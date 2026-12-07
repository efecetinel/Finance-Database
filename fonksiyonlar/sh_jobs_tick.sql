CREATE OR REPLACE FUNCTION public.sh_jobs_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_key text; v_busy int;
begin
  for r in select j.k, h.status_code, h.content from sh_jobs j join net._http_response h on h.id=j.req where j.status='gonderildi' loop
    if r.status_code=200 then
      insert into sh_raw(k,content) values (r.k, r.content) on conflict (k) do update set content=excluded.content, at=now();
      update sh_jobs set status='ok', at=now() where sh_jobs.k=r.k;
    elsif r.status_code=429 or r.status_code is null then update sh_jobs set req=null, status='bekliyor' where sh_jobs.k=r.k;
    else update sh_jobs set status='hata '||r.status_code||' '||left(r.content,100) where sh_jobs.k=r.k; end if;
  end loop;
  update sh_jobs set req=null, status='bekliyor' where status='gonderildi' and at < now()-interval '5 minutes';
  select count(*) into v_busy from sh_jobs where status='gonderildi';
  if v_busy < 3 then
    select value into v_key from runner_settings where key='sharadar_key';
    for r in select j.k, j.url from sh_jobs j where j.req is null order by j.k limit 3 - v_busy loop
      update sh_jobs set req=net.http_get(r.url||'&api_key='||v_key, timeout_milliseconds:=300000), status='gonderildi', at=now() where sh_jobs.k=r.k;
    end loop;
  end if;
  if not exists (select 1 from sh_jobs where req is null or status in ('gonderildi','bekliyor')) then perform cron.unschedule('sh-jobs'); end if;
  return 1;
end $function$;
