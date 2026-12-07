CREATE OR REPLACE FUNCTION public.sh_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_n int := 0; k text;
begin
  for r in select q.permaticker, q.ticker, h.status_code, h.content from sh_q q join net._http_response h on h.id=q.req where q.status='gonderildi' loop
    if r.status_code=200 then
      insert into sh_sep(permaticker,ticker,date,open,high,low,close,volume,closeadj,closeunadj,lastupdated)
      select r.permaticker, a[1], a[2]::date, nullif(a[3],'')::float8, nullif(a[4],'')::float8, nullif(a[5],'')::float8, nullif(a[6],'')::float8, nullif(a[7],'')::float8, nullif(a[8],'')::float8, nullif(a[9],'')::float8, nullif(a[10],'')::date
      from (select string_to_array(x, ',') a from unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o) where o>1 and x<>'') z
      on conflict do nothing;
      get diagnostics v_n = row_count;
      update sh_q set status='ok', n=v_n, at=now() where permaticker=r.permaticker;
    elsif r.status_code=429 or r.status_code is null then
      update sh_q set req=null, status='bekliyor' where permaticker=r.permaticker;
    else
      update sh_q set status='hata '||r.status_code||' '||left(r.content,100), at=now() where permaticker=r.permaticker;
    end if;
  end loop;
  if not exists (select 1 from sh_q where status='gonderildi') then
    select value into k from runner_settings where key='sharadar_key';
    for r in select permaticker, ticker from sh_q where req is null order by permaticker limit 1 loop
      update sh_q set req=net.http_get('https://api.sharadar.com/v1.0/data/stocks?ticker='||r.ticker||'&date.gte=1997-01-01&limit=10000&api_key='||k, timeout_milliseconds:=120000), status='gonderildi', at=now() where permaticker=r.permaticker;
    end loop;
  end if;
  if not exists (select 1 from sh_q where req is null or status in ('gonderildi','bekliyor')) then perform cron.unschedule('sh-sep'); end if;
  return 1;
end $function$;
