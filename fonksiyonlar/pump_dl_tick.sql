CREATE OR REPLACE FUNCTION public.pump_dl_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '50s'
AS $function$
declare r record; k text; v_n int;
begin
  -- yanıtları işle
  for r in select d.symbol_id, d.code, h.status_code, h.content from pump_dl d join net._http_response h on h.id=d.req where not d.done limit 20 loop
    if r.status_code=200 and left(r.content,1)='[' then
      insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume, adj_factor)
      select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8, (x->>'close')::float8, (x->>'adjusted_close')::float8, (x->>'volume')::float8::bigint,
        (x->>'adjusted_close')::float8 / nullif((x->>'close')::float8,0)
      from jsonb_array_elements(r.content::jsonb) x where (x->>'close') is not null
      on conflict do nothing;
      get diagnostics v_n = row_count;
      update pump_dl set done=true, n=v_n where symbol_id=r.symbol_id;
    else
      update pump_dl set done=true, err=left(coalesce(r.content,'?'),200) where symbol_id=r.symbol_id;
    end if;
  end loop;
  -- yeni istekler
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, code from pump_dl where req is null order by symbol_id limit 6 for update skip locked loop
    update pump_dl set req = net.http_get(format('https://eodhd.com/api/eod/%s.US?from=2018-06-01&fmt=json&api_token=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id;
  end loop;
  if not exists (select 1 from pump_dl where not done) then perform cron.unschedule('pump-dl'); end if;
end $function$;
