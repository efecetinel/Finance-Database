CREATE OR REPLACE FUNCTION public.eps_tick(batch integer DEFAULT 10)
 RETURNS text
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; k text; ck text := 'eodhd_calls:'||to_char(now() at time zone 'utc','YYYY-MM-DD'); used int; cap int; resp record; j jsonb; nn int; sent int:=0; got int:=0;
begin
  -- topla
  for r in select * from eps_q where status='gonderildi' loop
    select status_code, content, timed_out, error_msg into resp from net._http_response where id=r.req_id;
    if not found then
      if r.done_at < now()-interval '5 minutes' then update eps_q set status='bekliyor', req_id=null where symbol_id=r.symbol_id; end if;
      continue;
    end if;
    if resp.status_code=200 then
      begin j := resp.content::jsonb; exception when others then j := null; end;
      if j is null or jsonb_typeof(j)<>'object' then
        update eps_q set status='bos', n=0, err=left(resp.content,200), done_at=now() where symbol_id=r.symbol_id;
      else
        insert into eps_hist(symbol_id,period,report_date,timing,eps_actual,eps_estimate,surprise_pct)
        select r.symbol_id, (v->>'date')::date, nullif(v->>'reportDate','')::date, v->>'beforeAfterMarket',
               nullif(v->>'epsActual','')::float8, nullif(v->>'epsEstimate','')::float8, nullif(v->>'surprisePercent','')::float8
        from jsonb_each(j) e(kk,v) where jsonb_typeof(v)='object' and v->>'date' ~ '^\d{4}-\d{2}-\d{2}$'
        on conflict (symbol_id,period) do nothing;
        get diagnostics nn = row_count;
        update eps_q set status='tamam', n=nn, done_at=now() where symbol_id=r.symbol_id;
      end if; got:=got+1;
    elsif resp.status_code in (429) or resp.status_code>=500 or resp.timed_out then
      update eps_q set status='bekliyor', req_id=null, err=coalesce(resp.error_msg,resp.status_code::text) where symbol_id=r.symbol_id;
    else
      update eps_q set status='hata', err=coalesce(resp.status_code::text,'')||' '||left(coalesce(resp.content,resp.error_msg,''),150), done_at=now() where symbol_id=r.symbol_id;
    end if;
  end loop;
  -- gönder
  select value into k from runner_settings where key='eodhd_api_key';
  select coalesce((select value::int from runner_settings where key=ck),0) into used;
  select value::int into cap from runner_settings where key='eodhd_daily_cap';
  for r in select * from eps_q where status='bekliyor' order by symbol_id limit batch loop
    exit when used+10 > cap;
    update eps_q set status='gonderildi', done_at=now(), req_id = net.http_get(
      'https://eodhd.com/api/fundamentals/'||r.code||'.US?filter=Earnings::History&fmt=json&api_token='||k, timeout_milliseconds:=60000)
    where symbol_id=r.symbol_id;
    used:=used+10; sent:=sent+1;
  end loop;
  insert into runner_settings(key,value,updated_at) values (ck, used::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 'gonderilen '||sent||', toplanan '||got;
end $function$;
