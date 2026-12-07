CREATE OR REPLACE FUNCTION public.fix_av_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0;
begin
  for r in select q.symbol_id, q.av_code, h.content from fix_av_q q join net._http_response h on h.id=q.req where q.status='gonderildi' loop
    if r.content like '%Time Series (Daily)%' then
      if not exists (select 1 from fix_av_bars where symbol_id=r.symbol_id) then
        insert into fix_av_bars(symbol_id,date,close,adj,split,divd)
        select r.symbol_id, e.key::date, (e.value->>'4. close')::float8, (e.value->>'5. adjusted close')::float8, (e.value->>'8. split coefficient')::float8, (e.value->>'7. dividend amount')::float8
        from jsonb_each((r.content::jsonb)->'Time Series (Daily)') e where e.key::date >= '2000-01-01';
      end if;
      update fix_av_q set status='ok' where symbol_id=r.symbol_id;
    elsif r.content ilike '%burst%' or r.content ilike '%rate limit%' then
      update fix_av_q set req=null, status='bekliyor' where symbol_id=r.symbol_id;
    else
      update fix_av_q set status=left(r.content,150) where symbol_id=r.symbol_id;
    end if;
  end loop;
  for r in select symbol_id, av_code from fix_av_q where req is null order by code limit 1 loop
    update fix_av_q set req=net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY_ADJUSTED&outputsize=full&symbol='||r.av_code||'&apikey='||(select value from runner_settings where key='av_key'), timeout_milliseconds:=60000), status='gonderildi' where symbol_id=r.symbol_id;
    n := n+1;
  end loop;
  if not exists (select 1 from fix_av_q where status in ('gonderildi','bekliyor') or req is null) then perform cron.unschedule('fix-av'); end if;
  return n;
end $function$;
