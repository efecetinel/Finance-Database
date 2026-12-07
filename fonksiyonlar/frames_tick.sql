CREATE OR REPLACE FUNCTION public.frames_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare n int; r record;
begin
  for r in select f.*, x.content::jsonb j from sec_frames_q f join net._http_response x on x.id=f.rid where not f.done and x.status_code in (200,404) loop
    if r.j ? 'data' then
      insert into sec_master select (e->>'cik')::bigint, r.y, r.q, r.kind, e->>'entityName', (e->>'val')::numeric, (e->>'end')::date from jsonb_array_elements(r.j->'data') e on conflict do nothing;
    end if;
    update sec_frames_q set done=true where y=r.y and q=r.q and kind=r.kind;
  end loop;
  update sec_frames_q f set rid=net.http_get(f.url, headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=60000)
  where (y,q,kind) in (select f2.y,f2.q,f2.kind from sec_frames_q f2 left join net._http_response x on x.id=f2.rid where not f2.done and (f2.rid is null or x.status_code in (429,500,502,503)) limit 3);
  get diagnostics n=row_count;
  if n=0 and not exists (select 1 from sec_frames_q where not done) then perform cron.unschedule('frames'); end if;
  return n;
end $function$;
