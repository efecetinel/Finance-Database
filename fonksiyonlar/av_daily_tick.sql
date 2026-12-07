CREATE OR REPLACE FUNCTION public.av_daily_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k text; r record; n int := 0; js jsonb;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, q.symbol_id, h.content from av_daily_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update av_daily_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%Time Series (Daily)%' then
        js := (r.content::jsonb)->'Time Series (Daily)';
        delete from daily_bars where symbol_id=r.symbol_id and date>='2000-01-01';
        insert into daily_bars(symbol_id,date,open,high,low,close,adj_close,volume,split_factor,adj_factor,vol_factor)
          select r.symbol_id, e.key::date, (e.value->>'1. open')::float8, (e.value->>'2. high')::float8, (e.value->>'3. low')::float8, (e.value->>'4. close')::float8,
                 (e.value->>'5. adjusted close')::float8, (e.value->>'6. volume')::bigint, 1, 1, 1
          from jsonb_each(js) e where e.key::date>='2000-01-01';
        delete from corp_splits where symbol_id=r.symbol_id and kind='split';
        insert into corp_splits(symbol_id,date,ratio,factor,kind,in_price,vol_raw)
          select r.symbol_id, e.key::date, 'av:'||(e.value->>'8. split coefficient'), (e.value->>'8. split coefficient')::float8, 'split', true, false
          from jsonb_each(js) e where (e.value->>'8. split coefficient')::float8 <> 1 and e.key::date>='2000-01-01';
        delete from corp_divs where symbol_id=r.symbol_id and date>='2000-01-01';
        insert into corp_divs(symbol_id,date,value,ignored)
          select r.symbol_id, e.key::date, (e.value->>'7. dividend amount')::float8, false
          from jsonb_each(js) e where (e.value->>'7. dividend amount')::float8 > 0 and e.key::date>='2000-01-01';
        perform adj_compute(r.symbol_id);
        update symbols set extra=coalesce(extra,'{}'::jsonb)||'{"fiyat_kaynak":"alphavantage"}'::jsonb where id=r.symbol_id;
        update av_daily_q set done=true, status='ok' where av_code=r.av_code;
      else update av_daily_q set done=true, status=left(r.content,120) where av_code=r.av_code; end if;
    exception when others then update av_daily_q set done=true, status='hata '||left(sqlerrm,100) where av_code=r.av_code; end;
  end loop;
  for r in select av_code from av_daily_q where not done and req is null limit 1 loop
    update av_daily_q set req=net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY_ADJUSTED&outputsize=full&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from av_daily_q where not done) then perform cron.unschedule('av-daily'); end if;
  return n;
end $function$;
