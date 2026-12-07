CREATE OR REPLACE FUNCTION public.av_eps_tick(batch integer DEFAULT 1)
 RETURNS text
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; k text := (select value from runner_settings where key='av_key'); resp record; j jsonb; nn int; s int:=0;
begin
 for r in select * from av_eps_q where status='gonderildi' loop
  select status_code, content, timed_out, error_msg into resp from net._http_response where id=r.req;
  if not found then
    if r.sent_at < now()-interval '5 minutes' then update av_eps_q set status='bekliyor', req=null where symbol_id=r.symbol_id; end if;
    continue;
  end if;
  if resp.status_code=200 then
    begin j := resp.content::jsonb; exception when others then j := null; end;
    if j ? 'quarterlyEarnings' then
      insert into av_eps(symbol_id,period,report_date,report_time,eps_actual,eps_estimate)
      select r.symbol_id, (v->>'fiscalDateEnding')::date, nullif(v->>'reportedDate','')::date, nullif(v->>'reportTime',''),
        case when v->>'reportedEPS' ~ '^-?[0-9.]+$' then (v->>'reportedEPS')::float8 end,
        case when v->>'estimatedEPS' ~ '^-?[0-9.]+$' then (v->>'estimatedEPS')::float8 end
      from jsonb_array_elements(j->'quarterlyEarnings') v where v->>'fiscalDateEnding' ~ '^\d{4}-\d{2}-\d{2}$'
      on conflict do nothing;
      get diagnostics nn = row_count;
      update av_eps_q set status='tamam', n=nn where symbol_id=r.symbol_id;
    elsif j ? 'Information' or j ? 'Note' then
      update av_eps_q set status='bekliyor', req=null, err=left(resp.content,150) where symbol_id=r.symbol_id;
    else
      update av_eps_q set status='bos', n=0, err=left(resp.content,150) where symbol_id=r.symbol_id;
    end if;
  elsif resp.timed_out or resp.status_code>=500 or resp.status_code=429 then
    update av_eps_q set status='bekliyor', req=null where symbol_id=r.symbol_id;
  else
    update av_eps_q set status='hata', err=resp.status_code::text where symbol_id=r.symbol_id;
  end if;
 end loop;
 for r in select * from av_eps_q where status='bekliyor' order by grp, symbol_id limit batch loop
  update av_eps_q set status='gonderildi', sent_at=now(), req=net.http_get('https://www.alphavantage.co/query?function=EARNINGS&symbol='||replace(r.code,'-','.')||'&apikey='||k, timeout_milliseconds:=60000) where symbol_id=r.symbol_id;
  s:=s+1;
 end loop;
 return s::text;
end $function$;
