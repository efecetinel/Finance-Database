CREATE OR REPLACE FUNCTION public.sh_daily_fire()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k text; lo date; hi date; r record; n int := 0;
begin
  select value into k from runner_settings where key='sharadar_key';
  -- Üst sınır: New York saatiyle 17:00'den sonra o günün verisi de istenir (Sharadar önerilen çekim 17:20 ET).
  hi := ((now() at time zone 'America/New_York') - interval '17 hours')::date;
  -- son 3 yüklü gün (2 çapa + son gün) + eksik iş günleri
  select min(d) into lo from (select distinct date d from sh_sep where date > current_date - 30 order by 1 desc limit 3) x;
  if lo is null then raise exception 'sh_sep son 30 günde boş'; end if;
  for r in select g::date d from generate_series(lo, hi, interval '1 day') g where extract(isodow from g) < 6 loop
    insert into sh_daily_req(d, req, status, at)
    values (r.d, net.http_get('https://api.sharadar.com/v1.0/data/stocks?date='||r.d||'&limit=10000&api_key='||k, timeout_milliseconds:=120000), 'gonderildi', now())
    on conflict (d) do update set req=excluded.req, status='gonderildi', at=now(), n=null, n_unmatched=null, n_rescaled=null;
    n := n + 1;
  end loop;
  return n;
end $function$;
